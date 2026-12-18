`default_nettype none

// ============================================================================
// Module: p8_ex2_late_alu
// Description: Standalone Cortex-A520 / VeeR EH2 lightweight Late-ALU +
//              Late-BRU execution unit aligned with MEM2 L1D load data return.
//              Allows a load-dependent integer ALU op (ADD/SUB/AND/OR/XOR/SLT/
//              SLTU, 64-bit or 32-bit *W sign-extended when P_XLEN == 64) or
//              conditional branch (BEQ/BNE/BLT/BGE/BLTU/BGEU) to execute on
//              the exact cycle load data arrives from LD0/LD1 without a
//              load-use stall bubble.
//              Uses a single shared native CARRY4 add/sub/compare unit,
//              CARRY4 zero-check for cmp_eq, and FDRE sync-clear for SLT.
// ============================================================================
module p8_ex2_late_alu #(
    parameter int P_XLEN  = p8_pkg::p_xlen,
    parameter int p_tag_w = p8_pkg::p_tag_w
) (
    input  wire logic                clk,
    input  wire logic                rst_n,

    input  wire logic                i_flush,
    input  wire logic                i_valid,
    input  wire logic                i_cancel,

    input  wire logic [p_tag_w-1:0]  i_tag,
    input  wire logic [4:0]          i_rd,
    input  wire logic                i_rd_we,
    input  wire logic [3:0]          i_op,
    input  wire logic                i_is_word_op,

    input  wire logic [P_XLEN-1:0]   i_op_a,
    input  wire logic [P_XLEN-1:0]   i_op_b,
    input  wire logic                i_use_ld0_a,
    input  wire logic                i_use_ld0_b,
    input  wire logic                i_use_ld1_a,
    input  wire logic                i_use_ld1_b,
    input  wire logic [P_XLEN-1:0]   i_ld0_data,
    input  wire logic [P_XLEN-1:0]   i_ld1_data,

    // Optional Late-BRU sideband for load-dependent conditional branches
    // (tie i_is_branch=0, i_bru_op=0, i_pred_taken=0 when used as ALU-only)
    input  wire logic                i_is_branch,
    input  wire logic [3:0]          i_bru_op,
    input  wire logic                i_pred_taken,
    input  wire logic                i_tgt_mismatch,

    output p8_pkg::wb_pkt_t          o_wb,
    output p8_pkg::wakeup_pkt_t      o_wakeup,

    output logic                     o_br_valid,
    output logic                     o_br_taken,
    output logic                     o_br_mispred
);

    localparam int         p_xlen     = P_XLEN;
    localparam logic [4:0] p_reg_zero = 5'd0;

    // ------------------------------------------------------------------------
    // Operand bypass muxes (LD0 > LD1 > pre-read operand)
    // ------------------------------------------------------------------------
    logic [p_xlen-1:0] op_a_eff;
    logic [p_xlen-1:0] op_b_eff;

    assign op_a_eff =
        i_use_ld0_a ? i_ld0_data :
        i_use_ld1_a ? i_ld1_data :
                      i_op_a;

    assign op_b_eff =
        i_use_ld0_b ? i_ld0_data :
        i_use_ld1_b ? i_ld1_data :
                      i_op_b;

    // ------------------------------------------------------------------------
    // Single shared native CARRY4 add/sub/compare (cmp_eq via CARRY4 zero-check)
    // ------------------------------------------------------------------------
    logic              do_sub;
    logic [p_xlen-1:0] b_eff;
    logic [p_xlen+1:0] add_ext;
    logic [p_xlen-1:0] add_sum;
    logic              cmp_eq;
    logic              slt_bit;
    logic              sltu_bit;
    logic              cmp_bit;

    assign do_sub =
           i_is_branch
        || (i_op == p8_pkg::ALU_SUB)
        || (i_op == p8_pkg::ALU_SLT)
        || (i_op == p8_pkg::ALU_SLTU);

    assign b_eff    = op_b_eff ^ {p_xlen{do_sub}};
    assign add_ext  = {1'b0, op_a_eff, do_sub} + {1'b0, b_eff, do_sub};
    assign add_sum  = add_ext[p_xlen:1];

    generate
        begin : g_cmp_eq_carry
            localparam int p_z_grps = (p_xlen + 5) / 6;
            logic [p_z_grps-1:0] z_grp;
            logic [p_z_grps:0]   z_sum;

            for (genvar gk = 0; gk < p_z_grps - 1; gk = gk + 1) begin : g_z6
                assign z_grp[gk] = ~(|add_sum[gk*6 +: 6]);
            end
            assign z_grp[p_z_grps-1] = ~(|add_sum[p_xlen-1 : (p_z_grps-1)*6]);
            assign z_sum             = {1'b0, z_grp} + (p_z_grps + 1)'(1);
            assign cmp_eq            = z_sum[p_z_grps];
        end
    endgenerate

    assign sltu_bit = ~add_ext[p_xlen+1];
    assign slt_bit  = (op_a_eff[p_xlen-1] ^ op_b_eff[p_xlen-1]) ? op_a_eff[p_xlen-1] : add_sum[p_xlen-1];
    assign cmp_bit  = (i_op == p8_pkg::ALU_SLTU) ? sltu_bit : slt_bit;

    // ------------------------------------------------------------------------
    // Compact bitwise logic + ALU result selection + RV64 *W sign-extension
    // ------------------------------------------------------------------------
    logic [1:0]        logic_sel;
    logic [p_xlen-1:0] logic_res;
    logic              is_logic;
    logic              is_slt;
    logic [p_xlen-1:0] raw_res;
    logic [p_xlen-1:0] alu_res;

    assign is_logic = (i_op == p8_pkg::ALU_XOR) || (i_op == p8_pkg::ALU_OR) || (i_op == p8_pkg::ALU_AND);
    assign is_slt   = (i_op == p8_pkg::ALU_SLT) || (i_op == p8_pkg::ALU_SLTU);

    assign logic_sel =
        (i_op == p8_pkg::ALU_AND) ? 2'b10 :
        (i_op == p8_pkg::ALU_OR)  ? 2'b01 :
                                    2'b00;

    always_comb begin
        case (logic_sel)
            2'b00:   logic_res = op_a_eff ^ op_b_eff;
            2'b01:   logic_res = op_a_eff | op_b_eff;
            default: logic_res = op_a_eff & op_b_eff;
        endcase
    end

    assign raw_res[0]          = is_slt ? cmp_bit : (is_logic ? logic_res[0] : add_sum[0]);
    assign raw_res[p_xlen-1:1] = is_logic ? logic_res[p_xlen-1:1] : add_sum[p_xlen-1:1];

    generate
        if (P_XLEN == 64) begin : g_res_64
            assign alu_res = i_is_word_op ? {{32{raw_res[31]}}, raw_res[31:0]} : raw_res;
        end
        else begin : g_res_32
            logic unused_is_word_op;
            assign unused_is_word_op = i_is_word_op;
            assign alu_res           = raw_res;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Late-BRU conditional branch resolution (BEQ/BNE/BLT/BGE/BLTU/BGEU)
    // ------------------------------------------------------------------------
    logic br_taken_comb;

    always_comb begin
        br_taken_comb = 1'b0;

        case (i_bru_op)
            p8_pkg::BR_BEQ:  br_taken_comb = cmp_eq;
            p8_pkg::BR_BNE:  br_taken_comb = ~cmp_eq;
            p8_pkg::BR_BLT:  br_taken_comb = slt_bit;
            p8_pkg::BR_BGE:  br_taken_comb = ~slt_bit;
            p8_pkg::BR_BLTU: br_taken_comb = sltu_bit;
            p8_pkg::BR_BGEU: br_taken_comb = ~sltu_bit;
            default:         br_taken_comb = 1'b0;
        endcase
    end

    // ------------------------------------------------------------------------
    // Stage control & registered outputs
    // ------------------------------------------------------------------------
    logic fire_any;
    logic fire_alu;
    logic fire_br;
    logic rd_we_eff;
    logic br_mispred_comb;

    assign fire_any        = i_valid && (!i_flush) && (!i_cancel);
    assign fire_alu        = fire_any && (!i_is_branch);
    assign fire_br         = fire_any && i_is_branch;
    assign rd_we_eff       = fire_alu && i_rd_we && (i_rd != p_reg_zero);
    assign br_mispred_comb = (br_taken_comb ^ i_pred_taken) || (br_taken_comb && i_tgt_mismatch);

    logic               wb_valid_q;
    logic               wk_valid_q;
    logic               rd_we_q;
    logic [p_tag_w-1:0] tag_q;
    logic [4:0]         rd_q;
    logic [p_xlen-1:0]  data_q;
    logic               br_valid_q;
    logic               br_taken_q;
    logic               br_mispred_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_valid_q   <= 1'b0;
            wk_valid_q   <= 1'b0;
            rd_we_q      <= 1'b0;
            br_valid_q   <= 1'b0;
            br_taken_q   <= 1'b0;
            br_mispred_q <= 1'b0;
        end
        else begin
            wb_valid_q   <= fire_any;
            wk_valid_q   <= rd_we_eff;
            rd_we_q      <= rd_we_eff;
            br_valid_q   <= fire_br;
            br_taken_q   <= fire_br && br_taken_comb;
            br_mispred_q <= fire_br && br_mispred_comb;
        end
    end

    always_ff @(posedge clk) begin
        if (fire_any) begin
            tag_q     <= i_tag;
            rd_q      <= i_rd;
            data_q[0] <= alu_res[0];
        end
    end

    always_ff @(posedge clk) begin
        if (fire_any && is_slt) begin
            data_q[p_xlen-1:1] <= {(p_xlen - 1){1'b0}};
        end
        else if (fire_any) begin
            data_q[p_xlen-1:1] <= alu_res[p_xlen-1:1];
        end
    end

    // ------------------------------------------------------------------------
    // Output packet packing
    // ------------------------------------------------------------------------
    assign o_wb.valid     = wb_valid_q;
    assign o_wb.tag       = tag_q;
    assign o_wb.rd        = rd_q;
    assign o_wb.rd_we     = rd_we_q;
    assign o_wb.exc_valid = 1'b0;
    assign o_wb.exc_cause = 4'd0;
    assign o_wb.tval      = {p8_pkg::p_xlen{1'b0}};

    assign o_wakeup.valid = wk_valid_q;
    assign o_wakeup.tag   = tag_q;
    assign o_wakeup.rd    = rd_q;

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_pkt_data_match
            assign o_wb.data     = data_q;
            assign o_wakeup.data = data_q;
        end
        else begin : g_pkt_data_ext
            assign o_wb.data     = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, data_q};
            assign o_wakeup.data = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, data_q};
        end
    endgenerate

    assign o_br_valid   = br_valid_q;
    assign o_br_taken   = br_taken_q;
    assign o_br_mispred = br_mispred_q;

endmodule

`default_nettype wire
