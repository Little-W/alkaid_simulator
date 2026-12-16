`default_nettype none

// ============================================================================
// Module: p8_scoreboard
// Description: 32-bit busy bitmap + 4-bit commit_id producer tag table (0..11)
//              for the 3-wide superscalar A520 pipeline.
//              Features:
//                - 6-port source query in ID (parallel with decode & GPR read)
//                - Same-cycle WB release bypass on source queries
//                - 3-way intra-group RAW & WAW detection (lane 2 > lane 1 > lane 0)
//                - 3-wide allocation (youngest writer wins on intra-group WAW)
//                - 3-wide WB tag-matched release (WAW-safe)
//                - Branch-mispredict 12-bit tag-mask rollback & full flush
// ============================================================================
module p8_scoreboard #(
    parameter int P_XLEN = p8_pkg::p_xlen
) (
    input  wire logic                        clk,
    input  wire logic                        rst_n,

    // Flush / branch-mispredict rollback
    input  wire logic                        i_flush_all,
    input  wire logic                        i_br_mispred,
    input  wire logic [p8_pkg::p_rob_depth-1:0] i_kill_tag_mask,
    input  wire logic [31:1]                 i_surv_busy,
    input  wire logic [32*p8_pkg::p_tag_w-1:p8_pkg::p_tag_w] i_surv_tag,

    // 6-port source register query (fixed rs1/rs2 positions from IF/ID inst)
    input  wire logic [4:0]                  i_rs1_0,
    input  wire logic [4:0]                  i_rs2_0,
    input  wire logic [4:0]                  i_rs1_1,
    input  wire logic [4:0]                  i_rs2_1,
    input  wire logic [4:0]                  i_rs1_2,
    input  wire logic [4:0]                  i_rs2_2,

    // 3-wide allocation inputs (ID -> ICQ dispatch)
    input  wire logic                        i_alloc_en,
    input  wire logic                        i_alloc_valid0,
    input  wire logic                        i_alloc_rd_we0,
    input  wire logic [4:0]                  i_alloc_rd0,
    input  wire logic [p8_pkg::p_tag_w-1:0]  i_alloc_tag0,

    input  wire logic                        i_alloc_valid1,
    input  wire logic                        i_alloc_rd_we1,
    input  wire logic [4:0]                  i_alloc_rd1,
    input  wire logic [p8_pkg::p_tag_w-1:0]  i_alloc_tag1,

    input  wire logic                        i_alloc_valid2,
    input  wire logic                        i_alloc_rd_we2,
    input  wire logic [4:0]                  i_alloc_rd2,
    input  wire logic [p8_pkg::p_tag_w-1:0]  i_alloc_tag2,

    // 3-wide WB release inputs
    input  wire logic                        i_wb_valid0,
    input  wire logic [4:0]                  i_wb_rd0,
    input  wire logic [p8_pkg::p_tag_w-1:0]  i_wb_tag0,

    input  wire logic                        i_wb_valid1,
    input  wire logic [4:0]                  i_wb_rd1,
    input  wire logic [p8_pkg::p_tag_w-1:0]  i_wb_tag1,

    input  wire logic                        i_wb_valid2,
    input  wire logic [4:0]                  i_wb_rd2,
    input  wire logic [p8_pkg::p_tag_w-1:0]  i_wb_tag2,

    // 6-port query outputs (incorporating WB release bypass & intra-group RAW)
    output logic                        o_rs1_busy0,
    output logic [p8_pkg::p_tag_w-1:0]  o_rs1_tag0,
    output logic                        o_rs2_busy0,
    output logic [p8_pkg::p_tag_w-1:0]  o_rs2_tag0,

    output logic                        o_rs1_busy1,
    output logic [p8_pkg::p_tag_w-1:0]  o_rs1_tag1,
    output logic                        o_rs2_busy1,
    output logic [p8_pkg::p_tag_w-1:0]  o_rs2_tag1,

    output logic                        o_rs1_busy2,
    output logic [p8_pkg::p_tag_w-1:0]  o_rs1_tag2,
    output logic                        o_rs2_busy2,
    output logic [p8_pkg::p_tag_w-1:0]  o_rs2_tag2,

    // Intra-group hazard flags
    // o_intra_waw: [0]=lane1 vs lane0, [1]=lane2 vs lane0, [2]=lane2 vs lane1
    output logic [2:0]                  o_intra_waw,
    output logic [2:0]                  o_rs1_intra,
    output logic [2:0]                  o_rs2_intra,
    output logic [31:0]                 o_busy_bitmap
);

    localparam int          p_tag_w    = p8_pkg::p_tag_w;
    localparam logic [4:0]  p_reg_zero = 5'd0;

    // ------------------------------------------------------------------------
    // Scoreboard state: 31-bit busy bitmap (x0 hardwired 0) + 31x4-bit tag table
    // ------------------------------------------------------------------------
    logic [31:1]        busy_q;
    logic [p_tag_w-1:0] prod_tag_q    [1:31];
    logic [p_tag_w-1:0] prod_tag_view [0:31];

    assign prod_tag_view[0] = {p_tag_w{1'b0}};
    assign o_busy_bitmap    = {busy_q, 1'b0};

    // ------------------------------------------------------------------------
    // Effective lane write enables (suppress x0 and non-writing lanes)
    // ------------------------------------------------------------------------
    logic lane_we0;
    logic lane_we1;
    logic lane_we2;

    assign lane_we0 = i_alloc_valid0 && i_alloc_rd_we0 && (i_alloc_rd0 != p_reg_zero);
    assign lane_we1 = i_alloc_valid1 && i_alloc_rd_we1 && (i_alloc_rd1 != p_reg_zero);
    assign lane_we2 = i_alloc_valid2 && i_alloc_rd_we2 && (i_alloc_rd2 != p_reg_zero);

    logic alloc_commit_en;
    assign alloc_commit_en = i_alloc_en && !i_flush_all && !i_br_mispred;

    // ------------------------------------------------------------------------
    // Per-register WB release, mispredict kill, and allocation update
    // ------------------------------------------------------------------------
    logic [31:0] eff_busy;
    logic [31:1] wb_rel0;
    logic [31:1] wb_rel1;
    logic [31:1] wb_rel2;
    logic [31:1] wb_rel;
    logic [31:1] br_kill;
    logic [31:1] alloc_hit0;
    logic [31:1] alloc_hit1;
    logic [31:1] alloc_hit2;

    assign eff_busy[0] = 1'b0;

    genvar g_r;
    generate
        for (g_r = 1; g_r < 32; g_r = g_r + 1) begin : g_sb_reg
            localparam logic [4:0] p_reg_idx = g_r[4:0];

            assign prod_tag_view[g_r] = prod_tag_q[g_r];

            // Tag-matched WB release (WAW-safe: only clear if tag matches current producer)
            assign wb_rel0[g_r] = i_wb_valid0 && (i_wb_rd0 == p_reg_idx) && (prod_tag_q[g_r] == i_wb_tag0);
            assign wb_rel1[g_r] = i_wb_valid1 && (i_wb_rd1 == p_reg_idx) && (prod_tag_q[g_r] == i_wb_tag1);
            assign wb_rel2[g_r] = i_wb_valid2 && (i_wb_rd2 == p_reg_idx) && (prod_tag_q[g_r] == i_wb_tag2);
            assign wb_rel[g_r]  = wb_rel0[g_r] || wb_rel1[g_r] || wb_rel2[g_r];

            assign eff_busy[g_r] = busy_q[g_r] && !wb_rel[g_r];

            // Parameterized tag mask lookup (unused; rollback uses i_surv_busy/i_surv_tag)
            logic tag_killed;
            assign tag_killed = (int'(prod_tag_q[g_r]) < p8_pkg::p_rob_depth) ? i_kill_tag_mask[prod_tag_q[g_r]] : 1'b0;

            assign br_kill[g_r] = i_br_mispred && tag_killed;

            // Allocation hits (youngest lane wins: lane2 > lane1 > lane0)
            assign alloc_hit0[g_r] = alloc_commit_en && lane_we0 && (i_alloc_rd0 == p_reg_idx);
            assign alloc_hit1[g_r] = alloc_commit_en && lane_we1 && (i_alloc_rd1 == p_reg_idx);
            assign alloc_hit2[g_r] = alloc_commit_en && lane_we2 && (i_alloc_rd2 == p_reg_idx);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    busy_q[g_r]     <= 1'b0;
                    prod_tag_q[g_r] <= {p_tag_w{1'b0}};
                end
                else if (i_flush_all) begin
                    busy_q[g_r]     <= 1'b0;
                end
                else if (i_br_mispred) begin
                    busy_q[g_r]     <= i_surv_busy[g_r];
                    prod_tag_q[g_r] <= i_surv_tag[g_r*p_tag_w +: p_tag_w];
                end
                else if (alloc_hit2[g_r]) begin
                    busy_q[g_r]     <= 1'b1;
                    prod_tag_q[g_r] <= i_alloc_tag2;
                end
                else if (alloc_hit1[g_r]) begin
                    busy_q[g_r]     <= 1'b1;
                    prod_tag_q[g_r] <= i_alloc_tag1;
                end
                else if (alloc_hit0[g_r]) begin
                    busy_q[g_r]     <= 1'b1;
                    prod_tag_q[g_r] <= i_alloc_tag0;
                end
                else if (wb_rel[g_r]) begin
                    busy_q[g_r]     <= 1'b0;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 6-port base scoreboard query (parallel with decode & GPR read)
    // ------------------------------------------------------------------------
    logic               sb_rs1_busy0;
    logic [p_tag_w-1:0] sb_rs1_tag0;
    logic               sb_rs2_busy0;
    logic [p_tag_w-1:0] sb_rs2_tag0;

    logic               sb_rs1_busy1;
    logic [p_tag_w-1:0] sb_rs1_tag1;
    logic               sb_rs2_busy1;
    logic [p_tag_w-1:0] sb_rs2_tag1;

    logic               sb_rs1_busy2;
    logic [p_tag_w-1:0] sb_rs1_tag2;
    logic               sb_rs2_busy2;
    logic [p_tag_w-1:0] sb_rs2_tag2;

    assign sb_rs1_busy0 = eff_busy[i_rs1_0];
    assign sb_rs1_tag0  = prod_tag_view[i_rs1_0];
    assign sb_rs2_busy0 = eff_busy[i_rs2_0];
    assign sb_rs2_tag0  = prod_tag_view[i_rs2_0];

    assign sb_rs1_busy1 = eff_busy[i_rs1_1];
    assign sb_rs1_tag1  = prod_tag_view[i_rs1_1];
    assign sb_rs2_busy1 = eff_busy[i_rs2_1];
    assign sb_rs2_tag1  = prod_tag_view[i_rs2_1];

    assign sb_rs1_busy2 = eff_busy[i_rs1_2];
    assign sb_rs1_tag2  = prod_tag_view[i_rs1_2];
    assign sb_rs2_busy2 = eff_busy[i_rs2_2];
    assign sb_rs2_tag2  = prod_tag_view[i_rs2_2];

    // ------------------------------------------------------------------------
    // 3-way intra-group RAW resolution (lane 2 > lane 1 > lane 0 > scoreboard)
    // ------------------------------------------------------------------------
    logic raw1_rs1_from0;
    logic raw1_rs2_from0;

    logic raw2_rs1_from1;
    logic raw2_rs1_from0;
    logic raw2_rs2_from1;
    logic raw2_rs2_from0;

    assign raw1_rs1_from0 = lane_we0 && (i_rs1_1 == i_alloc_rd0);
    assign raw1_rs2_from0 = lane_we0 && (i_rs2_1 == i_alloc_rd0);

    assign raw2_rs1_from1 = lane_we1 && (i_rs1_2 == i_alloc_rd1);
    assign raw2_rs1_from0 = lane_we0 && (i_rs1_2 == i_alloc_rd0);
    assign raw2_rs2_from1 = lane_we1 && (i_rs2_2 == i_alloc_rd1);
    assign raw2_rs2_from0 = lane_we0 && (i_rs2_2 == i_alloc_rd0);

    // Lane 0 outputs
    assign o_rs1_busy0 = sb_rs1_busy0;
    assign o_rs1_tag0  = sb_rs1_tag0;
    assign o_rs2_busy0 = sb_rs2_busy0;
    assign o_rs2_tag0  = sb_rs2_tag0;

    // Lane 1 outputs (override with lane 0 on intra-group RAW)
    assign o_rs1_busy1 = raw1_rs1_from0 ? 1'b1         : sb_rs1_busy1;
    assign o_rs1_tag1  = raw1_rs1_from0 ? i_alloc_tag0 : sb_rs1_tag1;
    assign o_rs2_busy1 = raw1_rs2_from0 ? 1'b1         : sb_rs2_busy1;
    assign o_rs2_tag1  = raw1_rs2_from0 ? i_alloc_tag0 : sb_rs2_tag1;

    // Lane 2 outputs (override with lane 1 > lane 0 on intra-group RAW)
    assign o_rs1_busy2 = raw2_rs1_from1 ? 1'b1 :
                         raw2_rs1_from0 ? 1'b1 :
                                          sb_rs1_busy2;
    assign o_rs1_tag2  = raw2_rs1_from1 ? i_alloc_tag1 :
                         raw2_rs1_from0 ? i_alloc_tag0 :
                                          sb_rs1_tag2;

    assign o_rs2_busy2 = raw2_rs2_from1 ? 1'b1 :
                         raw2_rs2_from0 ? 1'b1 :
                                          sb_rs2_busy2;
    assign o_rs2_tag2  = raw2_rs2_from1 ? i_alloc_tag1 :
                         raw2_rs2_from0 ? i_alloc_tag0 :
                                          sb_rs2_tag2;

    // ------------------------------------------------------------------------
    // 3-way intra-group WAW detection
    // ------------------------------------------------------------------------
    logic waw_1_0;
    logic waw_2_0;
    logic waw_2_1;

    assign waw_1_0 = lane_we1 && lane_we0 && (i_alloc_rd1 == i_alloc_rd0);
    assign waw_2_0 = lane_we2 && lane_we0 && (i_alloc_rd2 == i_alloc_rd0);
    assign waw_2_1 = lane_we2 && lane_we1 && (i_alloc_rd2 == i_alloc_rd1);

    assign o_intra_waw = {waw_2_1, waw_2_0, waw_1_0};
    assign o_rs1_intra = {raw2_rs1_from1 || raw2_rs1_from0, raw1_rs1_from0, 1'b0};
    assign o_rs2_intra = {raw2_rs2_from1 || raw2_rs2_from0, raw1_rs2_from0, 1'b0};

    logic unused_br_kill_meta;
    assign unused_br_kill_meta = ^br_kill;

endmodule

`default_nettype wire
