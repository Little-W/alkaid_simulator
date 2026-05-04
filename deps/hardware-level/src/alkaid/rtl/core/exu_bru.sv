/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

module exu_bru (
    input wire clk,
    input wire rst_n,
    input wire req_bjp_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire bjp_op_jal_i,
    input wire bjp_op_beq_i,
    input wire bjp_op_bne_i,
    input wire bjp_op_blt_i,
    input wire bjp_op_bltu_i,
    input wire bjp_op_bge_i,
    input wire bjp_op_bgeu_i,
    input wire bjp_op_jalr_i,
    input wire [`BP_KIND_WIDTH-1:0] bjp_kind_i,
    input wire pred_taken_i,
    input wire is_pred_branch_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_jump_addr_i,
    input wire [`BP_GHR_WIDTH-1:0] pred_ghr_i,
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,

    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,
    input wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_i,
    input wire op1_eq_op2_i,
    input wire op1_ge_op2_signed_i,
    input wire op1_ge_op2_unsigned_i,

    input wire sys_op_fence_i,
    input wire int_assert_i,
    input wire [`INST_ADDR_WIDTH-1:0] int_addr_i,

    output wire jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    output wire branch_feedback_valid_o,
    output wire branch_feedback_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_feedback_target_o,
    output wire [`BP_KIND_WIDTH-1:0] branch_feedback_kind_o,
    output wire [`BP_GHR_WIDTH-1:0] branch_feedback_ghr_o,
    output wire ras_push_valid_o,
    output wire ras_pop_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] ras_push_addr_o,
    output wire misaligned_fetch_o
);
    wire unused_inputs = &{1'b0, clk, rst_n, is_pred_branch_i, int_addr_i, inst_addr_i};

    wire [4:0]  inst_rd = inst_i[11:7];
    wire [4:0]  inst_rs1 = inst_i[19:15];
    wire [11:0] inst_imm12 = inst_i[31:20];
    wire        rd_is_link = (inst_rd == 5'd1) || (inst_rd == 5'd5);
    wire        rs1_is_link = (inst_rs1 == 5'd1) || (inst_rs1 == 5'd5);
    wire        inst_ret = bjp_op_jalr_i && (inst_rd == `ZeroReg) &&
                           rs1_is_link && (inst_imm12 == 12'b0);
    wire        inst_call = (bjp_op_jal_i || bjp_op_jalr_i) && rd_is_link;

    wire cond_branch_op = bjp_op_beq_i  |
                          bjp_op_bne_i  |
                          bjp_op_blt_i  |
                          bjp_op_bltu_i |
                          bjp_op_bge_i  |
                          bjp_op_bgeu_i;

    wire branch_taken = cond_branch_op & (
        (bjp_op_beq_i  &  op1_eq_op2_i) |
        (bjp_op_bne_i  & ~op1_eq_op2_i) |
        (bjp_op_blt_i  & ~op1_ge_op2_signed_i) |
        (bjp_op_bge_i  &  op1_ge_op2_signed_i) |
        (bjp_op_bltu_i & ~op1_ge_op2_unsigned_i) |
        (bjp_op_bgeu_i &  op1_ge_op2_unsigned_i)
    );

    wire [`INST_ADDR_WIDTH-1:0] jalr_target_addr =
        (bjp_adder_result_i & {{(`INST_ADDR_WIDTH-1){1'b1}}, 1'b0});
    wire [`INST_ADDR_WIDTH-1:0] actual_target =
        bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i;
    wire actual_taken = req_bjp_i & (branch_taken | bjp_op_jal_i | bjp_op_jalr_i);
    wire branch_cond = req_bjp_i & (branch_taken | bjp_op_jalr_i);
    wire pred_rollback = is_pred_branch_i & req_bjp_i & ~branch_cond;

`ifdef ALKAID_DYNAMIC_BP
    wire pred_taken = pred_taken_i;
    wire direction_miss = pred_taken ^ actual_taken;
    wire target_miss = pred_taken & actual_taken & (pred_jump_addr_i != actual_target);
    wire jump_flag = sys_op_fence_i | direction_miss | target_miss;

    assign jump_addr_o = sys_op_fence_i ? bjp_next_pc_i :
                         (actual_taken ? actual_target : bjp_next_pc_i);
    assign misaligned_fetch_o = (actual_taken | sys_op_fence_i) && (jump_addr_o[1:0] != 2'b00);
`else
    wire jump_flag = (branch_cond & ~is_pred_branch_i) | sys_op_fence_i | pred_rollback;

    assign jump_addr_o = (sys_op_fence_i || pred_rollback) ? bjp_next_pc_i :
                         (bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i);
    assign misaligned_fetch_o = ((jump_addr_o[1:0] != 2'b00) && (jump_flag || bjp_op_jal_i));
`endif
    assign jump_flag_o = jump_flag & ~misaligned_fetch_o & ~int_assert_i;

    assign branch_feedback_valid_o = req_bjp_i & ~int_assert_i;
    assign branch_feedback_taken_o = actual_taken;
    assign branch_feedback_target_o = actual_target;
    assign branch_feedback_kind_o = req_bjp_i ? bjp_kind_i : BPKIND_INVALID;
    assign branch_feedback_ghr_o = pred_ghr_i;

    assign ras_push_valid_o = req_bjp_i & inst_call & ~inst_ret & ~misaligned_fetch_o & ~int_assert_i;
    assign ras_pop_valid_o = req_bjp_i & inst_ret & ~misaligned_fetch_o & ~int_assert_i;
    assign ras_push_addr_o = bjp_next_pc_i;

endmodule
