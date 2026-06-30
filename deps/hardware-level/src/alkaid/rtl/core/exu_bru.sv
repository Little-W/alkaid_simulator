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
    input wire rst_n,
    input wire req_bjp_i,
    input wire bjp_op_jal_i,     // JAL指令标志
    input wire bjp_op_beq_i,
    input wire bjp_op_bne_i,
    input wire bjp_op_blt_i,
    input wire bjp_op_bltu_i,
    input wire bjp_op_bge_i,
    input wire bjp_op_bgeu_i,
    input wire bjp_op_jalr_i,    // JALR指令标志
    input wire is_pred_branch_i, // 前级是否进行了分支预测
    input wire is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_i,

    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,
    input wire                        inst_len_2_i,
    input wire [ `REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire [ `REG_DATA_WIDTH-1:0] reg1_rdata_i,
    input wire                        bjp_pass_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] bjp_bypass_data_op1_i,
    input wire                        alu_compare_eq_i,
    input wire                        alu_compare_lt_signed_i,
    input wire                        alu_compare_lt_unsigned_i,
    input wire                        sys_op_fence_i,  // FENCE指令
    // 中断信号
    input wire                        int_assert_i,
    input wire [`INST_ADDR_WIDTH-1:0] int_addr_i,

    // 跳转输出
    output wire                        jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    output wire                        fast_rollback_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_next_addr_o,
    output wire                        bp_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_update_target_o,
    output wire [`BP_KIND_WIDTH-1:0]   bp_update_kind_o,
    output wire                        bp_update_taken_o,
    output wire                        bp_update_redirect_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] bp_update_history_o,
    output wire                        bp_update_static_taken_o,
    output wire                        bp_update_backward_o,
    output wire                        jalr_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_o,
    // 非对齐跳转信号
    output wire                        misaligned_fetch_o
);
    // 内部信号
    wire                        jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] jalr_target_addr;
    wire                        branch_cond;

    wire [ `REG_DATA_WIDTH-1:0] bru_op1 =
        bjp_pass_op1_i ? bjp_bypass_data_op1_i : reg1_rdata_i;

    // 预测回退条件：当预测分支但实际不需要跳转
    assign branch_cond = req_bjp_i & (
        bjp_op_jal_i |
        (bjp_op_beq_i  &  alu_compare_eq_i) |
        (bjp_op_bne_i  & ~alu_compare_eq_i) |
        (bjp_op_blt_i  &  alu_compare_lt_signed_i) |
        (bjp_op_bge_i  & ~alu_compare_lt_signed_i) |
        (bjp_op_bltu_i &  alu_compare_lt_unsigned_i) |
        (bjp_op_bgeu_i & ~alu_compare_lt_unsigned_i) |
        bjp_op_jalr_i
    );
    wire pred_rollback = is_pred_branch_i & req_bjp_i & ~branch_cond;
    wire pred_jalr_miss = is_pred_jalr_i & req_bjp_i & bjp_op_jalr_i &
                          (jalr_target_addr != pred_target_i);
    wire cond_branch_req = req_bjp_i & (
        bjp_op_beq_i | bjp_op_bne_i | bjp_op_blt_i |
        bjp_op_bltu_i | bjp_op_bge_i | bjp_op_bgeu_i
    );
    wire pred_branch_target_miss =
        is_pred_branch_i && req_bjp_i && !bjp_op_jalr_i && branch_cond &&
        (bjp_adder_result_i != pred_target_i);

    wire [`INST_ADDR_WIDTH-1:0] jalr_target_sum =
        bru_op1[`INST_ADDR_WIDTH-1:0] + dec_imm_i[`INST_ADDR_WIDTH-1:0];
`ifdef ALKAID_ENABLE_C
    wire [`INST_ADDR_WIDTH-1:0] inst_step =
        inst_len_2_i ? `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4;
    wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc =
        bp_update_pc_i + inst_step;
    wire [`INST_ADDR_WIDTH-1:0] bjp_next_next_pc =
        bjp_next_pc + `INST_ADDR_WIDTH'd4;
`else
    wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc =
        bp_update_pc_i + `INST_ADDR_WIDTH'd4;
    wire [`INST_ADDR_WIDTH-1:0] bjp_next_next_pc =
        bp_update_pc_i + `INST_ADDR_WIDTH'd8;
`endif

    // JALR目标地址需要清除最低位
    assign jalr_target_addr = (jalr_target_sum & ~`INST_ADDR_WIDTH'h1);

    // 跳转标志判断，增加预测回退条件
    assign jump_flag = (branch_cond & ~is_pred_branch_i & ~is_pred_jalr_i) |
                       pred_branch_target_miss | pred_jalr_miss |
                       pred_rollback;

    // 跳转地址选择逻辑
    assign jump_addr_o = pred_jalr_miss ? jalr_target_addr :
                         pred_branch_target_miss ? bjp_adder_result_i :
                         pred_rollback ? bjp_next_pc :
                         (bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i);
    assign fast_rollback_valid_o = pred_rollback & ~misaligned_fetch_o & ~int_assert_i;
    assign fast_rollback_addr_o = bjp_next_pc;
    assign fast_rollback_next_addr_o = bjp_next_next_pc;

    wire pc_only_update = req_bjp_i &&
                          (cond_branch_req || bjp_op_jal_i || bjp_op_jalr_i);
    assign bp_update_valid_o = pc_only_update & ~int_assert_i;
    assign bp_update_pc_o    = bp_update_pc_i;
    assign bp_update_target_o = bjp_op_jalr_i ? jalr_target_addr :
                                bjp_adder_result_i;
    assign bp_update_kind_o =
        cond_branch_req ? `BPKIND_BRANCH :
        bjp_op_jal_i    ? `BPKIND_JAL :
        bjp_op_jalr_i   ? `BPKIND_INDIRECT :
                          `BPKIND_INVALID;
    assign bp_update_taken_o = branch_cond;
    assign bp_update_redirect_o = jump_flag & ~misaligned_fetch_o & ~int_assert_i;
    assign bp_update_history_o = pred_history_i;
    wire bp_update_backward = dec_imm_i[`INST_ADDR_WIDTH-1];
    wire bp_update_forward_likely =
        !bp_update_backward && (bjp_op_bne_i || bjp_op_bgeu_i);
    assign bp_update_static_taken_o =
        bp_update_backward || bp_update_forward_likely;
    assign bp_update_backward_o = bp_update_backward;
    assign jalr_update_valid_o = req_bjp_i & bjp_op_jalr_i & ~int_assert_i;
    assign jalr_update_pc_o = bp_update_pc_i;
    assign jalr_update_target_o = jalr_target_addr;

    // 非对齐跳转是异常，预测分支实际跳转时也必须上报。
    wire branch_target_active = branch_cond & ~bjp_op_jalr_i;
`ifdef ALKAID_ENABLE_C
    wire jal_target_misaligned = bjp_adder_result_i[0];
    wire jalr_target_misaligned = jalr_target_addr[0];
`else
    wire jal_target_misaligned = bjp_adder_result_i[1];
    wire jalr_target_misaligned = jalr_target_addr[1];
`endif
    assign misaligned_fetch_o =
        req_bjp_i &&
        ((bjp_op_jal_i && jal_target_misaligned) ||
         (bjp_op_jalr_i && jalr_target_misaligned) ||
         (branch_target_active && jal_target_misaligned));

    assign jump_flag_o = jump_flag & ~misaligned_fetch_o & ~int_assert_i;  // 跳转标志输出，排除预测回退情况，并屏蔽中断

endmodule
