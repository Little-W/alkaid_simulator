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
    input wire        rst_n,
    input wire        req_bjp_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire        bjp_op_jal_i,     // JAL指令标志
    input wire        bjp_op_beq_i,
    input wire        bjp_op_bne_i,
    input wire        bjp_op_blt_i,
    input wire        bjp_op_bltu_i,
    input wire        bjp_op_bge_i,
    input wire        bjp_op_bgeu_i,
    input wire        bjp_op_jalr_i,    // JALR指令标志
    input wire        is_pred_branch_i, // 前级是否进行了分支预测
    input wire [`INST_ADDR_WIDTH-1:0] pred_jump_addr_i,

    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,
    input wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_i,
    input wire        op1_eq_op2_i,
    input wire        op1_ge_op2_signed_i,
    input wire        op1_ge_op2_unsigned_i,

    input wire                        sys_op_fence_i,  // FENCE指令
    // 中断信号
    input wire                        int_assert_i,
    input wire [`INST_ADDR_WIDTH-1:0] int_addr_i,

    // 跳转输出
    output wire                        jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    output wire                        branch_feedback_valid_o,
    output wire                        branch_feedback_taken_o,
    output wire                        ras_push_valid_o,
    output wire                        ras_pop_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] ras_push_addr_o,
    // 非对齐跳转信号
    output wire                        misaligned_fetch_o
);
    // 内部信号
    wire        jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] jalr_target_addr;
    wire        branch_taken;
    wire        jump_taken;
    wire        cond_branch_op;
    wire [4:0]  inst_rd = inst_i[11:7];
    wire [4:0]  inst_rs1 = inst_i[19:15];
    wire [11:0] inst_imm12 = inst_i[31:20];
    wire        rd_is_link = (inst_rd == 5'd1) || (inst_rd == 5'd5);
    wire        rs1_is_link = (inst_rs1 == 5'd1) || (inst_rs1 == 5'd5);
    wire        inst_ret = bjp_op_jalr_i && (inst_rd == `ZeroReg) && rs1_is_link && (inst_imm12 == 12'b0);
    wire        inst_call = (bjp_op_jal_i || bjp_op_jalr_i) && rd_is_link;

    // 使用dispatch_pipe传递下来的比较结果
    wire op1_eq_op2          = op1_eq_op2_i;
    wire op1_ge_op2_signed   = op1_ge_op2_signed_i;
    wire op1_ge_op2_unsigned = op1_ge_op2_unsigned_i;

    assign cond_branch_op = bjp_op_beq_i  |
                            bjp_op_bne_i  |
                            bjp_op_blt_i  |
                            bjp_op_bltu_i |
                            bjp_op_bge_i  |
                            bjp_op_bgeu_i;

    assign branch_taken = cond_branch_op & (
        (bjp_op_beq_i  &  op1_eq_op2) |
        (bjp_op_bne_i  & ~op1_eq_op2) |
        (bjp_op_blt_i  & ~op1_ge_op2_signed) |
        (bjp_op_bge_i  &  op1_ge_op2_signed) |
        (bjp_op_bltu_i & ~op1_ge_op2_unsigned) |
        (bjp_op_bgeu_i &  op1_ge_op2_unsigned)
    );

    // JALR目标地址需要清除最低位
    assign jalr_target_addr = (bjp_adder_result_i & {{(`INST_ADDR_WIDTH-1){1'b1}}, 1'b0});
    wire pred_branch_wrong_target = cond_branch_op &
                                    is_pred_branch_i &
                                    branch_taken &
                                    (pred_jump_addr_i != bjp_adder_result_i);
    wire pred_branch_rollback = cond_branch_op & is_pred_branch_i & ~branch_taken;
    assign jump_taken = branch_taken | bjp_op_jal_i | bjp_op_jalr_i | sys_op_fence_i;

    assign jump_flag = (branch_taken & (~is_pred_branch_i | pred_branch_wrong_target)) |
                       bjp_op_jalr_i |
                       sys_op_fence_i |
                       pred_branch_rollback;

    // 跳转地址选择逻辑
    assign jump_addr_o = (sys_op_fence_i || pred_branch_rollback) ? bjp_next_pc_i :
                         (bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i);

    assign misaligned_fetch_o = jump_taken && (jump_addr_o[1:0] != 2'b00);

    assign jump_flag_o = jump_flag & ~misaligned_fetch_o & ~int_assert_i;  // 跳转标志输出，排除预测回退情况，并屏蔽中断
    assign branch_feedback_valid_o = cond_branch_op & ~int_assert_i;
    assign branch_feedback_taken_o = branch_taken;
    assign ras_push_valid_o = req_bjp_i & inst_call & ~inst_ret & ~misaligned_fetch_o & ~int_assert_i;
    assign ras_pop_valid_o = req_bjp_i & inst_ret & ~misaligned_fetch_o & ~int_assert_i;
    assign ras_push_addr_o = bjp_next_pc_i;

endmodule
