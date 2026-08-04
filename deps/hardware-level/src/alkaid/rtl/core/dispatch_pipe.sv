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

// 将dispatch分发结果向执行模块传递的流水线寄存器
module dispatch_pipe #(
    parameter int PIPELINE_STAGES = 5,
    parameter bit ENABLE_RV64 = 1'b0,
    parameter bit ENABLE_C    = 1'b0,
    parameter bit ENABLE_A    = 1'b0,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2,
    parameter int LSU_HOT_CACHE_EPOCH_WIDTH = 1
) (
    input wire                     clk,
    input wire                     rst_n,
    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i, // 流水线暂停标志

    // 指令有效信号输入
    input wire                        inst_valid_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,        // 指令内容
    input wire                        inst_len_2_i,

    // 指令信息输入端口
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    // P3 owns a compact transport ticket separately from the free-running
    // commit-ID payload.  It is asserted only when HDU accepted the current
    // architectural destination, so a killed or x0 request cannot later
    // impersonate a recycled tag.
    input wire                        stage3_issue_ticket_valid_i,

    // 额外的信号直接从IDU传递
    input wire                       reg_we_i,
    input wire [`REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire                       csr_we_i,
    // 寄存rs1/rs2数据
    input wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input wire                       pred_taken_i,
    input wire                       is_pred_branch_i,  // 预测分支信号输入
    input wire                       is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0]    pred_ghr_i,
    // 非法指令信号输入
    input wire                       illegal_inst_i,

    // ALU输入端口
    input wire                     req_alu_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_op2_i,
    input wire [`ALU_OP_WIDTH-1:0] alu_op_info_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i,
    input wire                     bypass_bank_op1_i,
    input wire                     bypass_bank_op2_i,
    input wire                     alu_result_bank_i,

    // BJP输入端口
    input wire        req_bjp_i,
    input wire        bjp_op_jal_i,
    input wire        bjp_op_beq_i,
    input wire        bjp_op_bne_i,
    input wire        bjp_op_blt_i,
    input wire        bjp_op_bltu_i,
    input wire        bjp_op_bge_i,
    input wire        bjp_op_bgeu_i,
    input wire        bjp_op_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,

    // MUL输入端口
    input wire        req_mul_i,
    input wire        mul_op_mul_i,
    input wire        mul_op_mulh_i,
    input wire        mul_op_mulhsu_i,
    input wire        mul_op_mulhu_i,
    input wire        mul_op_clmul_i,
    input wire        mul_op_clmulh_i,
    input wire        mul_op_clmulr_i,

    // DIV输入端口
    input wire        req_div_i,
    input wire        div_op_div_i,
    input wire        div_op_divu_i,
    input wire        div_op_rem_i,
    input wire        div_op_remu_i,
    input wire        div_op_word_i,

    // CSR输入端口
    input wire        req_csr_i,
    input wire        csr_csrrw_i,
    input wire        csr_csrrs_i,
    input wire        csr_csrrc_i,

    // MEM输入端口
    input wire req_mem_i,
    input wire mem_op_lb_i,
    input wire mem_op_lh_i,
    input wire mem_op_lw_i,
    input wire mem_op_lbu_i,
    input wire mem_op_lhu_i,
    input wire mem_op_lwu_i,
    input wire mem_op_ld_i,
    input wire mem_op_load_i,
    input wire mem_op_store_i,
    input wire mem_op_sb_i,
    input wire mem_op_sh_i,
    input wire mem_op_sw_i,
    input wire mem_op_sd_i,
    input wire mem_op_amo_i,
    input wire [`AMO_OP_WIDTH-1:0] mem_amo_op_i,
    input wire mem_op_amo_d_i,
    input wire [`BUS_ADDR_WIDTH-1:0] mem_addr_i,
    input wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_i,
    input wire mem_misaligned_load_i,
    input wire mem_misaligned_store_i,
    input wire lsu_hot_cache_hit_i,
    input wire lsu_hot_cache_way_i,
    input wire lsu_hot_cache_raw_hit_i,
    input wire lsu_hot_cache_raw_way_i,
    input wire [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] lsu_hot_cache_epoch_i,
    input wire lsu_hot_cache_meta_update_i,

    // SYS输入端口
    input wire sys_op_nop_i,
    input wire sys_op_mret_i,
    input wire sys_op_ecall_i,
    input wire sys_op_ebreak_i,
    input wire sys_op_fence_i,
    input wire sys_op_dret_i,

    // 指令信息输出端口
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire                        stage3_issue_ticket_valid_o,
    // 指令有效信号输出
    output wire                        inst_valid_o,
    output wire [`INST_DATA_WIDTH-1:0] inst_o,        // 指令内容
    output wire                        inst_len_2_o,

    // 额外的信号输出到其他模块
    output wire                       reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire                       csr_we_o,
    // 寄存rs1/rs2数据
    output wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_o,
    output wire                       pred_taken_o,
    output wire [BPU_GHR_BITS-1:0]    pred_ghr_o,

    // ALU输出端口
    output wire                     req_alu_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op2_o,
    output wire [`ALU_OP_WIDTH-1:0] alu_op_info_o,
    output wire [`ALU_RESULT_SEL_WIDTH-1:0] alu_result_sel_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire                         bypass_bank_op1_o,
    output wire                         bypass_bank_op2_o,
    output wire                         alu_result_bank_o,

    // BJP输出端口
    output wire        req_bjp_o,
    output wire        bjp_op_jal_o,
    output wire        bjp_op_beq_o,
    output wire        bjp_op_bne_o,
    output wire        bjp_op_blt_o,
    output wire        bjp_op_bltu_o,
    output wire        bjp_op_bge_o,
    output wire        bjp_op_bgeu_o,
    output wire        bjp_op_jalr_o,
    // 端口
    output wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_o,
    // Opposite direct-branch successor, formed before this register boundary.
    // This keeps the PC+4/target select out of the BPU RAM read cycle.
    output wire [`INST_ADDR_WIDTH-1:0] bpu_lookahead_alt_pc_o,
    // Post-branch history for the opposite prediction.  This is recovery
    // metadata for the resolving branch, not the live global BPU history.
    output wire [BPU_GHR_BITS-1:0]     bpu_lookahead_alt_ghr_o,
    // MUL输出端口
    output wire        req_mul_o,
    output wire [`REG_DATA_WIDTH-1:0] mul_op1_o,
    output wire [`REG_DATA_WIDTH-1:0] mul_op2_o,
    output wire        mul_op_mul_o,
    output wire        mul_op_mulh_o,
    output wire        mul_op_mulhsu_o,
    output wire        mul_op_mulhu_o,
    output wire        mul_op_clmul_o,
    output wire        mul_op_clmulh_o,
    output wire        mul_op_clmulr_o,

    // DIV输出端口
    output wire        req_div_o,
    output wire [`REG_DATA_WIDTH-1:0] div_op1_o,
    output wire [`REG_DATA_WIDTH-1:0] div_op2_o,
    output wire        div_op_div_o,
    output wire        div_op_divu_o,
    output wire        div_op_rem_o,
    output wire        div_op_remu_o,
    output wire        div_op_word_o,

    // CSR输出端口
    output wire        req_csr_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_addr_o,
    output wire [`REG_DATA_WIDTH-1:0] csr_op1_o,
    output wire        csr_csrrw_o,
    output wire        csr_csrrs_o,
    output wire        csr_csrrc_o,

    // MEM输出端口
    output wire req_mem_o,
    output wire mem_op_lb_o,
    output wire mem_op_lh_o,
    output wire mem_op_lw_o,
    output wire mem_op_lbu_o,
    output wire mem_op_lhu_o,
    output wire mem_op_lwu_o,
    output wire mem_op_ld_o,
    output wire mem_op_load_o,
    output wire mem_op_store_o,
    output wire mem_op_sb_o,
    output wire mem_op_sh_o,
    output wire mem_op_sw_o,
    output wire mem_op_sd_o,
    output wire mem_op_amo_o,
    output wire [`AMO_OP_WIDTH-1:0] mem_amo_op_o,
    output wire mem_op_amo_d_o,
    output wire [`BUS_ADDR_WIDTH-1:0] mem_addr_o,
    output wire [`REG_DATA_WIDTH-1:0] mem_wdata_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire mem_misaligned_load_o,
    output wire mem_misaligned_store_o,
    output wire lsu_hot_cache_hit_o,
    output wire lsu_hot_cache_way_o,
    output wire [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] lsu_hot_cache_epoch_o,
    // SYS输出端口
    output wire sys_op_nop_o,
    output wire sys_op_mret_o,
    output wire sys_op_ecall_o,
    output wire sys_op_ebreak_o,
    output wire sys_op_fence_o,
    output wire sys_op_dret_o,
    output wire is_pred_branch_o,  // 预测分支信号输出
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    // 非法指令信号输出
    output wire illegal_inst_o
);

    generate
        if (PIPELINE_STAGES == 3) begin : gen_three_stage_bypass
            // A branch request creates CU_FLUSH combinationally in this
            // profile.  Masking the request with that same flush would form
            // request -> redirect -> !request feedback.  The registered IF
            // validity owns wrong-path killing on the following edge.
            wire action_valid = inst_valid_i;

            function automatic [`ALU_RESULT_SEL_WIDTH-1:0]
                encode_direct_alu_result_sel(
                    input [`ALU_OP_WIDTH-1:0] op_info);
                begin
                    encode_direct_alu_result_sel =
                        ({`ALU_RESULT_SEL_WIDTH{
                            op_info[`ALU_OP_ADD] |
                            op_info[`ALU_OP_SUB] |
                            op_info[`ALU_OP_AUIPC] |
                            op_info[`ALU_OP_JUMP] |
                            op_info[`ALU_OP_SH1ADD] |
                            op_info[`ALU_OP_SH2ADD] |
                            op_info[`ALU_OP_SH3ADD]}} & `ALU_RESULT_ADDER) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLL]}} & `ALU_RESULT_SLL) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLT]}} & `ALU_RESULT_SLT) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLTU]}} & `ALU_RESULT_SLTU) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_XOR]}} & `ALU_RESULT_XOR) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SRL]}} & `ALU_RESULT_SRL) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SRA]}} & `ALU_RESULT_SRA) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_OR]}} & `ALU_RESULT_OR) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_AND]}} & `ALU_RESULT_AND) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_LUI]}} & `ALU_RESULT_LUI) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ANDN]}} & `ALU_RESULT_ANDN) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MIN]}} & `ALU_RESULT_MIN) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MAX]}} & `ALU_RESULT_MAX) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MINU]}} & `ALU_RESULT_MINU) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MAXU]}} & `ALU_RESULT_MAXU) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SEXT_H]}} & `ALU_RESULT_SEXT_H) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ZEXT_H]}} & `ALU_RESULT_ZEXT_H) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BSET]}} & `ALU_RESULT_BSET) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BEXT]}} & `ALU_RESULT_BEXT) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BCLR]}} & `ALU_RESULT_BCLR) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BINV]}} & `ALU_RESULT_BINV) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ORN]}} & `ALU_RESULT_ORN) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_XNOR]}} & `ALU_RESULT_XNOR) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CLZ]}} & `ALU_RESULT_CLZ) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CTZ]}} & `ALU_RESULT_CTZ) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CPOP]}} & `ALU_RESULT_CPOP) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SEXT_B]}} & `ALU_RESULT_SEXT_B) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ORC_B]}} & `ALU_RESULT_ORC_B) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_REV8]}} & `ALU_RESULT_REV8) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ROL]}} & `ALU_RESULT_ROL) |
                        ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ROR]}} & `ALU_RESULT_ROR);
                end
            endfunction

            function automatic [BPU_GHR_BITS-1:0] advance_direct_bpu_ghr;
                input [BPU_GHR_BITS-1:0] hist;
                input taken;
                integer i;
                begin
                    advance_direct_bpu_ghr = {BPU_GHR_BITS{1'b0}};
                    advance_direct_bpu_ghr[0] = taken;
                    for (i = 1; i < BPU_GHR_BITS; i = i + 1) begin
                        advance_direct_bpu_ghr[i] = hist[i-1];
                    end
                end
            endfunction

            assign inst_addr_o = inst_addr_i;
            assign commit_id_o = commit_id_i;
            assign stage3_issue_ticket_valid_o =
                action_valid && stage3_issue_ticket_valid_i;
            assign inst_valid_o = action_valid;
            assign inst_o = inst_i;
            assign inst_len_2_o = ENABLE_C ? inst_len_2_i : 1'b0;
            assign reg_we_o = action_valid && reg_we_i;
            assign reg_waddr_o = reg_waddr_i;
            assign csr_we_o = action_valid && req_csr_i;
            assign rs1_rdata_o = rs1_rdata_i;
            assign pred_taken_o = ENABLE_BPU_ENHANCED ?
                (action_valid && pred_taken_i) : 1'b0;
            assign pred_ghr_o = ENABLE_BPU_ENHANCED ?
                pred_ghr_i : {BPU_GHR_BITS{1'b0}};

            assign req_alu_o = action_valid && req_alu_i;
            assign alu_op1_o = alu_op1_i;
            assign alu_op2_o = alu_op2_i;
            assign alu_op_info_o = alu_op_info_i;
            assign alu_result_sel_o =
                encode_direct_alu_result_sel(alu_op_info_i);
            assign bypass_src_op1_o = bypass_src_op1_i;
            assign bypass_src_op2_o = bypass_src_op2_i;
            assign bypass_bank_op1_o = bypass_bank_op1_i;
            assign bypass_bank_op2_o = bypass_bank_op2_i;
            assign alu_result_bank_o = alu_result_bank_i;

            assign req_bjp_o = action_valid && req_bjp_i;
            assign bjp_op_jal_o = bjp_op_jal_i;
            assign bjp_op_beq_o = bjp_op_beq_i;
            assign bjp_op_bne_o = bjp_op_bne_i;
            assign bjp_op_blt_o = bjp_op_blt_i;
            assign bjp_op_bltu_o = bjp_op_bltu_i;
            assign bjp_op_bge_o = bjp_op_bge_i;
            assign bjp_op_bgeu_o = bjp_op_bgeu_i;
            assign bjp_op_jalr_o = bjp_op_jalr_i;
            assign bjp_adder_result_o = bjp_adder_result_i;
            assign bpu_lookahead_alt_pc_o = pred_taken_i ?
                (inst_addr_i + (ENABLE_C && inst_len_2_i ?
                    `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4)) :
                bjp_adder_result_i;
            assign bpu_lookahead_alt_ghr_o =
                advance_direct_bpu_ghr(pred_ghr_i, !pred_taken_i);

            assign req_mul_o = action_valid && req_mul_i;
            assign mul_op1_o = rs1_rdata_i;
            assign mul_op2_o = rs2_rdata_i;
            assign mul_op_mul_o = mul_op_mul_i;
            assign mul_op_mulh_o = mul_op_mulh_i;
            assign mul_op_mulhsu_o = mul_op_mulhsu_i;
            assign mul_op_mulhu_o = mul_op_mulhu_i;
            assign mul_op_clmul_o = mul_op_clmul_i;
            assign mul_op_clmulh_o = mul_op_clmulh_i;
            assign mul_op_clmulr_o = mul_op_clmulr_i;

            assign req_div_o = action_valid && req_div_i;
            assign div_op1_o = rs1_rdata_i;
            assign div_op2_o = rs2_rdata_i;
            assign div_op_div_o = div_op_div_i;
            assign div_op_divu_o = div_op_divu_i;
            assign div_op_rem_o = div_op_rem_i;
            assign div_op_remu_o = div_op_remu_i;
            assign div_op_word_o = ENABLE_RV64 && div_op_word_i;

            assign req_csr_o = action_valid && req_csr_i;
            assign csr_addr_o =
                {{(`BUS_ADDR_WIDTH-`CSR_ADDR_WIDTH){1'b0}}, inst_i[31:20]};
            assign csr_op1_o = inst_i[14] ?
                {{(`REG_DATA_WIDTH-5){1'b0}}, inst_i[19:15]} :
                rs1_rdata_i;
            assign csr_csrrw_o = csr_csrrw_i;
            assign csr_csrrs_o = csr_csrrs_i;
            assign csr_csrrc_o = csr_csrrc_i;

            assign req_mem_o = action_valid && req_mem_i;
            assign mem_op_lb_o = mem_op_lb_i;
            assign mem_op_lh_o = mem_op_lh_i;
            assign mem_op_lw_o = mem_op_lw_i;
            assign mem_op_lbu_o = mem_op_lbu_i;
            assign mem_op_lhu_o = mem_op_lhu_i;
            assign mem_op_lwu_o = mem_op_lwu_i;
            assign mem_op_ld_o = mem_op_ld_i;
            assign mem_op_load_o = mem_op_load_i;
            assign mem_op_store_o = mem_op_store_i;
            assign mem_op_sb_o = mem_op_sb_i;
            assign mem_op_sh_o = mem_op_sh_i;
            assign mem_op_sw_o = mem_op_sw_i;
            assign mem_op_sd_o = ENABLE_RV64 && mem_op_sd_i;
            assign mem_op_amo_o = ENABLE_A && mem_op_amo_i;
            assign mem_amo_op_o = ENABLE_A ? mem_amo_op_i : `AMO_OP_NONE;
            assign mem_op_amo_d_o =
                ENABLE_A && ENABLE_RV64 && mem_op_amo_d_i;
            assign mem_addr_o = mem_addr_i;
            assign mem_wdata_o = rs2_rdata_i;
            assign mem_wmask_o = mem_wmask_i;
            assign mem_misaligned_load_o =
                action_valid && mem_misaligned_load_i;
            assign mem_misaligned_store_o =
                action_valid && mem_misaligned_store_i;
            assign lsu_hot_cache_hit_o =
                action_valid && req_mem_i &&
                !lsu_hot_cache_meta_update_i &&
                (lsu_hot_cache_hit_i || lsu_hot_cache_raw_hit_i);
            assign lsu_hot_cache_way_o =
                action_valid && req_mem_i &&
                !lsu_hot_cache_meta_update_i &&
                (lsu_hot_cache_way_i || lsu_hot_cache_raw_way_i);
            assign lsu_hot_cache_epoch_o = lsu_hot_cache_epoch_i;

            assign {sys_op_nop_o, sys_op_mret_o, sys_op_ecall_o,
                    sys_op_ebreak_o, sys_op_fence_o, sys_op_dret_o} =
                {sys_op_nop_i, sys_op_mret_i, sys_op_ecall_i,
                 sys_op_ebreak_i, sys_op_fence_i, sys_op_dret_i} &
                {6{action_valid}};
            assign is_pred_branch_o =
                action_valid && is_pred_branch_i;
            assign is_pred_jalr_o = action_valid && is_pred_jalr_i;
            assign pred_target_o = pred_target_i;
            assign illegal_inst_o = action_valid && illegal_inst_i;
        end else begin : gen_registered_profiles

    // Registered profiles retain their existing producer metadata paths.
    // Keep the new P3 ticket port statically inactive so it cannot alter
    // their functional protocol or retained payload.
    assign stage3_issue_ticket_valid_o = 1'b0;

    wire                        flush_en = stall_flag_i[`CU_STALL_ID] |
                                           stall_flag_i[`CU_FLUSH];
    wire stall_en = stall_flag_i[`CU_STALL_DISPATCH];
    wire reg_update_en = ~stall_en;
    // Four stages remove the decoded ID payload register and retain this
    // compact issue/EX boundary. A three-stage profile may deliberately
    // combine issue with EX.
    localparam bit BYPASS_DISPATCH_STAGE = (PIPELINE_STAGES == 3);

    localparam int BYPASS_CTRL_WIDTH = (`BYPASS_SRC_WIDTH * 2) + 3;
    typedef struct packed {
        logic [`INST_ADDR_WIDTH-1:0] inst_addr;
        logic [`COMMIT_ID_WIDTH-1:0] commit_id;
        logic                        reg_we;
        logic [`REG_ADDR_WIDTH-1:0]  reg_waddr;
        logic [`REG_DATA_WIDTH-1:0]  rs1_rdata;
        logic [`REG_DATA_WIDTH-1:0]  rs2_rdata;
        logic [`REG_DATA_WIDTH-1:0]  alu_op1;
        logic [`REG_DATA_WIDTH-1:0]  alu_op2;
        logic [`INST_ADDR_WIDTH-1:0] bjp_adder_result;
        logic [`INST_ADDR_WIDTH-1:0] bpu_lookahead_alt_pc;
        logic [BPU_GHR_BITS-1:0]     bpu_lookahead_alt_ghr;
        logic [`BUS_ADDR_WIDTH-1:0]  mem_addr;
        logic [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask;
        logic                        mem_misaligned_load;
        logic                        mem_misaligned_store;
        logic                        lsu_hot_cache_hit;
        logic                        lsu_hot_cache_way;
        logic                        lsu_hot_cache_raw_hit;
        logic                        lsu_hot_cache_raw_way;
        logic [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] lsu_hot_cache_epoch;
        logic                        is_pred_branch;
        logic                        is_pred_jalr;
        logic [`INST_ADDR_WIDTH-1:0] pred_target;
        logic [`INST_DATA_WIDTH-1:0] inst;
        logic [`BUS_ADDR_WIDTH-1:0]  csr_addr;
        logic [`ALU_OP_WIDTH-1:0]    alu_op_info;
        logic [`ALU_RESULT_SEL_WIDTH-1:0] alu_result_sel;
        logic [7:0]                  bjp_ctrl;
        logic [6:0]                  mul_ctrl;
        logic [4:0]                  div_ctrl;
        logic [2:0]                  csr_ctrl;
        logic [12:0]                 mem_ctrl;
        logic [BYPASS_CTRL_WIDTH-1:0] bypass_ctrl;
    } pipe_payload_t;

    pipe_payload_t payload_q;
    pipe_payload_t payload_d;

    function automatic [BPU_GHR_BITS-1:0] advance_bpu_ghr;
        input [BPU_GHR_BITS-1:0] hist;
        input taken;
        integer i;
        begin
            advance_bpu_ghr = {BPU_GHR_BITS{1'b0}};
            advance_bpu_ghr[0] = taken;
            for (i = 1; i < BPU_GHR_BITS; i = i + 1) begin
                advance_bpu_ghr[i] = hist[i-1];
            end
        end
    endfunction

    logic inst_valid_q;
    logic illegal_inst_q;
    logic req_alu_q;
    logic req_bjp_q;
    logic req_mul_q;
    logic req_div_q;
    logic req_csr_q;
    logic req_mem_q;
    logic [5:0] sys_ctrl_q;
    logic lsu_hot_cache_stale_q;

    // In a direct-dispatch profile ID/dispatch and EXU share one cycle. Keep the
    // combinational request independent of EXU backpressure: the request is
    // held by the upstream ID register until the functional unit accepts it.
    // A branch redirect is also produced by this same request, so using FLUSH
    // to mask the token would make the resolving instruction invalidate
    // itself and would create a combinational valid/redirect loop.
    wire direct_action_valid = inst_valid_i;
    wire pipe_action_valid =
        BYPASS_DISPATCH_STAGE ? direct_action_valid : inst_valid_q;
    wire div_op_word_pipe_i;

    function automatic [`ALU_RESULT_SEL_WIDTH-1:0]
        encode_alu_result_sel(input [`ALU_OP_WIDTH-1:0] op_info);
        begin
            // Legal ALU instructions have one base operation plus optional
            // WORD/ZEXT32 modifiers. ORing constant codes keeps this encoder
            // parallel; its result is registered before the ALU result mux.
            // No base operation maps to ZERO, matching the old unqualified
            // payload value for an invalid dispatch entry.
            encode_alu_result_sel =
                ({`ALU_RESULT_SEL_WIDTH{
                    op_info[`ALU_OP_ADD] |
                    op_info[`ALU_OP_SUB] |
                    op_info[`ALU_OP_AUIPC] |
                    op_info[`ALU_OP_JUMP] |
                    op_info[`ALU_OP_SH1ADD] |
                    op_info[`ALU_OP_SH2ADD] |
                    op_info[`ALU_OP_SH3ADD]}} & `ALU_RESULT_ADDER) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLL]}} & `ALU_RESULT_SLL) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLT]}} & `ALU_RESULT_SLT) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLTU]}} & `ALU_RESULT_SLTU) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_XOR]}} & `ALU_RESULT_XOR) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SRL]}} & `ALU_RESULT_SRL) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SRA]}} & `ALU_RESULT_SRA) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_OR]}} & `ALU_RESULT_OR) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_AND]}} & `ALU_RESULT_AND) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_LUI]}} & `ALU_RESULT_LUI) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ANDN]}} & `ALU_RESULT_ANDN) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MIN]}} & `ALU_RESULT_MIN) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MAX]}} & `ALU_RESULT_MAX) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MINU]}} & `ALU_RESULT_MINU) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MAXU]}} & `ALU_RESULT_MAXU) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SEXT_H]}} & `ALU_RESULT_SEXT_H) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ZEXT_H]}} & `ALU_RESULT_ZEXT_H) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BSET]}} & `ALU_RESULT_BSET) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BEXT]}} & `ALU_RESULT_BEXT) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BCLR]}} & `ALU_RESULT_BCLR) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BINV]}} & `ALU_RESULT_BINV) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ORN]}} & `ALU_RESULT_ORN) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_XNOR]}} & `ALU_RESULT_XNOR) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CLZ]}} & `ALU_RESULT_CLZ) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CTZ]}} & `ALU_RESULT_CTZ) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CPOP]}} & `ALU_RESULT_CPOP) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SEXT_B]}} & `ALU_RESULT_SEXT_B) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ORC_B]}} & `ALU_RESULT_ORC_B) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_REV8]}} & `ALU_RESULT_REV8) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ROL]}} & `ALU_RESULT_ROL) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ROR]}} & `ALU_RESULT_ROR);
        end
    endfunction

        if (ENABLE_RV64) begin : gen_rv64_div_ctrl
            assign div_op_word_pipe_i = div_op_word_i;
        end else begin : gen_no_rv64_div_ctrl
            assign div_op_word_pipe_i = 1'b0;
        end

        if (ENABLE_C) begin : gen_c_inst_len
            logic inst_len_2_q;

            always_ff @(posedge clk) begin
                if (reg_update_en) begin
                    inst_len_2_q <= inst_len_2_i;
                end
            end

            assign inst_len_2_o =
                BYPASS_DISPATCH_STAGE ? inst_len_2_i : inst_len_2_q;
        end else begin : gen_no_c_inst_len
            assign inst_len_2_o = 1'b0;
        end

        if (ENABLE_A) begin : gen_a_amo_ctrl
            logic [`AMO_OP_WIDTH+1:0] amo_ctrl_q;
            wire [`AMO_OP_WIDTH+1:0] amo_ctrl_d;

            if (ENABLE_RV64) begin : gen_rv64_amo_ctrl
                assign amo_ctrl_d = {mem_op_amo_i, mem_amo_op_i, mem_op_amo_d_i};
            end else begin : gen_rv32_amo_ctrl
                assign amo_ctrl_d = {mem_op_amo_i, mem_amo_op_i, 1'b0};
            end

            always_ff @(posedge clk) begin
                if (reg_update_en) begin
                    amo_ctrl_q <= amo_ctrl_d;
                end
            end

            assign mem_op_amo_o = BYPASS_DISPATCH_STAGE ?
                mem_op_amo_i : amo_ctrl_q[`AMO_OP_WIDTH+1];
            assign mem_amo_op_o = BYPASS_DISPATCH_STAGE ?
                mem_amo_op_i : amo_ctrl_q[`AMO_OP_WIDTH:1];
            if (ENABLE_RV64) begin : gen_rv64_amo_out
                assign mem_op_amo_d_o = BYPASS_DISPATCH_STAGE ?
                    mem_op_amo_d_i : amo_ctrl_q[0];
            end else begin : gen_rv32_amo_out
                assign mem_op_amo_d_o = 1'b0;
            end
        end else begin : gen_no_a_amo_ctrl
            assign mem_op_amo_o = 1'b0;
            assign mem_amo_op_o = `AMO_OP_NONE;
            assign mem_op_amo_d_o = 1'b0;
        end

    always_comb begin
        payload_d.inst_addr = inst_addr_i;
        payload_d.commit_id = commit_id_i;
        payload_d.reg_we = reg_we_i;
        payload_d.reg_waddr = reg_waddr_i;
        payload_d.rs1_rdata = rs1_rdata_i;
        payload_d.rs2_rdata = rs2_rdata_i;
        payload_d.alu_op1 = alu_op1_i;
        payload_d.alu_op2 = alu_op2_i;
        payload_d.bjp_adder_result =
            req_bjp_i ? bjp_adder_result_i : {`INST_ADDR_WIDTH{1'b0}};
        // bjp_adder_result_i is already the decoded PC-relative target.  Store
        // the opposite successor beside the dispatch payload so the late
        // dispatch cycle drives the predictor with a final registered PC,
        // rather than PC -> adder/mux -> predictor RAM -> result register.
        payload_d.bpu_lookahead_alt_pc = pred_taken_i ?
            (inst_addr_i + (ENABLE_C && inst_len_2_i ?
                `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4)) :
            bjp_adder_result_i;
        // A branch's alternate lane is consumed only when its prediction was
        // wrong, so its history is the branch-carried snapshot advanced with
        // the opposite outcome.  Form it before the dispatch register rather
        // than from the live update/ghr cone in the BPU read cycle.
        payload_d.bpu_lookahead_alt_ghr =
            advance_bpu_ghr(pred_ghr_i, !pred_taken_i);
        payload_d.mem_addr = req_mem_i ? mem_addr_i : {`BUS_ADDR_WIDTH{1'b0}};
        payload_d.mem_wmask =
            req_mem_i ? mem_wmask_i : {(`BUS_DATA_WIDTH/8){1'b0}};
        payload_d.mem_misaligned_load = req_mem_i && mem_misaligned_load_i;
        payload_d.mem_misaligned_store = req_mem_i && mem_misaligned_store_i;
        // The lookup inputs are already self-qualified, issue-source-selected
        // load-hit payload.  Capture that payload directly: issue acceptance,
        // flush and the preceding MEM token otherwise form a late feedback
        // cone into these D pins.  The local registered validity/MEM tokens
        // qualify the outputs below, at the point where the payload becomes
        // an action, so bubbles and redirects remain harmless without adding
        // a visible pipeline stage.
        payload_d.lsu_hot_cache_hit = lsu_hot_cache_hit_i;
        payload_d.lsu_hot_cache_way = lsu_hot_cache_way_i;
        payload_d.lsu_hot_cache_raw_hit = lsu_hot_cache_raw_hit_i;
        payload_d.lsu_hot_cache_raw_way = lsu_hot_cache_raw_way_i;
        payload_d.lsu_hot_cache_epoch = lsu_hot_cache_epoch_i;
        payload_d.is_pred_branch = is_pred_branch_i;
        payload_d.is_pred_jalr = is_pred_jalr_i;
        payload_d.pred_target = pred_target_i;
        payload_d.inst = inst_i;
        payload_d.csr_addr =
            {{(`BUS_ADDR_WIDTH-`CSR_ADDR_WIDTH){1'b0}}, inst_i[31:20]};
        payload_d.alu_op_info = alu_op_info_i;
        payload_d.alu_result_sel = encode_alu_result_sel(alu_op_info_i);
        payload_d.bjp_ctrl = {bjp_op_jal_i, bjp_op_beq_i, bjp_op_bne_i,
                              bjp_op_blt_i, bjp_op_bltu_i, bjp_op_bge_i,
                              bjp_op_bgeu_i, bjp_op_jalr_i};
        payload_d.mul_ctrl = {mul_op_mul_i, mul_op_mulh_i,
                              mul_op_mulhsu_i, mul_op_mulhu_i,
                              mul_op_clmul_i, mul_op_clmulh_i,
                              mul_op_clmulr_i};
        payload_d.div_ctrl = {div_op_div_i, div_op_divu_i,
                              div_op_rem_i, div_op_remu_i,
                              div_op_word_pipe_i};
        payload_d.csr_ctrl = {csr_csrrw_i, csr_csrrs_i, csr_csrrc_i};
        payload_d.mem_ctrl = {mem_op_lb_i, mem_op_lh_i, mem_op_lw_i,
                              mem_op_lbu_i, mem_op_lhu_i, mem_op_lwu_i,
                              mem_op_ld_i, mem_op_load_i, mem_op_store_i,
                              mem_op_sb_i, mem_op_sh_i, mem_op_sw_i,
                              mem_op_sd_i};
        payload_d.bypass_ctrl = {alu_result_bank_i, bypass_bank_op2_i,
                                 bypass_bank_op1_i, bypass_src_op2_i,
                                 bypass_src_op1_i};
    end

    always_ff @(posedge clk) begin
        if (reg_update_en) begin
            payload_q <= payload_d;
        end
    end

    // lsu_hot_cache_meta_update_i is a conflict formed from locally
    // registered metadata.  It masks the token in its first visible cycle;
    // remember it only when the payload is held so the raw hit cannot revive
    // after the one-cycle conflict indication drains.  A payload update owns
    // a newly looked-up token and clears the stale state.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lsu_hot_cache_stale_q <= 1'b0;
        end else if (reg_update_en) begin
            lsu_hot_cache_stale_q <= 1'b0;
        end else if (lsu_hot_cache_meta_update_i) begin
            lsu_hot_cache_stale_q <= 1'b1;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            inst_valid_q  <= 1'b0;
            illegal_inst_q <= 1'b0;
            req_alu_q     <= 1'b0;
            req_bjp_q     <= 1'b0;
            req_mul_q     <= 1'b0;
            req_div_q     <= 1'b0;
            req_csr_q     <= 1'b0;
            req_mem_q     <= 1'b0;
            sys_ctrl_q    <= 6'b0;
        end else if (reg_update_en) begin
            inst_valid_q  <= (flush_en ? 1'b0 : inst_valid_i);
            // Illegal is payload too.  The registered validity below masks it
            // at the CLINT boundary, so the late redirect need only clear the
            // single inst_valid_q token rather than both D inputs.
            illegal_inst_q <= illegal_inst_i;
            // These are payload bits.  Only inst_valid_q is killed by a
            // redirect; the local output masks below prevent a wrong-path
            // payload from starting any execution or SYS action.  Sampling
            // the inputs directly keeps the late flush cone off their D pins.
            req_alu_q     <= req_alu_i;
            req_bjp_q     <= req_bjp_i;
            req_mul_q     <= req_mul_i;
            req_div_q     <= req_div_i;
            req_csr_q     <= req_csr_i;
            req_mem_q     <= req_mem_i;
            sys_ctrl_q    <= {sys_op_nop_i, sys_op_mret_i, sys_op_ecall_i,
                              sys_op_ebreak_i, sys_op_fence_i, sys_op_dret_i};
        end
    end

    wire [`INST_ADDR_WIDTH-1:0] selected_inst_addr =
        BYPASS_DISPATCH_STAGE ? inst_addr_i : payload_q.inst_addr;
    wire [`COMMIT_ID_WIDTH-1:0] selected_commit_id =
        BYPASS_DISPATCH_STAGE ? commit_id_i : payload_q.commit_id;
    wire selected_reg_we =
        BYPASS_DISPATCH_STAGE ? reg_we_i : payload_q.reg_we;
    wire [`REG_ADDR_WIDTH-1:0] selected_reg_waddr =
        BYPASS_DISPATCH_STAGE ? reg_waddr_i : payload_q.reg_waddr;
    wire [`REG_DATA_WIDTH-1:0] selected_rs1_rdata =
        BYPASS_DISPATCH_STAGE ? rs1_rdata_i : payload_q.rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] selected_rs2_rdata =
        BYPASS_DISPATCH_STAGE ? rs2_rdata_i : payload_q.rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] selected_alu_op1 =
        BYPASS_DISPATCH_STAGE ? alu_op1_i : payload_q.alu_op1;
    wire [`REG_DATA_WIDTH-1:0] selected_alu_op2 =
        BYPASS_DISPATCH_STAGE ? alu_op2_i : payload_q.alu_op2;
    wire [`INST_ADDR_WIDTH-1:0] direct_bpu_lookahead_alt_pc =
        pred_taken_i ?
        (inst_addr_i + (ENABLE_C && inst_len_2_i ?
            `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4)) :
        bjp_adder_result_i;
    wire [`INST_ADDR_WIDTH-1:0] selected_bjp_adder_result =
        BYPASS_DISPATCH_STAGE ?
        (req_bjp_i ? bjp_adder_result_i : {`INST_ADDR_WIDTH{1'b0}}) :
        payload_q.bjp_adder_result;
    wire [`INST_ADDR_WIDTH-1:0] selected_bpu_lookahead_alt_pc =
        BYPASS_DISPATCH_STAGE ? direct_bpu_lookahead_alt_pc :
                                payload_q.bpu_lookahead_alt_pc;
    wire [BPU_GHR_BITS-1:0] selected_bpu_lookahead_alt_ghr =
        BYPASS_DISPATCH_STAGE ?
        advance_bpu_ghr(pred_ghr_i, !pred_taken_i) :
        payload_q.bpu_lookahead_alt_ghr;
    wire [`INST_DATA_WIDTH-1:0] selected_inst =
        BYPASS_DISPATCH_STAGE ? inst_i : payload_q.inst;
    wire [`BUS_ADDR_WIDTH-1:0] selected_csr_addr =
        BYPASS_DISPATCH_STAGE ?
        {{(`BUS_ADDR_WIDTH-`CSR_ADDR_WIDTH){1'b0}}, inst_i[31:20]} :
        payload_q.csr_addr;
    wire [`BUS_ADDR_WIDTH-1:0] selected_mem_addr =
        BYPASS_DISPATCH_STAGE ?
        (req_mem_i ? mem_addr_i : {`BUS_ADDR_WIDTH{1'b0}}) :
        payload_q.mem_addr;
    wire [(`BUS_DATA_WIDTH/8)-1:0] selected_mem_wmask =
        BYPASS_DISPATCH_STAGE ?
        (req_mem_i ? mem_wmask_i : {(`BUS_DATA_WIDTH/8){1'b0}}) :
        payload_q.mem_wmask;

    assign inst_addr_o = selected_inst_addr;
    assign commit_id_o = selected_commit_id;
    assign reg_we_o = pipe_action_valid && selected_reg_we;
    assign reg_waddr_o = selected_reg_waddr;
    assign csr_we_o = pipe_action_valid &&
                      (BYPASS_DISPATCH_STAGE ? req_csr_i : req_csr_q);
    assign rs1_rdata_o = selected_rs1_rdata;
    assign alu_op1_o = selected_alu_op1;
    assign alu_op2_o = selected_alu_op2;
    assign bjp_adder_result_o = selected_bjp_adder_result;
    assign bpu_lookahead_alt_pc_o = selected_bpu_lookahead_alt_pc;
    assign bpu_lookahead_alt_ghr_o = selected_bpu_lookahead_alt_ghr;
    assign mul_op1_o = selected_rs1_rdata;
    assign mul_op2_o = selected_rs2_rdata;
    assign div_op1_o = selected_rs1_rdata;
    assign div_op2_o = selected_rs2_rdata;
    assign csr_addr_o = selected_csr_addr;
    assign csr_op1_o = selected_inst[14] ?
                       {{(`REG_DATA_WIDTH-5){1'b0}}, selected_inst[19:15]} :
                       selected_rs1_rdata;
    assign mem_addr_o = selected_mem_addr;
    assign mem_wdata_o = selected_rs2_rdata;
    assign mem_wmask_o = selected_mem_wmask;
    assign mem_misaligned_load_o = BYPASS_DISPATCH_STAGE ?
        (req_mem_i && mem_misaligned_load_i) :
        payload_q.mem_misaligned_load;
    assign mem_misaligned_store_o = BYPASS_DISPATCH_STAGE ?
        (req_mem_i && mem_misaligned_store_i) :
        payload_q.mem_misaligned_store;
    // Hot hit/way are action tokens, unlike the raw registered lookup
    // payload.  Qualify them only with state captured at this same boundary.
    // Keeping this mask after the flops removes issue/flush feedback from the
    // lookup payload D pins while preserving the original cycle of service.
    wire lsu_hot_cache_payload_hit = BYPASS_DISPATCH_STAGE ?
        (lsu_hot_cache_hit_i || lsu_hot_cache_raw_hit_i) :
        (payload_q.lsu_hot_cache_hit || payload_q.lsu_hot_cache_raw_hit);
    wire lsu_hot_cache_payload_way = BYPASS_DISPATCH_STAGE ?
        (lsu_hot_cache_way_i || lsu_hot_cache_raw_way_i) :
        (payload_q.lsu_hot_cache_way || payload_q.lsu_hot_cache_raw_way);
    // Both way lanes are self-qualified by their corresponding hit before
    // this boundary.  Mask hit and way in parallel instead of feeding way
    // through the recombined hit, keeping each output a six-input function.
    assign lsu_hot_cache_hit_o =
        pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_mem_i : req_mem_q) &&
        !lsu_hot_cache_meta_update_i &&
        (BYPASS_DISPATCH_STAGE || !lsu_hot_cache_stale_q) &&
        lsu_hot_cache_payload_hit;
    assign lsu_hot_cache_way_o =
        pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_mem_i : req_mem_q) &&
        !lsu_hot_cache_meta_update_i &&
        (BYPASS_DISPATCH_STAGE || !lsu_hot_cache_stale_q) &&
        lsu_hot_cache_payload_way;
    assign lsu_hot_cache_epoch_o = BYPASS_DISPATCH_STAGE ?
        lsu_hot_cache_epoch_i : payload_q.lsu_hot_cache_epoch;
    assign is_pred_branch_o = BYPASS_DISPATCH_STAGE ?
        is_pred_branch_i : payload_q.is_pred_branch;
    assign is_pred_jalr_o = BYPASS_DISPATCH_STAGE ?
        is_pred_jalr_i : payload_q.is_pred_jalr;
    assign pred_target_o = BYPASS_DISPATCH_STAGE ?
        pred_target_i : payload_q.pred_target;
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_meta_out
            logic pred_taken_q;
            logic [BPU_GHR_BITS-1:0] pred_ghr_q;

            always_ff @(posedge clk) begin
                if (reg_update_en) begin
                    // Prediction metadata is payload, not a validity token.
                    // On a flush inst_valid_q/req_bjp_q are cleared, so forcing
                    // these payload flops to zero only broadcasts the late
                    // redirect cone onto their synchronous reset inputs.
                    pred_taken_q <= pred_taken_i;
                    pred_ghr_q <= pred_ghr_i;
                end
            end

            // exu_bru treats pred_taken_i as an update request even when
            // req_bjp_i is low.  Mask it with the local registered validity so
            // stale payload can never be observed after a flush.
            assign pred_taken_o = BYPASS_DISPATCH_STAGE ?
                (direct_action_valid && pred_taken_i) :
                (inst_valid_q && pred_taken_q);
            assign pred_ghr_o = BYPASS_DISPATCH_STAGE ?
                pred_ghr_i : pred_ghr_q;

        end else begin : gen_no_enhanced_meta_out
            assign pred_taken_o = 1'b0;
            assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    assign inst_o = selected_inst;
    assign alu_op_info_o = BYPASS_DISPATCH_STAGE ?
        alu_op_info_i : payload_q.alu_op_info;
    assign alu_result_sel_o = BYPASS_DISPATCH_STAGE ?
        encode_alu_result_sel(alu_op_info_i) : payload_q.alu_result_sel;

    assign inst_valid_o = pipe_action_valid;
    assign illegal_inst_o = pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? illegal_inst_i : illegal_inst_q);
    // Every FU request is an action token.  The register payload may be stale
    // after a flush, but a single local validity flop dominates all requests.
    assign req_alu_o = pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_alu_i : req_alu_q);
    assign req_bjp_o = pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_bjp_i : req_bjp_q);
    assign req_mul_o = pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_mul_i : req_mul_q);
    assign req_div_o = pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_div_i : req_div_q);
    assign req_csr_o = pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_csr_i : req_csr_q);
    assign req_mem_o = pipe_action_valid &&
        (BYPASS_DISPATCH_STAGE ? req_mem_i : req_mem_q);

    assign {bjp_op_jal_o, bjp_op_beq_o, bjp_op_bne_o,
            bjp_op_blt_o, bjp_op_bltu_o, bjp_op_bge_o, bjp_op_bgeu_o,
            bjp_op_jalr_o} = BYPASS_DISPATCH_STAGE ?
        {bjp_op_jal_i, bjp_op_beq_i, bjp_op_bne_i, bjp_op_blt_i,
         bjp_op_bltu_i, bjp_op_bge_i, bjp_op_bgeu_i, bjp_op_jalr_i} :
        payload_q.bjp_ctrl;
    assign {mul_op_mul_o, mul_op_mulh_o, mul_op_mulhsu_o,
            mul_op_mulhu_o, mul_op_clmul_o, mul_op_clmulh_o,
            mul_op_clmulr_o} = BYPASS_DISPATCH_STAGE ?
        {mul_op_mul_i, mul_op_mulh_i, mul_op_mulhsu_i, mul_op_mulhu_i,
         mul_op_clmul_i, mul_op_clmulh_i, mul_op_clmulr_i} :
        payload_q.mul_ctrl;
    assign {div_op_div_o, div_op_divu_o, div_op_rem_o,
            div_op_remu_o, div_op_word_o} = BYPASS_DISPATCH_STAGE ?
        {div_op_div_i, div_op_divu_i, div_op_rem_i, div_op_remu_i,
         div_op_word_pipe_i} : payload_q.div_ctrl;
    assign {csr_csrrw_o, csr_csrrs_o, csr_csrrc_o} =
        BYPASS_DISPATCH_STAGE ?
        {csr_csrrw_i, csr_csrrs_i, csr_csrrc_i} : payload_q.csr_ctrl;
    assign {mem_op_lb_o, mem_op_lh_o, mem_op_lw_o, mem_op_lbu_o,
            mem_op_lhu_o, mem_op_lwu_o, mem_op_ld_o, mem_op_load_o,
            mem_op_store_o, mem_op_sb_o, mem_op_sh_o, mem_op_sw_o,
            mem_op_sd_o} = BYPASS_DISPATCH_STAGE ?
        {mem_op_lb_i, mem_op_lh_i, mem_op_lw_i, mem_op_lbu_i,
         mem_op_lhu_i, mem_op_lwu_i, mem_op_ld_i, mem_op_load_i,
         mem_op_store_i, mem_op_sb_i, mem_op_sh_i, mem_op_sw_i,
         mem_op_sd_i} : payload_q.mem_ctrl;
    // SYS controls have consumers that are not protected by a FU request:
    // FENCE drives BRU redirect directly, and ECALL/EBREAK/MRET feed CLINT.
    // Therefore they need the same explicit local validity mask.
    assign {sys_op_nop_o, sys_op_mret_o, sys_op_ecall_o, sys_op_ebreak_o,
            sys_op_fence_o, sys_op_dret_o} =
        (BYPASS_DISPATCH_STAGE ?
            {sys_op_nop_i, sys_op_mret_i, sys_op_ecall_i, sys_op_ebreak_i,
             sys_op_fence_i, sys_op_dret_i} : sys_ctrl_q) &
        {6{pipe_action_valid}};


    assign bypass_src_op1_o = BYPASS_DISPATCH_STAGE ?
        bypass_src_op1_i :
        payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH-1:0];
    assign bypass_src_op2_o = BYPASS_DISPATCH_STAGE ?
        bypass_src_op2_i :
        payload_q.bypass_ctrl[(`BYPASS_SRC_WIDTH*2)-1:`BYPASS_SRC_WIDTH];
    assign bypass_bank_op1_o = BYPASS_DISPATCH_STAGE ?
        bypass_bank_op1_i : payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH*2];
    assign bypass_bank_op2_o = BYPASS_DISPATCH_STAGE ?
        bypass_bank_op2_i : payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH*2+1];
    assign alu_result_bank_o = BYPASS_DISPATCH_STAGE ?
        alu_result_bank_i : payload_q.bypass_ctrl[BYPASS_CTRL_WIDTH-1];

        end
    endgenerate

endmodule
