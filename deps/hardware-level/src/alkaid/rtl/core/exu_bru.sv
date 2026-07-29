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


module exu_bru #(
    parameter bit ENABLE_C = 1'b0,
    parameter bit ENABLE_BPU_LEGACY = 1'b1,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2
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
    input wire [`INST_ADDR_WIDTH-1:0] int_addr_i,

    // 跳转输出
    output wire                        jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_sequential_addr_o,
    output wire                        ifu_generic_redirect_o,
    output wire [`INST_ADDR_WIDTH-1:0] ifu_generic_addr_o,
    output wire                        cond_taken_redirect_o,
    output wire                        cond_rollback_redirect_o,
    output wire [`INST_ADDR_WIDTH-1:0] cond_taken_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] cond_rollback_addr_o,
    output wire                        fast_rollback_valid_o,
    output wire                        bpu_alt_recovery_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_next_addr_o,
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

    wire [ `REG_DATA_WIDTH-1:0] bru_op1 =
        bjp_pass_op1_i ? bjp_bypass_data_op1_i : reg1_rdata_i;

    // 预测回退条件：当预测分支但实际不需要跳转
    // The bypass bank resolves the request-qualified conditional branch next
    // to its local operand selectors and comparator.  Keep the operation bits
    // here for branch classification and static predictor policy only.
    wire cond_branch_taken = cond_branch_taken_i;
    assign branch_cond = cond_branch_taken | (req_bjp_i & bjp_op_jalr_i);
    wire pred_rollback = is_pred_branch_i & req_bjp_i & ~cond_branch_taken;
    wire pred_jalr_miss = is_pred_jalr_i & req_bjp_i & bjp_op_jalr_i &
                          (jalr_target_addr != pred_target_i);
    wire cond_branch_req = req_bjp_i & (
        bjp_op_beq_i | bjp_op_bne_i | bjp_op_blt_i |
        bjp_op_bltu_i | bjp_op_bge_i | bjp_op_bgeu_i
    );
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

    // Fixed-width legacy conditional recovery has two already-known data
    // lanes.  Export its one-hot direction-miss terms separately so the IFU
    // can select the target or fall-through beside the PC register instead
    // of sending the compare through the generic BRU flag/address network.
    assign cond_taken_redirect_o =
        ENABLE_BPU_LEGACY && !ENABLE_C &&
        cond_branch_taken && !is_pred_branch_i && !is_pred_jalr_i &&
        !misaligned_fetch_o && !int_assert_i;
    assign cond_rollback_redirect_o =
        ENABLE_BPU_LEGACY && !ENABLE_C &&
        is_pred_branch_i && req_bjp_i && !cond_branch_taken &&
        !misaligned_fetch_o && !int_assert_i;
    assign cond_taken_addr_o = bjp_adder_result_i;
    assign cond_rollback_addr_o = bjp_next_pc;

    // Form each possible recovery successor before the late direction
    // decision.  In particular, the conditional-branch compare is allowed to
    // select one of these buses, but it no longer sits in front of another
    // 32-bit +4 carry chain on the BPU recovery-register input.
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
            assign jump_addr_o =
                (redirect_not_taken || sys_op_fence_i) ? bjp_next_pc :
                redirect_target;
            assign jump_sequential_addr_o =
                (redirect_not_taken || sys_op_fence_i) ? bjp_next_next_pc :
                bjp_op_jalr_i ? jalr_target_next_pc :
                branch_target_next_pc;
            // Only a direction miss consumes the pre-read opposite successor.
            // A predicted-taken branch can still redirect because its BTB target
            // was stale; that recovery must use the normal lane instead.
            assign bpu_alt_recovery_valid_o = cond_branch_req &&
                (redirect_not_taken || redirect_new_taken) && ~int_assert_i;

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
                // Fixed-width prediction cannot have a conditional target
                // mismatch.  Express the redirect truth table directly from
                // the resolved compare so synthesis can absorb the final
                // decision into one LUT instead of putting the shared
                // branch_cond OR in series with it.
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

            assign bpu_alt_recovery_valid_o = 1'b0;

            assign bp_enh_update_valid_o = 1'b0;
            assign bp_enh_update_pc_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_next_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_kind_o = `BPKIND_INVALID;
            assign bp_enh_update_taken_o = 1'b0;
            assign bp_enh_update_ghr_o = {BPU_GHR_BITS{1'b0}};
        end else begin : gen_no_bpu_controls
            // With no predictor, every architecturally taken control transfer
            // redirects fetch here.  In particular JAL must be included: the
            // legacy mode normally consumes it speculatively in IFU.
            wire actual_taken =
                req_bjp_i &&
                (bjp_op_jal_i || bjp_op_jalr_i || cond_branch_taken);

            assign jump_flag = actual_taken || sys_op_fence_i;
            assign jump_addr_o =
                sys_op_fence_i ? bjp_next_pc :
                bjp_op_jalr_i ? jalr_target_addr : bjp_adder_result_i;
            assign jump_sequential_addr_o =
                jump_addr_o + `INST_ADDR_WIDTH'd4;

            assign bpu_alt_recovery_valid_o = 1'b0;
            assign bp_enh_update_valid_o = 1'b0;
            assign bp_enh_update_pc_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_next_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_kind_o = `BPKIND_INVALID;
            assign bp_enh_update_taken_o = 1'b0;
            assign bp_enh_update_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate
    assign fast_rollback_valid_o = pred_rollback & ~misaligned_fetch_o & ~int_assert_i;
    assign fast_rollback_addr_o = bjp_next_pc;
    assign fast_rollback_next_addr_o = bjp_next_next_pc;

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

    // 非对齐跳转是异常，预测分支实际跳转时也必须上报。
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

    // Conditional direction recovery uses its dedicated target/fall-through
    // lanes in the fixed-width legacy profile.  Keep the remaining IFU
    // redirect lane independent of the late branch comparator; the complete
    // architectural jump_flag_o below still drives flush bookkeeping.
    wire fixed_legacy_no_c =
        ENABLE_BPU_LEGACY && !ENABLE_BPU_ENHANCED && !ENABLE_C;
    wire legacy_noncond_redirect =
        pred_jalr_miss | sys_op_fence_i |
        (req_bjp_i && bjp_op_jalr_i &&
         !is_pred_branch_i && !is_pred_jalr_i);
    assign ifu_generic_redirect_o =
        (fixed_legacy_no_c ? legacy_noncond_redirect : jump_flag) &&
        !misaligned_fetch_o && !int_assert_i;
    assign ifu_generic_addr_o =
        fixed_legacy_no_c ?
            (pred_jalr_miss ? jalr_target_addr :
             sys_op_fence_i ? bjp_next_pc : jalr_target_addr) :
            jump_addr_o;

    assign jump_flag_o = jump_flag & ~misaligned_fetch_o & ~int_assert_i;  // 跳转标志输出，排除预测回退情况，并屏蔽中断

endmodule
