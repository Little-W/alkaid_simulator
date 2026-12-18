`default_nettype none

// ============================================================================
// Module: p8_scoreboard
// Description: 32-bit busy bitmap + banked Distributed-RAM (RAM32M) LVT
//              producer tag table for the 2-wide (default, P_NUM_LANES=2) or
//              3-wide (P_NUM_LANES=3) superscalar P8 pipeline (pure RTL, 0
//              synthesis pragmas).
//              Features:
//                - 4-port (2W) or 6-port (3W) source query in ID
//                - Factored WB tag-matched release (2 or 3 tag comparators)
//                - Intra-group RAW & WAW detection (youngest writer wins)
//                - Branch-mispredict rollback via sequential ROB-walk recovery
//                  (default, P_ENABLE_COMB_SURV=0, banked RAM32M + LVT) or
//                  combinational surviving producer table (P_ENABLE_COMB_SURV=1)
//                - Explicit input wire declarations, paired default_nettype
// ============================================================================
module p8_scoreboard #(
    parameter int          P_XLEN             = p8_pkg::p_xlen,
    parameter bit          P_ENABLE_COMB_SURV = 1'b0,
    parameter int unsigned P_NUM_LANES        = 2
) (
    input  wire logic                                        clk,
    input  wire logic                                        rst_n,

    // Flush / branch-mispredict rollback
    input  wire logic                                        i_flush_all,
    input  wire logic                                        i_br_mispred,
    input  wire logic [p8_pkg::p_rob_depth-1:0]              i_kill_tag_mask,
    input  wire logic [31:1]                                 i_surv_busy,
    input  wire logic [32*p8_pkg::p_tag_w-1:p8_pkg::p_tag_w] i_surv_tag,

    // Sequential ROB-walk recovery replay port (used when P_ENABLE_COMB_SURV=0)
    input  wire logic                                        i_recov_valid,
    input  wire logic [4:0]                                  i_recov_rd,
    input  wire logic [p8_pkg::p_tag_w-1:0]                  i_recov_tag,

    // 6-port source register query (lane 2 ignored when P_NUM_LANES==2)
    input  wire logic [4:0]                                  i_rs1_0,
    input  wire logic [4:0]                                  i_rs2_0,
    input  wire logic [4:0]                                  i_rs1_1,
    input  wire logic [4:0]                                  i_rs2_1,
    input  wire logic [4:0]                                  i_rs1_2,
    input  wire logic [4:0]                                  i_rs2_2,

    // 3-wide allocation inputs (lane 2 ignored when P_NUM_LANES==2)
    input  wire logic                                        i_alloc_en,
    input  wire logic                                        i_alloc_valid0,
    input  wire logic                                        i_alloc_rd_we0,
    input  wire logic [4:0]                                  i_alloc_rd0,
    input  wire logic [p8_pkg::p_tag_w-1:0]                  i_alloc_tag0,

    input  wire logic                                        i_alloc_valid1,
    input  wire logic                                        i_alloc_rd_we1,
    input  wire logic [4:0]                                  i_alloc_rd1,
    input  wire logic [p8_pkg::p_tag_w-1:0]                  i_alloc_tag1,

    input  wire logic                                        i_alloc_valid2,
    input  wire logic                                        i_alloc_rd_we2,
    input  wire logic [4:0]                                  i_alloc_rd2,
    input  wire logic [p8_pkg::p_tag_w-1:0]                  i_alloc_tag2,

    // 3-wide WB release inputs (lane 2 ignored when P_NUM_LANES==2)
    input  wire logic                                        i_wb_valid0,
    input  wire logic [4:0]                                  i_wb_rd0,
    input  wire logic [p8_pkg::p_tag_w-1:0]                  i_wb_tag0,

    input  wire logic                                        i_wb_valid1,
    input  wire logic [4:0]                                  i_wb_rd1,
    input  wire logic [p8_pkg::p_tag_w-1:0]                  i_wb_tag1,

    input  wire logic                                        i_wb_valid2,
    input  wire logic [4:0]                                  i_wb_rd2,
    input  wire logic [p8_pkg::p_tag_w-1:0]                  i_wb_tag2,

    // 6-port query outputs (lane 2 tied to 0 when P_NUM_LANES==2)
    output logic                                             o_rs1_busy0,
    output logic [p8_pkg::p_tag_w-1:0]                       o_rs1_tag0,
    output logic                                             o_rs2_busy0,
    output logic [p8_pkg::p_tag_w-1:0]                       o_rs2_tag0,

    output logic                                             o_rs1_busy1,
    output logic [p8_pkg::p_tag_w-1:0]                       o_rs1_tag1,
    output logic                                             o_rs2_busy1,
    output logic [p8_pkg::p_tag_w-1:0]                       o_rs2_tag1,

    output logic                                             o_rs1_busy2,
    output logic [p8_pkg::p_tag_w-1:0]                       o_rs1_tag2,
    output logic                                             o_rs2_busy2,
    output logic [p8_pkg::p_tag_w-1:0]                       o_rs2_tag2,

    // Intra-group hazard flags
    // o_intra_waw: [0]=lane1 vs lane0, [1]=lane2 vs lane0, [2]=lane2 vs lane1
    output logic [2:0]                                       o_intra_waw,
    output logic [2:0]                                       o_rs1_intra,
    output logic [2:0]                                       o_rs2_intra,
    output logic [31:0]                                      o_busy_bitmap
);

    localparam int         p_tag_w    = p8_pkg::p_tag_w;
    localparam logic [4:0] p_reg_zero = 5'd0;
    localparam bit         p_has_l2   = (P_NUM_LANES >= 3);
    localparam int         p_n_rd     = p_has_l2 ? 9 : 6; // 6 query + 3 wb (3W) or 4 query + 2 wb (2W)

    // ------------------------------------------------------------------------
    // Effective lane write enables (suppress x0 and non-writing lanes)
    // ------------------------------------------------------------------------
    logic lane_we0;
    logic lane_we1;
    logic lane_we2;
    logic alloc_commit_en;

    assign lane_we0        = i_alloc_valid0 && i_alloc_rd_we0 && (i_alloc_rd0 != p_reg_zero);
    assign lane_we1        = i_alloc_valid1 && i_alloc_rd_we1 && (i_alloc_rd1 != p_reg_zero);
    assign lane_we2        = p_has_l2 && i_alloc_valid2 && i_alloc_rd_we2 && (i_alloc_rd2 != p_reg_zero);
    assign alloc_commit_en = i_alloc_en && !i_flush_all && !i_br_mispred;

    // Pre-mux sequential recovery onto write port 0 (recov has priority and
    // is mutually exclusive with alloc during br_recov_busy).
    logic               recov_act;
    logic               wr0_en;
    logic [4:0]         wr0_rd;
    logic [p_tag_w-1:0] wr0_tag;
    logic               wr1_en;
    logic               wr2_en;

    assign recov_act = (!P_ENABLE_COMB_SURV) && i_recov_valid && (i_recov_rd != p_reg_zero);
    assign wr0_en    = recov_act || (alloc_commit_en && lane_we0);
    assign wr0_rd    = recov_act ? i_recov_rd  : i_alloc_rd0;
    assign wr0_tag   = recov_act ? i_recov_tag : i_alloc_tag0;
    assign wr1_en    = (!recov_act) && alloc_commit_en && lane_we1;
    assign wr2_en    = p_has_l2 && (!recov_act) && alloc_commit_en && lane_we2;

    // ------------------------------------------------------------------------
    // Read address bundle (6/4 source queries + 3/2 WB tag checks)
    // ------------------------------------------------------------------------
    logic [4:0]         rd_addr [0:p_n_rd-1];
    logic [p_tag_w-1:0] rd_tag  [0:p_n_rd-1];

    assign rd_addr[0] = i_rs1_0;
    assign rd_addr[1] = i_rs2_0;
    assign rd_addr[2] = i_rs1_1;
    assign rd_addr[3] = i_rs2_1;
    generate
        if (p_has_l2) begin : g_rdaddr_3w
            assign rd_addr[4] = i_rs1_2;
            assign rd_addr[5] = i_rs2_2;
            assign rd_addr[6] = i_wb_rd0;
            assign rd_addr[7] = i_wb_rd1;
            assign rd_addr[8] = i_wb_rd2;
        end
        else begin : g_rdaddr_2w
            assign rd_addr[4] = i_wb_rd0;
            assign rd_addr[5] = i_wb_rd1;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Producer Tag Table:
    //   - P_ENABLE_COMB_SURV == 0: Banked RAM32M (1R1W per copy, 3R1W groups)
    //     + compact 1-bit (2W) or 2-bit (3W) Live-Value Table (LVT) in FFs.
    //   - P_ENABLE_COMB_SURV == 1: FF array supporting single-cycle parallel
    //     snapshot restore on i_br_mispred.
    // ------------------------------------------------------------------------
    logic [31:1] busy_q;
    logic [31:1] wb_rel_mask;
    logic [31:0] eff_busy;
    logic [31:1] wr_hit0;
    logic [31:1] wr_hit1;
    logic [31:1] wr_hit2;

    assign o_busy_bitmap = {busy_q, 1'b0};
    assign eff_busy      = {busy_q & (~wb_rel_mask), 1'b0};

    // Shared one-hot write-hit masks
    always_comb begin
        wr_hit0 = 31'd0;
        wr_hit1 = 31'd0;
        wr_hit2 = 31'd0;
        if (wr0_en && (wr0_rd != p_reg_zero))      wr_hit0[wr0_rd]      = 1'b1;
        if (wr1_en && (i_alloc_rd1 != p_reg_zero)) wr_hit1[i_alloc_rd1] = 1'b1;
        if (wr2_en && (i_alloc_rd2 != p_reg_zero)) wr_hit2[i_alloc_rd2] = 1'b1;
    end

    generate
        if (!P_ENABLE_COMB_SURV) begin : g_ram_lvt
            localparam int p_n_banks = p_has_l2 ? 3 : 2;
            localparam int p_n_grp   = (p_n_rd + 2) / 3; // 2 groups (2W) or 3 groups (3W)

            logic               b_we    [0:p_n_banks-1];
            logic [4:0]         b_waddr [0:p_n_banks-1];
            logic [p_tag_w-1:0] b_wdata [0:p_n_banks-1];
            logic [p_tag_w-1:0] b_rdata [0:p_n_banks-1][0:p_n_rd-1];

            assign b_we[0]    = wr0_en;
            assign b_waddr[0] = wr0_rd;
            assign b_wdata[0] = wr0_tag;
            assign b_we[1]    = wr1_en;
            assign b_waddr[1] = i_alloc_rd1;
            assign b_wdata[1] = i_alloc_tag1;
            if (p_has_l2) begin : g_bw2
                assign b_we[2]    = wr2_en;
                assign b_waddr[2] = i_alloc_rd2;
                assign b_wdata[2] = i_alloc_tag2;
            end

            genvar g_b, g_g, g_p;
            for (g_b = 0; g_b < p_n_banks; g_b = g_b + 1) begin : g_bank
                for (g_g = 0; g_g < p_n_grp; g_g = g_g + 1) begin : g_grp
                    logic [p_tag_w-1:0] tag_mem [0:31];

                    always_ff @(posedge clk) begin
                        if (b_we[g_b]) begin
                            tag_mem[b_waddr[g_b]] <= b_wdata[g_b];
                        end
                    end

                    for (g_p = 0; g_p < 3; g_p = g_p + 1) begin : g_rport
                        localparam int p_rp = g_g * 3 + g_p;
                        if (p_rp < p_n_rd) begin : g_rp_en
                            assign b_rdata[g_b][p_rp] = tag_mem[rd_addr[p_rp]];
                        end
                    end
                end
            end

            // Compact LVT (31 x 1b in 2W, 31 x 2b in 3W)
            if (p_has_l2) begin : g_lvt_3w
                logic [31:1] lvt_lo_q;
                logic [31:1] lvt_hi_q;
                logic [31:0] lvt_lo_v;
                logic [31:0] lvt_hi_v;

                assign lvt_lo_v = {lvt_lo_q, 1'b0};
                assign lvt_hi_v = {lvt_hi_q, 1'b0};

                genvar g_r;
                for (g_r = 1; g_r < 32; g_r = g_r + 1) begin : g_lvt3_bit
                    always_ff @(posedge clk) begin
                        if (wr_hit2[g_r]) begin
                            lvt_hi_q[g_r] <= 1'b1;
                            lvt_lo_q[g_r] <= 1'b0;
                        end
                        else if (wr_hit1[g_r]) begin
                            lvt_hi_q[g_r] <= 1'b0;
                            lvt_lo_q[g_r] <= 1'b1;
                        end
                        else if (wr_hit0[g_r]) begin
                            lvt_hi_q[g_r] <= 1'b0;
                            lvt_lo_q[g_r] <= 1'b0;
                        end
                    end
                end

                for (g_p = 0; g_p < p_n_rd; g_p = g_p + 1) begin : g_rmux3
                    logic       sel_hi;
                    logic       sel_lo;
                    logic [4:0] ra;
                    assign ra     = rd_addr[g_p];
                    assign sel_hi = lvt_hi_v[ra];
                    assign sel_lo = lvt_lo_v[ra];
                    assign rd_tag[g_p] = (ra == p_reg_zero) ? {p_tag_w{1'b0}} :
                                         sel_hi             ? b_rdata[2][g_p] :
                                         sel_lo             ? b_rdata[1][g_p] :
                                                              b_rdata[0][g_p];
                end
            end
            else begin : g_lvt_2w
                logic [31:1] lvt_q;
                logic [31:0] lvt_v;

                assign lvt_v = {lvt_q, 1'b0};

                genvar g_r;
                for (g_r = 1; g_r < 32; g_r = g_r + 1) begin : g_lvt2_bit
                    always_ff @(posedge clk) begin
                        if (wr_hit1[g_r]) begin
                            lvt_q[g_r] <= 1'b1;
                        end
                        else if (wr_hit0[g_r]) begin
                            lvt_q[g_r] <= 1'b0;
                        end
                    end
                end

                for (g_p = 0; g_p < p_n_rd; g_p = g_p + 1) begin : g_rmux2
                    logic [4:0] ra;
                    assign ra          = rd_addr[g_p];
                    assign rd_tag[g_p] = (ra == p_reg_zero) ? {p_tag_w{1'b0}} :
                                         lvt_v[ra]          ? b_rdata[1][g_p] :
                                                              b_rdata[0][g_p];
                end
            end
        end
        else begin : g_ff_comb_surv
            logic [p_tag_w-1:0] prod_tag_q    [1:31];
            logic [p_tag_w-1:0] prod_tag_view [0:31];
            assign prod_tag_view[0] = {p_tag_w{1'b0}};

            genvar g_r, g_p;
            for (g_r = 1; g_r < 32; g_r = g_r + 1) begin : g_tag_ff
                assign prod_tag_view[g_r] = prod_tag_q[g_r];
                always_ff @(posedge clk) begin
                    if (i_br_mispred) begin
                        prod_tag_q[g_r] <= i_surv_tag[g_r*p_tag_w +: p_tag_w];
                    end
                    else if (p_has_l2 && wr_hit2[g_r]) begin
                        prod_tag_q[g_r] <= i_alloc_tag2;
                    end
                    else if (wr_hit1[g_r]) begin
                        prod_tag_q[g_r] <= i_alloc_tag1;
                    end
                    else if (wr_hit0[g_r]) begin
                        prod_tag_q[g_r] <= wr0_tag;
                    end
                end
            end

            for (g_p = 0; g_p < p_n_rd; g_p = g_p + 1) begin : g_rd_ff
                assign rd_tag[g_p] = prod_tag_view[rd_addr[g_p]];
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Factored WB tag-matched release (2 or 3 tag comparators) + Busy FFs
    // ------------------------------------------------------------------------
    logic wb_match0;
    logic wb_match1;
    logic wb_match2;

    generate
        if (p_has_l2) begin : g_wbm_3w
            assign wb_match0 = i_wb_valid0 && (i_wb_rd0 != p_reg_zero) && (rd_tag[6] == i_wb_tag0);
            assign wb_match1 = i_wb_valid1 && (i_wb_rd1 != p_reg_zero) && (rd_tag[7] == i_wb_tag1);
            assign wb_match2 = i_wb_valid2 && (i_wb_rd2 != p_reg_zero) && (rd_tag[8] == i_wb_tag2);
        end
        else begin : g_wbm_2w
            assign wb_match0 = i_wb_valid0 && (i_wb_rd0 != p_reg_zero) && (rd_tag[4] == i_wb_tag0);
            assign wb_match1 = i_wb_valid1 && (i_wb_rd1 != p_reg_zero) && (rd_tag[5] == i_wb_tag1);
            assign wb_match2 = 1'b0;
        end
    endgenerate

    always_comb begin
        wb_rel_mask = 31'd0;
        if (wb_match0) wb_rel_mask[i_wb_rd0] = 1'b1;
        if (wb_match1) wb_rel_mask[i_wb_rd1] = 1'b1;
        if (wb_match2) wb_rel_mask[i_wb_rd2] = 1'b1;
    end

    logic [31:1] wr_any_mask;
    assign wr_any_mask = wr_hit0 | wr_hit1 | wr_hit2;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_q <= 31'd0;
        end
        else if (i_flush_all) begin
            busy_q <= 31'd0;
        end
        else if (i_br_mispred) begin
            busy_q <= P_ENABLE_COMB_SURV ? i_surv_busy : 31'd0;
        end
        else begin
            busy_q <= (busy_q & (~wb_rel_mask)) | wr_any_mask;
        end
    end

    // ------------------------------------------------------------------------
    // Base scoreboard query + Intra-group RAW/WAW resolution
    // ------------------------------------------------------------------------
    logic sb_rs1_busy0, sb_rs2_busy0, sb_rs1_busy1, sb_rs2_busy1;
    logic raw1_rs1_from0, raw1_rs2_from0, waw_1_0;

    assign sb_rs1_busy0   = eff_busy[i_rs1_0];
    assign sb_rs2_busy0   = eff_busy[i_rs2_0];
    assign sb_rs1_busy1   = eff_busy[i_rs1_1];
    assign sb_rs2_busy1   = eff_busy[i_rs2_1];

    assign raw1_rs1_from0 = lane_we0 && (i_rs1_1 == i_alloc_rd0);
    assign raw1_rs2_from0 = lane_we0 && (i_rs2_1 == i_alloc_rd0);
    assign waw_1_0        = lane_we1 && lane_we0 && (i_alloc_rd1 == i_alloc_rd0);

    assign o_rs1_busy0    = sb_rs1_busy0;
    assign o_rs1_tag0     = rd_tag[0];
    assign o_rs2_busy0    = sb_rs2_busy0;
    assign o_rs2_tag0     = rd_tag[1];

    assign o_rs1_busy1    = raw1_rs1_from0 ? 1'b1         : sb_rs1_busy1;
    assign o_rs1_tag1     = raw1_rs1_from0 ? i_alloc_tag0 : rd_tag[2];
    assign o_rs2_busy1    = raw1_rs2_from0 ? 1'b1         : sb_rs2_busy1;
    assign o_rs2_tag1     = raw1_rs2_from0 ? i_alloc_tag0 : rd_tag[3];

    generate
        if (p_has_l2) begin : g_sb_lane2
            logic sb_rs1_busy2, sb_rs2_busy2;
            logic raw2_rs1_from1, raw2_rs1_from0;
            logic raw2_rs2_from1, raw2_rs2_from0;
            logic waw_2_0, waw_2_1;

            assign sb_rs1_busy2   = eff_busy[i_rs1_2];
            assign sb_rs2_busy2   = eff_busy[i_rs2_2];

            assign raw2_rs1_from1 = lane_we1 && (i_rs1_2 == i_alloc_rd1);
            assign raw2_rs1_from0 = lane_we0 && (i_rs1_2 == i_alloc_rd0);
            assign raw2_rs2_from1 = lane_we1 && (i_rs2_2 == i_alloc_rd1);
            assign raw2_rs2_from0 = lane_we0 && (i_rs2_2 == i_alloc_rd0);

            assign o_rs1_busy2    = raw2_rs1_from1 ? 1'b1 :
                                    raw2_rs1_from0 ? 1'b1 :
                                                     sb_rs1_busy2;
            assign o_rs1_tag2     = raw2_rs1_from1 ? i_alloc_tag1 :
                                    raw2_rs1_from0 ? i_alloc_tag0 :
                                                     rd_tag[4];

            assign o_rs2_busy2    = raw2_rs2_from1 ? 1'b1 :
                                    raw2_rs2_from0 ? 1'b1 :
                                                     sb_rs2_busy2;
            assign o_rs2_tag2     = raw2_rs2_from1 ? i_alloc_tag1 :
                                    raw2_rs2_from0 ? i_alloc_tag0 :
                                                     rd_tag[5];

            assign waw_2_0        = lane_we2 && lane_we0 && (i_alloc_rd2 == i_alloc_rd0);
            assign waw_2_1        = lane_we2 && lane_we1 && (i_alloc_rd2 == i_alloc_rd1);

            assign o_intra_waw    = {waw_2_1, waw_2_0, waw_1_0};
            assign o_rs1_intra    = {raw2_rs1_from1 || raw2_rs1_from0, raw1_rs1_from0, 1'b0};
            assign o_rs2_intra    = {raw2_rs2_from1 || raw2_rs2_from0, raw1_rs2_from0, 1'b0};
        end
        else begin : g_sb_no_lane2
            assign o_rs1_busy2 = 1'b0;
            assign o_rs1_tag2  = {p_tag_w{1'b0}};
            assign o_rs2_busy2 = 1'b0;
            assign o_rs2_tag2  = {p_tag_w{1'b0}};
            assign o_intra_waw = {2'b00, waw_1_0};
            assign o_rs1_intra = {1'b0, raw1_rs1_from0, 1'b0};
            assign o_rs2_intra = {1'b0, raw1_rs2_from0, 1'b0};

            logic unused_lane2;
            assign unused_lane2 = (^i_rs1_2) ^ (^i_rs2_2)
                                ^ i_alloc_valid2 ^ i_alloc_rd_we2 ^ (^i_alloc_rd2) ^ (^i_alloc_tag2)
                                ^ i_wb_valid2 ^ (^i_wb_rd2) ^ (^i_wb_tag2);
        end
    endgenerate

    logic unused_kill_mask;
    assign unused_kill_mask = (^i_kill_tag_mask)
                            ^ (P_ENABLE_COMB_SURV ? (i_recov_valid ^ (^i_recov_rd) ^ (^i_recov_tag))
                                                  : ((^i_surv_busy) ^ (^i_surv_tag)));

endmodule

`default_nettype wire
