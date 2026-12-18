`default_nettype none

// ============================================================================
// Module: p8_ex1_bru
// Description: EX1 Branch Resolution Unit for the 8-stage A520 pipeline.
//              Resolves branch direction & target (BEQ/BNE/BLT/BGE/BLTU/BGEU/
//              JAL/JALR), detects mispredictions against pred_taken/pred_target,
//              computes redirect PC and link PC, and outputs BTB training updates.
//              Uses native CARRY4-inferring subtractor/comparator and adders.
// ============================================================================
module p8_ex1_bru #(
    parameter int P_XLEN = p8_pkg::p_xlen
) (
    input  wire logic              i_valid,
    input  wire logic [3:0]        i_bru_op,
    input  wire logic              i_is_rvc,
    input  wire logic [P_XLEN-1:0] i_pc,
    input  wire logic [P_XLEN-1:0] i_rs1_data,
    input  wire logic [P_XLEN-1:0] i_rs2_data,
    input  wire logic [P_XLEN-1:0] i_imm,
    input  wire logic              i_pred_taken,
    input  wire logic [P_XLEN-1:0] i_pred_target,

    output logic                   o_taken,
    output logic [P_XLEN-1:0]      o_target_pc,
    output logic [P_XLEN-1:0]      o_link_pc,
    output logic                   o_mispred,
    output logic [P_XLEN-1:0]      o_redirect_pc,

    output logic                   o_btb_upd_valid,
    output logic [P_XLEN-1:0]      o_btb_upd_pc,
    output logic                   o_btb_upd_taken,
    output logic [P_XLEN-1:0]      o_btb_upd_target,
    output logic                   o_btb_upd_is_cond,
    output logic                   o_btb_upd_is_jal,
    output logic                   o_btb_upd_is_jalr,
    output logic                   o_btb_upd_mispred
);

    // -------------------------------------------------------------------------
    // Branch type decode
    // -------------------------------------------------------------------------
    logic is_bru_op;
    logic is_jal;
    logic is_jalr;
    logic is_cond;

    assign is_jal  = (i_bru_op == p8_pkg::BR_JAL);
    assign is_jalr = (i_bru_op == p8_pkg::BR_JALR);
    assign is_cond =
           (i_bru_op == p8_pkg::BR_BEQ)
        || (i_bru_op == p8_pkg::BR_BNE)
        || (i_bru_op == p8_pkg::BR_BLT)
        || (i_bru_op == p8_pkg::BR_BGE)
        || (i_bru_op == p8_pkg::BR_BLTU)
        || (i_bru_op == p8_pkg::BR_BGEU);
    assign is_bru_op = is_cond || is_jal || is_jalr;

    // -------------------------------------------------------------------------
    // Shared native CARRY4 subtractor & comparator (EQ/LT/LTU)
    // -------------------------------------------------------------------------
    logic [P_XLEN:0]   sub_full;
    logic [P_XLEN-1:0] sub_diff;
    logic              cmp_eq;
    logic              cmp_lt_u;
    logic              cmp_lt_s;

    assign sub_full = {1'b0, i_rs1_data} + {1'b0, ~i_rs2_data} + {{P_XLEN{1'b0}}, 1'b1};
    assign sub_diff = sub_full[P_XLEN-1:0];
    assign cmp_eq   = (i_rs1_data == i_rs2_data);
    assign cmp_lt_u = ~sub_full[P_XLEN];
    assign cmp_lt_s = (i_rs1_data[P_XLEN-1] ^ i_rs2_data[P_XLEN-1]) ? i_rs1_data[P_XLEN-1] : sub_diff[P_XLEN-1];

    // -------------------------------------------------------------------------
    // Branch Taken Resolution
    // -------------------------------------------------------------------------
    logic taken;

    always_comb begin
        taken = 1'b0;

        case (i_bru_op)
            p8_pkg::BR_BEQ:  taken = cmp_eq;
            p8_pkg::BR_BNE:  taken = ~cmp_eq;
            p8_pkg::BR_BLT:  taken = cmp_lt_s;
            p8_pkg::BR_BGE:  taken = ~cmp_lt_s;
            p8_pkg::BR_BLTU: taken = cmp_lt_u;
            p8_pkg::BR_BGEU: taken = ~cmp_lt_u;
            p8_pkg::BR_JAL,
            p8_pkg::BR_JALR: taken = 1'b1;
            default:         taken = 1'b0;
        endcase
    end

    // -------------------------------------------------------------------------
    // Native CARRY4 Target & Link Adders
    // -------------------------------------------------------------------------
    logic [P_XLEN-1:0] base_pc;
    logic [P_XLEN-1:0] raw_target;
    logic [P_XLEN-1:0] target_pc;
    logic [P_XLEN-1:0] link_pc;

    assign base_pc    = is_jalr ? i_rs1_data : i_pc;
    assign raw_target = base_pc + i_imm;
    assign target_pc  = is_jalr ? {raw_target[P_XLEN-1:1], 1'b0} : raw_target;
    assign link_pc    = i_pc + (i_is_rvc ? P_XLEN'(2) : P_XLEN'(4));

    // -------------------------------------------------------------------------
    // Misprediction Detection & Outputs
    // -------------------------------------------------------------------------
    logic dir_mispred;
    logic tgt_mispred;
    logic mispred;

    assign dir_mispred = (taken != i_pred_taken);
    assign tgt_mispred = taken && (target_pc != i_pred_target);
    assign mispred     = i_valid && is_bru_op && (dir_mispred || tgt_mispred);

    assign o_taken           = taken;
    assign o_target_pc       = target_pc;
    assign o_link_pc         = link_pc;
    assign o_mispred         = mispred;
    assign o_redirect_pc     = taken ? target_pc : link_pc;

    assign o_btb_upd_valid   = i_valid && is_bru_op;
    assign o_btb_upd_pc      = i_pc;
    assign o_btb_upd_taken   = taken;
    assign o_btb_upd_target  = target_pc;
    assign o_btb_upd_is_cond = is_cond;
    assign o_btb_upd_is_jal  = is_jal;
    assign o_btb_upd_is_jalr = is_jalr;
    assign o_btb_upd_mispred = mispred;

endmodule

`default_nettype wire
