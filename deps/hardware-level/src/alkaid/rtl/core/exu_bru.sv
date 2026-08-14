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

// BRU 根据分支比较和预测信息生成跳转地址修正、异常请求和预测更新

module exu_bru #(
    parameter bit ENABLE_C = 1'b0,
    parameter bit ENABLE_BPU_LEGACY = 1'b1,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2,
    // PIPELINE_STAGES 选择流水级数，并保持位置参数接口兼容
    parameter int PIPELINE_STAGES = 5
) (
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
    input wire pred_taken_i,
    input wire is_pred_branch_i, // 前级是否进行了分支预测
    input wire is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0] pred_ghr_i,

    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire                        inst_len_2_i,
    input wire [ `REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire [ `REG_DATA_WIDTH-1:0] reg1_rdata_i,
    input wire                        bjp_pass_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] bjp_bypass_data_op1_i,
    input wire                        cond_branch_taken_i,
    input wire                        sys_op_fence_i,  // FENCE指令
    // 中断信号
    input wire                        int_assert_i,

    // 跳转输出
    output wire                        jump_flag_o,
    // 目标对齐异常必须抑制处理器 PC 修正，但仍须立即取消较晚发射动作将通用取消有效位与处理器跳转修正分离，
    // 使普通分支路径不携带较晚到达的对齐条件
    // 各刷新使用点仍通过该取消有效位保持一致行为
    output wire                        flush_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_sequential_addr_o,
    output wire                        ifu_generic_redirect_o,
    output wire                        cond_taken_redirect_o,
    output wire                        cond_rollback_redirect_o,
    output wire                        bp_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_o,
    output wire                        bp_update_taken_o,
    output wire                        bp_update_static_taken_o,
    output wire                        bp_update_backward_o,
    output wire                        bp_enh_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_target_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_next_o,
    output wire [`BP_KIND_WIDTH-1:0]   bp_enh_update_kind_o,
    output wire                        bp_enh_update_taken_o,
    output wire [BPU_GHR_BITS-1:0]     bp_enh_update_ghr_o,
    output wire                        jalr_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_o,
    // 非对齐跳转信号
    output wire                        misaligned_fetch_o,
    output wire                        link_misaligned_o
);
    // 内部信号
    wire                        jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] jalr_target_addr;
    wire                        branch_cond;
    wire                        ifu_generic_redirect_raw;
    wire fixed_legacy_no_c =
        ENABLE_BPU_LEGACY && !ENABLE_BPU_ENHANCED && !ENABLE_C;

    wire [ `REG_DATA_WIDTH-1:0] bru_op1 =
        bjp_pass_op1_i ? bjp_bypass_data_op1_i : reg1_rdata_i;

    // 预测回退条件：当预测分支但实际不需要跳转
    // 旁路数据组在本地操作数选择器及比较器旁解析请求资格化的条件分支该模块中的操作位仅用于分支分类和静态预测策略
    wire cond_branch_taken = cond_branch_taken_i;
    assign branch_cond = cond_branch_taken | (req_bjp_i & bjp_op_jalr_i);
    wire pred_rollback = is_pred_branch_i & req_bjp_i & ~cond_branch_taken;
    wire pred_jalr_miss = is_pred_jalr_i & req_bjp_i & bjp_op_jalr_i &
                          (jalr_target_addr != pred_target_i);
    wire cond_branch_req = req_bjp_i & (
        bjp_op_beq_i | bjp_op_bne_i | bjp_op_blt_i |
        bjp_op_bltu_i | bjp_op_bge_i | bjp_op_bgeu_i
    );
    wire legacy_noncond_redirect =
        pred_jalr_miss | sys_op_fence_i |
        (req_bjp_i && bjp_op_jalr_i &&
         !is_pred_branch_i && !is_pred_jalr_i);
    wire pred_branch_target_miss;
    generate
        if (ENABLE_C) begin : gen_c_branch_target_check
            assign pred_branch_target_miss =
                is_pred_branch_i && cond_branch_req && cond_branch_taken &&
                (bjp_adder_result_i != pred_target_i);
        end else begin : gen_no_c_branch_target_check
            assign pred_branch_target_miss = 1'b0;
        end
    endgenerate

    wire [`INST_ADDR_WIDTH-1:0] jalr_target_sum =
        bru_op1[`INST_ADDR_WIDTH-1:0] + dec_imm_i[`INST_ADDR_WIDTH-1:0];
    wire [`INST_ADDR_WIDTH-1:0] inst_step;
    wire [`INST_ADDR_WIDTH-1:0] bjp_next_next_pc;

    generate
        if (ENABLE_C) begin : gen_c_pc_step
            assign inst_step = inst_len_2_i ? `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4;
        end else begin : gen_no_c_pc_step
            assign inst_step = `INST_ADDR_WIDTH'd4;
        end
    endgenerate

    wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc =
        bp_update_pc_i + inst_step;

    // 在较晚方向决定前形成每个可能的恢复地址条件分支比较可选择其中一条总线，
    // 但不再位于 BPU 恢复寄存器输入的另一条 32 位 +4 进位链之前
    wire [`INST_ADDR_WIDTH-1:0] branch_target_next_pc =
        bjp_adder_result_i + `INST_ADDR_WIDTH'd4;
    wire [`INST_ADDR_WIDTH-1:0] jalr_target_next_pc =
        jalr_target_addr + `INST_ADDR_WIDTH'd4;

    generate
        if (ENABLE_C) begin : gen_c_rollback_next_pc
            assign bjp_next_next_pc = bjp_next_pc + `INST_ADDR_WIDTH'd4;
        end else begin : gen_no_c_rollback_next_pc
            assign bjp_next_next_pc = bp_update_pc_i + `INST_ADDR_WIDTH'd8;
        end
    endgenerate

    // JALR目标地址需要清除最低位
    assign jalr_target_addr = (jalr_target_sum & ~`INST_ADDR_WIDTH'h1);
    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_bpu_controls
            wire redirect_actual_taken =
                req_bjp_i &&
                (bjp_op_jal_i || bjp_op_jalr_i ||
                 (cond_branch_req && cond_branch_taken));
            // The fixed-width generic recovery lane handles only non-branch
            // direction changes.  Keep that classification independent of
            // the late conditional comparator; conditional direction misses
            // use the two dedicated one-bit events below.
            wire noncond_actual_taken =
                req_bjp_i && (bjp_op_jal_i || bjp_op_jalr_i);
            wire noncond_direction_miss =
                !cond_branch_req &&
                ((pred_taken_i && !noncond_actual_taken) ||
                 (!pred_taken_i && noncond_actual_taken));
            wire [`INST_ADDR_WIDTH-1:0] redirect_target =
                bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i;
            wire redirect_not_taken = pred_taken_i && !redirect_actual_taken;
            wire redirect_new_taken = !pred_taken_i && redirect_actual_taken;
            wire redirect_target_miss =
                pred_taken_i && redirect_actual_taken &&
                (pred_target_i != redirect_target);

            wire update_actual_taken =
                req_bjp_i &&
                (bjp_op_jal_i || bjp_op_jalr_i ||
                 (cond_branch_req && cond_branch_taken));
            wire [`INST_ADDR_WIDTH-1:0] update_actual_target =
                bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i;

            assign jump_flag =
                redirect_not_taken | redirect_new_taken |
                redirect_target_miss | sys_op_fence_i;
            // Fixed-width conditional direction misses use their two narrow
            // event outputs below.  Keep the branch result out of the generic
            // IFU qualifier for that case; target mismatches, JAL/JALR and
            // fence still retain the common BRU recovery path.
            if (!ENABLE_C) begin : gen_no_c_enhanced_generic_redirect
                assign ifu_generic_redirect_raw =
                    sys_op_fence_i || redirect_target_miss ||
                    noncond_direction_miss;
            end else begin : gen_c_enhanced_generic_redirect
                assign ifu_generic_redirect_raw = jump_flag;
            end
            assign jump_addr_o =
                (redirect_not_taken || sys_op_fence_i) ? bjp_next_pc :
                redirect_target;
            assign jump_sequential_addr_o =
                (redirect_not_taken || sys_op_fence_i) ? bjp_next_next_pc :
                bjp_op_jalr_i ? jalr_target_next_pc :
                branch_target_next_pc;
            wire [`REG_ADDR_WIDTH-1:0] bpu_inst_rd = inst_i[11:7];
            wire [`REG_ADDR_WIDTH-1:0] bpu_inst_rs1 = inst_i[19:15];
            wire bpu_link_rd =
                (bpu_inst_rd == 5'd1) || (bpu_inst_rd == 5'd5);
            wire bpu_ret_rs1 =
                (bpu_inst_rs1 == 5'd1) || (bpu_inst_rs1 == 5'd5);
            wire bpu_jalr_ret =
                bjp_op_jalr_i && (bpu_inst_rd == 5'd0) && bpu_ret_rs1 &&
                (dec_imm_i[`INST_ADDR_WIDTH-1:0] ==
                 {`INST_ADDR_WIDTH{1'b0}});
            wire [`BP_KIND_WIDTH-1:0] bpu_update_kind =
                !req_bjp_i ? `BPKIND_INVALID :
                cond_branch_req ? `BPKIND_BRANCH :
                bjp_op_jal_i ?
                    (bpu_link_rd ? `BPKIND_CALL : `BPKIND_JAL) :
                bjp_op_jalr_i ?
                    (bpu_jalr_ret ? `BPKIND_RET :
                     (bpu_link_rd ? `BPKIND_ICALL : `BPKIND_INDIRECT)) :
                `BPKIND_INVALID;

            assign bp_enh_update_valid_o =
                (req_bjp_i || pred_taken_i) && ~int_assert_i;
            assign bp_enh_update_pc_o = bp_update_pc_i;
            assign bp_enh_update_target_o = update_actual_target;
            assign bp_enh_update_next_o = bjp_next_pc;
            assign bp_enh_update_kind_o = bpu_update_kind;
            assign bp_enh_update_taken_o = update_actual_taken;
            assign bp_enh_update_ghr_o = pred_ghr_i;
        end else if (ENABLE_BPU_LEGACY) begin : gen_legacy_bpu_controls
            if (!ENABLE_C) begin : gen_no_c_jump_flag
                // 固定宽度预测不存在条件目标未命中直接由已解析比较表达 PC 修正真值表，
                // 使综合将最终决定吸收到一个 LUT，而不与共享 branch_cond 或门串接
                wire independent_redirect =
                    pred_jalr_miss | sys_op_fence_i;

                assign jump_flag =
                    independent_redirect |
                    (cond_branch_taken &&
                     ~is_pred_branch_i && ~is_pred_jalr_i) |
                    (req_bjp_i && bjp_op_jalr_i &&
                     ~is_pred_branch_i && ~is_pred_jalr_i) |
                    (is_pred_branch_i && req_bjp_i &&
                     ~cond_branch_taken);
            end else begin : gen_c_jump_flag
                assign jump_flag =
                    (branch_cond & ~is_pred_branch_i & ~is_pred_jalr_i) |
                    pred_branch_target_miss | pred_jalr_miss |
                    sys_op_fence_i | pred_rollback;
            end
            assign jump_addr_o =
                pred_jalr_miss ? jalr_target_addr :
                pred_branch_target_miss ? bjp_adder_result_i :
                (sys_op_fence_i || pred_rollback) ? bjp_next_pc :
                (bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i);
            assign jump_sequential_addr_o =
                jump_addr_o + `INST_ADDR_WIDTH'd4;

            assign ifu_generic_redirect_raw =
                fixed_legacy_no_c ? legacy_noncond_redirect : jump_flag;

            assign bp_enh_update_valid_o = 1'b0;
            assign bp_enh_update_pc_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_next_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_kind_o = `BPKIND_INVALID;
            assign bp_enh_update_taken_o = 1'b0;
            assign bp_enh_update_ghr_o = {BPU_GHR_BITS{1'b0}};
        end else begin : gen_no_bpu_controls
            // 无预测器时，每个处理器跳转控制转移均在此修正取指地址特别是必须包含 JAL：
            // 遗留模式通常在 IFU 中投机使用它
            wire actual_taken =
                req_bjp_i &&
                (bjp_op_jal_i || bjp_op_jalr_i || cond_branch_taken);

            assign jump_flag = actual_taken || sys_op_fence_i;
            assign jump_addr_o =
                sys_op_fence_i ? bjp_next_pc :
                bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i;
            assign jump_sequential_addr_o =
                jump_addr_o + `INST_ADDR_WIDTH'd4;

            assign ifu_generic_redirect_raw = jump_flag;

            assign bp_enh_update_valid_o = 1'b0;
            assign bp_enh_update_pc_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_next_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_kind_o = `BPKIND_INVALID;
            assign bp_enh_update_taken_o = 1'b0;
            assign bp_enh_update_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate
    wire cond_branch = cond_branch_req;
    assign bp_update_valid_o = cond_branch & ~int_assert_i;
    assign bp_update_pc_o    = bp_update_pc_i;
    assign bp_update_taken_o = branch_cond;
    wire bp_update_backward = dec_imm_i[`INST_ADDR_WIDTH-1];
    wire bp_update_forward_likely =
        !bp_update_backward && (bjp_op_bne_i || bjp_op_bgeu_i);
    assign bp_update_static_taken_o =
        bp_update_backward || bp_update_forward_likely;
    assign bp_update_backward_o = bp_update_backward;

    assign jalr_update_valid_o = req_bjp_i & bjp_op_jalr_i & ~int_assert_i;
    assign jalr_update_pc_o = bp_update_pc_i;
    assign jalr_update_target_o = jalr_target_addr;

    // 非对齐跳转是异常，预测分支实际跳转时也必须上报
    wire branch_target_active = cond_branch_taken;
    wire jal_target_misaligned;
    wire jalr_target_misaligned;

    generate
        if (ENABLE_C) begin : gen_c_target_alignment
            assign jal_target_misaligned = bjp_adder_result_i[0];
            assign jalr_target_misaligned = jalr_target_addr[0];
        end else begin : gen_no_c_target_alignment
            assign jal_target_misaligned = bjp_adder_result_i[1];
            assign jalr_target_misaligned = jalr_target_addr[1];
        end
    endgenerate
    assign link_misaligned_o =
        req_bjp_i &&
        ((bjp_op_jal_i && jal_target_misaligned) ||
         (bjp_op_jalr_i && jalr_target_misaligned));
    assign misaligned_fetch_o =
        link_misaligned_o ||
        (req_bjp_i && branch_target_active && jal_target_misaligned);

    // Fixed-width enhanced recovery follows the actual saved prediction
    // direction.  The class bits identify the BTB entry kind, so they must
    // not decide a conditional direction recovery when a BTB alias reports a
    // JAL/JALR class.  The matching dispatch payload already contains the
    // opposite successor selected by pred_taken_i.
    wire direct_cond_taken_miss =
        cond_branch_req && cond_branch_taken && !pred_taken_i;
    wire direct_cond_rollback_miss =
        cond_branch_req && !cond_branch_taken && pred_taken_i;

    // 条件分支预测为不跳转而实际跳转时，IFU 采用分支目标地址。
    // 条件分支预测为跳转而实际不跳转时，IFU 采用该分支的顺序地址。
    // JAL、JALR 与预测目标地址错误仍通过通用跳转地址处理。
    assign cond_taken_redirect_o =
        ENABLE_BPU_ENHANCED && !ENABLE_C &&
        direct_cond_taken_miss &&
        !jal_target_misaligned && !int_assert_i;
    assign cond_rollback_redirect_o =
        ENABLE_BPU_ENHANCED && !ENABLE_C &&
        direct_cond_rollback_miss &&
        !int_assert_i;
    // `jump_flag_o` 保持原有含义：控制单元仍用它清除错误路径上的指令和总线请求
    // 本模块额外输出的两项条件分支请求只决定 IFU 选取哪一个下一地址，
    // 不会改变控制单元处理跳转、异常和刷新操作的规则
    // 两项专用请求只覆盖条件分支的方向预测错误将它们从通用请求中排除后，
    // IFU 在同一拍只会收到一种 PC 修正请求
    // “预测为跳转、实际也跳转但 BTB 目标地址错误”不属于方向预测错误，
    // 因此仍保留在通用请求中，以便采用执行单元计算出的实际目标地址
    // JAL、JALR、fence 以及未启用本功能的配置也保持通用请求的原有行为
    wire direct_cond_direction_miss =
        cond_taken_redirect_o || cond_rollback_redirect_o;
    assign ifu_generic_redirect_o =
        ifu_generic_redirect_raw &&
        !misaligned_fetch_o && !int_assert_i;

`ifndef SYNTHESIS
`ifndef DISABLE_SV_ASSERTION
`ifndef VERILATOR
    // 连续赋值在同一仿真时隙内传播，延后一个 delta 后再检查可避免中间值误报。
    always @(*) begin
        #0;
        if (rst_n === 1'b1) begin
            assert (!(cond_taken_redirect_o && cond_rollback_redirect_o))
                else $error("conditional redirects overlap");
            if (cond_taken_redirect_o) begin
                assert (!pred_taken_i)
                    else $error("conditional taken redirect without not-taken prediction");
            end
            if (cond_rollback_redirect_o) begin
                assert (cond_branch_req)
                    else $error("conditional rollback without branch request");
                assert (pred_taken_i)
                    else $error("conditional rollback without taken prediction");
            end
            if (direct_cond_direction_miss) begin
                assert (!ifu_generic_redirect_o)
                    else $error("conditional direction miss raised generic redirect");
            end
        end
    end
`endif
`endif
`endif

    // 未对齐目标时抑制处理器 PC 修正，CLINT 记录同步异常其发射刷新保持独立，
    // 使错误路径动作不能存活至该异常有效位下一拍可见
    assign flush_flag_o = jump_flag & ~int_assert_i;
    assign jump_flag_o = flush_flag_o & ~misaligned_fetch_o;

endmodule
