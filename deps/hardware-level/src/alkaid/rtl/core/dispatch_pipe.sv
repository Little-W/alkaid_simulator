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

// ============================================================================
// 模块名称：dispatch_pipe
// 功能说明：Dispatch-to-EX 流水线寄存器级
//   1. PIPELINE_STAGES == 3 时采用组合直通模式以缩短一级延迟；
//   2. PIPELINE_STAGES == 4/5 时寄存译码控制字、操作数与旁路控制信息，
//      并在 stall 期间冻结载荷寄存器以减少无效翻转；
//   3. 按参数隔离 ENABLE_C / ENABLE_A / ENABLE_RV64 / ENABLE_BPU_ENHANCED /
//      ENABLE_LSU_HOT_CACHE 相关寄存器与加法器，去除冗余数据通路零门控。
// ============================================================================
module dispatch_pipe #(
    parameter int PIPELINE_STAGES           = 5,     // 流水线级数（3/4/5）
    parameter bit ENABLE_RV64               = 1'b0,  // RV64 扩展使能
    parameter bit ENABLE_C                  = 1'b0,  // C 压缩指令扩展使能
    parameter bit ENABLE_A                  = 1'b0,  // A 原子扩展使能
    parameter bit ENABLE_BPU_ENHANCED       = 1'b0,  // 增强分支预测使能
    parameter bit ENABLE_LSU_HOT_CACHE      = 1'b0,  // LSU 热缓存使能
    parameter int BPU_GHR_BITS              = 2,     // 全局分支历史位宽
    parameter int LSU_HOT_CACHE_EPOCH_WIDTH = 1      // 热缓存纪元位宽
) (
    input  logic                                   clk,
    input  logic                                   rst_n,
    input  logic [`CU_BUS_WIDTH-1:0]               stall_flag_i,

    // 指令有效与基本信息输入
    input  logic                                   inst_valid_i,
    input  logic [`INST_DATA_WIDTH-1:0]            inst_i,
    input  logic                                   inst_len_2_i,
    input  logic [`INST_ADDR_WIDTH-1:0]            inst_addr_i,
    input  logic [`COMMIT_ID_WIDTH-1:0]            commit_id_i,
    input  logic                                   stage3_issue_ticket_valid_i,

    // 寄存器堆、CSR 与预测元数据输入
    input  logic                                   reg_we_i,
    input  logic [`REG_ADDR_WIDTH-1:0]             reg_waddr_i,
    input  logic                                   csr_we_i,
    input  logic [`REG_DATA_WIDTH-1:0]             rs1_rdata_i,
    input  logic [`REG_DATA_WIDTH-1:0]             rs2_rdata_i,
    input  logic                                   pred_taken_i,
    input  logic                                   is_pred_branch_i,
    input  logic                                   is_pred_jalr_i,
    input  logic [`INST_ADDR_WIDTH-1:0]            pred_target_i,
    input  logic [BPU_GHR_BITS-1:0]                pred_ghr_i,
    input  logic                                   illegal_inst_i,

    // ALU 输入端口
    input  logic                                   req_alu_i,
    input  logic [`REG_DATA_WIDTH-1:0]             alu_op1_i,
    input  logic [`REG_DATA_WIDTH-1:0]             alu_op2_i,
    input  logic [`ALU_OP_WIDTH-1:0]               alu_op_info_i,
    input  logic                                   alu_result_sel_lsb_i,
    input  logic [`BYPASS_SRC_WIDTH-1:0]           bypass_src_op1_i,
    input  logic [`BYPASS_SRC_WIDTH-1:0]           bypass_src_op2_i,
    input  logic                                   bypass_bank_op1_i,
    input  logic                                   bypass_bank_op2_i,
    input  logic                                   alu_result_bank_i,

    // BJP 输入端口
    input  logic                                   req_bjp_i,
    input  logic                                   bjp_op_jal_i,
    input  logic                                   bjp_op_beq_i,
    input  logic                                   bjp_op_bne_i,
    input  logic                                   bjp_op_blt_i,
    input  logic                                   bjp_op_bltu_i,
    input  logic                                   bjp_op_bge_i,
    input  logic                                   bjp_op_bgeu_i,
    input  logic                                   bjp_op_jalr_i,
    input  logic [`INST_ADDR_WIDTH-1:0]            bjp_adder_result_i,

    // MUL 输入端口
    input  logic                                   req_mul_i,
    input  logic                                   mul_op_mul_i,
    input  logic                                   mul_op_mulh_i,
    input  logic                                   mul_op_mulhsu_i,
    input  logic                                   mul_op_mulhu_i,
    input  logic                                   mul_op_clmul_i,
    input  logic                                   mul_op_clmulh_i,
    input  logic                                   mul_op_clmulr_i,

    // DIV 输入端口
    input  logic                                   req_div_i,
    input  logic                                   div_op_div_i,
    input  logic                                   div_op_divu_i,
    input  logic                                   div_op_rem_i,
    input  logic                                   div_op_remu_i,
    input  logic                                   div_op_word_i,

    // CSR 输入端口
    input  logic                                   req_csr_i,
    input  logic                                   csr_csrrw_i,
    input  logic                                   csr_csrrs_i,
    input  logic                                   csr_csrrc_i,

    // MEM 输入端口
    input  logic                                   req_mem_i,
    input  logic                                   mem_op_lb_i,
    input  logic                                   mem_op_lh_i,
    input  logic                                   mem_op_lw_i,
    input  logic                                   mem_op_lbu_i,
    input  logic                                   mem_op_lhu_i,
    input  logic                                   mem_op_lwu_i,
    input  logic                                   mem_op_ld_i,
    input  logic                                   mem_op_load_i,
    input  logic                                   mem_op_store_i,
    input  logic                                   mem_op_sb_i,
    input  logic                                   mem_op_sh_i,
    input  logic                                   mem_op_sw_i,
    input  logic                                   mem_op_sd_i,
    input  logic                                   mem_op_amo_i,
    input  logic [`AMO_OP_WIDTH-1:0]               mem_amo_op_i,
    input  logic                                   mem_op_amo_d_i,
    input  logic [`BUS_ADDR_WIDTH-1:0]             mem_addr_i,
    input  logic [(`BUS_DATA_WIDTH/8)-1:0]         mem_wmask_i,
    input  logic                                   mem_misaligned_load_i,
    input  logic                                   mem_misaligned_store_i,
    input  logic                                   lsu_hot_cache_hit_i,
    input  logic                                   lsu_hot_cache_way_i,
    input  logic                                   lsu_hot_cache_raw_hit_i,
    input  logic                                   lsu_hot_cache_raw_way_i,
    input  logic [LSU_HOT_CACHE_EPOCH_WIDTH-1:0]   lsu_hot_cache_epoch_i,
    input  logic                                   lsu_hot_cache_meta_update_i,

    // SYS 输入端口
    input  logic                                   sys_op_nop_i,
    input  logic                                   sys_op_mret_i,
    input  logic                                   sys_op_ecall_i,
    input  logic                                   sys_op_ebreak_i,
    input  logic                                   sys_op_fence_i,
    input  logic                                   sys_op_dret_i,

    // 指令信息输出端口
    output logic [`INST_ADDR_WIDTH-1:0]            inst_addr_o,
    output logic [`COMMIT_ID_WIDTH-1:0]            commit_id_o,
    output logic                                   stage3_issue_ticket_valid_o,
    output logic                                   inst_valid_o,
    output logic [`INST_DATA_WIDTH-1:0]            inst_o,
    output logic                                   inst_len_2_o,

    // 寄存器与预测输出端口
    output logic                                   reg_we_o,
    output logic [`REG_ADDR_WIDTH-1:0]             reg_waddr_o,
    output logic                                   csr_we_o,
    output logic [`REG_DATA_WIDTH-1:0]             rs1_rdata_o,
    output logic                                   pred_taken_o,
    output logic [BPU_GHR_BITS-1:0]                pred_ghr_o,

    // ALU 输出端口
    output logic                                   req_alu_o,
    output logic [`REG_DATA_WIDTH-1:0]             alu_op1_o,
    output logic [`REG_DATA_WIDTH-1:0]             alu_op2_o,
    output logic [`ALU_OP_WIDTH-1:0]               alu_op_info_o,
    output logic [`ALU_RESULT_SEL_WIDTH-1:0]       alu_result_sel_o,
    output logic [`BYPASS_SRC_WIDTH-1:0]           bypass_src_op1_o,
    output logic [`BYPASS_SRC_WIDTH-1:0]           bypass_src_op2_o,
    output logic                                   bypass_bank_op1_o,
    output logic                                   bypass_bank_op2_o,
    output logic                                   alu_result_bank_o,

    // BJP 输出端口
    output logic                                   req_bjp_o,
    output logic                                   bjp_op_jal_o,
    output logic                                   bjp_op_beq_o,
    output logic                                   bjp_op_bne_o,
    output logic                                   bjp_op_blt_o,
    output logic                                   bjp_op_bltu_o,
    output logic                                   bjp_op_bge_o,
    output logic                                   bjp_op_bgeu_o,
    output logic                                   bjp_op_jalr_o,
    output logic [`INST_ADDR_WIDTH-1:0]            bjp_adder_result_o,
    output logic [`INST_ADDR_WIDTH-1:0]            bpu_cond_recovery_pc_o,
    output logic [BPU_GHR_BITS-1:0]                bpu_cond_recovery_ghr_o,

    // MUL 输出端口
    output logic                                   req_mul_o,
    output logic [`REG_DATA_WIDTH-1:0]             mul_op1_o,
    output logic [`REG_DATA_WIDTH-1:0]             mul_op2_o,
    output logic                                   mul_op_mul_o,
    output logic                                   mul_op_mulh_o,
    output logic                                   mul_op_mulhsu_o,
    output logic                                   mul_op_mulhu_o,
    output logic                                   mul_op_clmul_o,
    output logic                                   mul_op_clmulh_o,
    output logic                                   mul_op_clmulr_o,

    // DIV 输出端口
    output logic                                   req_div_o,
    output logic [`REG_DATA_WIDTH-1:0]             div_op1_o,
    output logic [`REG_DATA_WIDTH-1:0]             div_op2_o,
    output logic                                   div_op_div_o,
    output logic                                   div_op_divu_o,
    output logic                                   div_op_rem_o,
    output logic                                   div_op_remu_o,
    output logic                                   div_op_word_o,

    // CSR 输出端口
    output logic                                   req_csr_o,
    output logic [`BUS_ADDR_WIDTH-1:0]             csr_addr_o,
    output logic [`CSR_READ_SEL_WIDTH-1:0]         csr_read_sel_o,
    output logic [`REG_DATA_WIDTH-1:0]             csr_op1_o,
    output logic                                   csr_csrrw_o,
    output logic                                   csr_csrrs_o,
    output logic                                   csr_csrrc_o,

    // MEM 输出端口
    output logic                                   req_mem_o,
    output logic                                   mem_op_lb_o,
    output logic                                   mem_op_lh_o,
    output logic                                   mem_op_lw_o,
    output logic                                   mem_op_lbu_o,
    output logic                                   mem_op_lhu_o,
    output logic                                   mem_op_lwu_o,
    output logic                                   mem_op_ld_o,
    output logic                                   mem_op_load_o,
    output logic                                   mem_op_store_o,
    output logic                                   mem_op_sb_o,
    output logic                                   mem_op_sh_o,
    output logic                                   mem_op_sw_o,
    output logic                                   mem_op_sd_o,
    output logic                                   mem_op_amo_o,
    output logic [`AMO_OP_WIDTH-1:0]               mem_amo_op_o,
    output logic                                   mem_op_amo_d_o,
    output logic [`BUS_ADDR_WIDTH-1:0]             mem_addr_o,
    output logic [`REG_DATA_WIDTH-1:0]             mem_wdata_o,
    output logic [(`BUS_DATA_WIDTH/8)-1:0]         mem_wmask_o,
    output logic                                   mem_misaligned_load_o,
    output logic                                   mem_misaligned_store_o,
    output logic                                   lsu_hot_cache_hit_o,
    output logic                                   lsu_hot_cache_way_o,
    output logic [LSU_HOT_CACHE_EPOCH_WIDTH-1:0]   lsu_hot_cache_epoch_o,

    // SYS 与预测输出端口
    output logic                                   sys_op_nop_o,
    output logic                                   sys_op_mret_o,
    output logic                                   sys_op_ecall_o,
    output logic                                   sys_op_ebreak_o,
    output logic                                   sys_op_fence_o,
    output logic                                   sys_op_dret_o,
    output logic                                   is_pred_branch_o,
    output logic                                   is_pred_jalr_o,
    output logic [`INST_ADDR_WIDTH-1:0]            pred_target_o,
    output logic                                   illegal_inst_o
);

    // ------------------------------------------------------------------------
    // 公共辅助函数：CSR 读预译码编码 & ALU 结果选择器编码
    // ------------------------------------------------------------------------
    function automatic logic [`CSR_READ_SEL_WIDTH-1:0] encode_csr_read_sel(
        input logic [`CSR_ADDR_WIDTH-1:0] csr_addr
    );
        begin
            case (csr_addr)
                `CSR_MCYCLE:        encode_csr_read_sel = `CSR_READ_MCYCLE;
                `CSR_MCYCLEH:       encode_csr_read_sel = `CSR_READ_MCYCLEH;
                `CSR_CYCLE:         encode_csr_read_sel = `CSR_READ_CYCLE;
                `CSR_CYCLEH:        encode_csr_read_sel = `CSR_READ_CYCLEH;
                `CSR_MINSTRET:      encode_csr_read_sel = `CSR_READ_MINSTRET;
                `CSR_MINSTRETH:     encode_csr_read_sel = `CSR_READ_MINSTRETH;
                `CSR_MTVEC:         encode_csr_read_sel = `CSR_READ_MTVEC;
                `CSR_MCAUSE:        encode_csr_read_sel = `CSR_READ_MCAUSE;
                `CSR_MEPC:          encode_csr_read_sel = `CSR_READ_MEPC;
                `CSR_MIE:           encode_csr_read_sel = `CSR_READ_MIE;
                `CSR_MSTATUS:       encode_csr_read_sel = `CSR_READ_MSTATUS;
                `CSR_MSCRATCH:      encode_csr_read_sel = `CSR_READ_MSCRATCH;
                `CSR_MVENDORID:     encode_csr_read_sel = `CSR_READ_MVENDORID;
                `CSR_MARCHID:       encode_csr_read_sel = `CSR_READ_MARCHID;
                `CSR_MIMPID:        encode_csr_read_sel = `CSR_READ_MIMPID;
                `CSR_MHARTID:       encode_csr_read_sel = `CSR_READ_MHARTID;
                `CSR_MISA:          encode_csr_read_sel = `CSR_READ_MISA;
                `CSR_MEDELEG:       encode_csr_read_sel = `CSR_READ_MEDELEG;
                `CSR_MIDELEG:       encode_csr_read_sel = `CSR_READ_MIDELEG;
                `CSR_MIP:           encode_csr_read_sel = `CSR_READ_MIP;
                `CSR_MTVAL:         encode_csr_read_sel = `CSR_READ_MTVAL;
                `CSR_MCOUNTEREN:    encode_csr_read_sel = `CSR_READ_MCOUNTEREN;
                `CSR_MCOUNTINHIBIT: encode_csr_read_sel = `CSR_READ_MCOUNTINHIBIT;
                `CSR_TIME:          encode_csr_read_sel = `CSR_READ_TIME;
                `CSR_TIMEH:         encode_csr_read_sel = `CSR_READ_TIMEH;
                default:            encode_csr_read_sel = `CSR_READ_NONE;
            endcase
        end
    endfunction

    function automatic logic [`ALU_RESULT_SEL_WIDTH-1:0] encode_alu_result_sel(
        input logic [`ALU_OP_WIDTH-1:0] op_info
    );
        begin
            encode_alu_result_sel =
                ({`ALU_RESULT_SEL_WIDTH{
                    op_info[`ALU_OP_ADD]    |
                    op_info[`ALU_OP_SUB]    |
                    op_info[`ALU_OP_AUIPC]  |
                    op_info[`ALU_OP_JUMP]   |
                    op_info[`ALU_OP_SH1ADD] |
                    op_info[`ALU_OP_SH2ADD] |
                    op_info[`ALU_OP_SH3ADD]}} & `ALU_RESULT_ADDER) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLL]}}    & `ALU_RESULT_SLL)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLT]}}    & `ALU_RESULT_SLT)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SLTU]}}   & `ALU_RESULT_SLTU)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_XOR]}}    & `ALU_RESULT_XOR)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SRL]}}    & `ALU_RESULT_SRL)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SRA]}}    & `ALU_RESULT_SRA)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_OR]}}     & `ALU_RESULT_OR)     |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_AND]}}    & `ALU_RESULT_AND)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_LUI]}}    & `ALU_RESULT_LUI)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ANDN]}}   & `ALU_RESULT_ANDN)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MIN]}}    & `ALU_RESULT_MIN)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MAX]}}    & `ALU_RESULT_MAX)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MINU]}}   & `ALU_RESULT_MINU)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_MAXU]}}   & `ALU_RESULT_MAXU)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SEXT_H]}} & `ALU_RESULT_SEXT_H) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ZEXT_H]}} & `ALU_RESULT_ZEXT_H) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BSET]}}   & `ALU_RESULT_BSET)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BEXT]}}   & `ALU_RESULT_BEXT)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BCLR]}}   & `ALU_RESULT_BCLR)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_BINV]}}   & `ALU_RESULT_BINV)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ORN]}}    & `ALU_RESULT_ORN)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_XNOR]}}   & `ALU_RESULT_XNOR)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CLZ]}}    & `ALU_RESULT_CLZ)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CTZ]}}    & `ALU_RESULT_CTZ)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_CPOP]}}   & `ALU_RESULT_CPOP)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_SEXT_B]}} & `ALU_RESULT_SEXT_B) |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ORC_B]}}  & `ALU_RESULT_ORC_B)  |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_REV8]}}   & `ALU_RESULT_REV8)   |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ROL]}}    & `ALU_RESULT_ROL)    |
                ({`ALU_RESULT_SEL_WIDTH{op_info[`ALU_OP_ROR]}}    & `ALU_RESULT_ROR);
        end
    endfunction

    // ------------------------------------------------------------------------
    // 按流水线级数隔离：P3 组合直通 vs P4/P5 寄存打拍
    // ------------------------------------------------------------------------
    generate
        if (PIPELINE_STAGES == 3) begin : gen_three_stage_bypass
            logic action_valid;
            assign action_valid = inst_valid_i;

            // 吸收 P3 未使用的控制端口，避免 lint 警告
            logic unused_p3_inputs;
            assign unused_p3_inputs = clk ^ rst_n ^ (^stall_flag_i) ^ csr_we_i ^
                                      alu_result_sel_lsb_i;

            if (ENABLE_BPU_ENHANCED) begin : gen_direct_bpu_recovery
                logic [BPU_GHR_BITS-1:0] direct_bpu_cond_recovery_ghr;
                if (BPU_GHR_BITS == 1) begin : gen_direct_single_bit_ghr
                    assign direct_bpu_cond_recovery_ghr = !pred_taken_i;
                end else begin : gen_direct_multi_bit_ghr
                    assign direct_bpu_cond_recovery_ghr =
                        {pred_ghr_i[BPU_GHR_BITS-2:0], !pred_taken_i};
                end

                assign bpu_cond_recovery_pc_o = pred_taken_i ?
                    (inst_addr_i + (ENABLE_C && inst_len_2_i ?
                        `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4)) :
                    bjp_adder_result_i;
                assign bpu_cond_recovery_ghr_o = direct_bpu_cond_recovery_ghr;
            end else begin : gen_no_direct_bpu_recovery
                assign bpu_cond_recovery_pc_o  = {`INST_ADDR_WIDTH{1'b0}};
                assign bpu_cond_recovery_ghr_o = {BPU_GHR_BITS{1'b0}};
            end

            assign inst_addr_o                 = inst_addr_i;
            assign commit_id_o                 = commit_id_i;
            assign stage3_issue_ticket_valid_o = action_valid && stage3_issue_ticket_valid_i;
            assign inst_valid_o                = action_valid;
            assign inst_o                      = inst_i;
            assign inst_len_2_o                = ENABLE_C ? inst_len_2_i : 1'b0;
            assign reg_we_o                    = action_valid && reg_we_i;
            assign reg_waddr_o                 = reg_waddr_i;
            assign csr_we_o                    = action_valid && req_csr_i;
            assign rs1_rdata_o                 = rs1_rdata_i;
            assign pred_taken_o                = ENABLE_BPU_ENHANCED ? (action_valid && pred_taken_i) : 1'b0;
            assign pred_ghr_o                  = ENABLE_BPU_ENHANCED ? pred_ghr_i : {BPU_GHR_BITS{1'b0}};

            assign req_alu_o                   = action_valid && req_alu_i;
            assign alu_op1_o                   = alu_op1_i;
            assign alu_op2_o                   = alu_op2_i;
            assign alu_op_info_o               = alu_op_info_i;
            assign alu_result_sel_o            = encode_alu_result_sel(alu_op_info_i);
            assign bypass_src_op1_o            = bypass_src_op1_i;
            assign bypass_src_op2_o            = bypass_src_op2_i;
            assign bypass_bank_op1_o           = bypass_bank_op1_i;
            assign bypass_bank_op2_o           = bypass_bank_op2_i;
            assign alu_result_bank_o           = alu_result_bank_i;

            assign req_bjp_o                   = action_valid && req_bjp_i;
            assign bjp_op_jal_o                = bjp_op_jal_i;
            assign bjp_op_beq_o                = bjp_op_beq_i;
            assign bjp_op_bne_o                = bjp_op_bne_i;
            assign bjp_op_blt_o                = bjp_op_blt_i;
            assign bjp_op_bltu_o               = bjp_op_bltu_i;
            assign bjp_op_bge_o                = bjp_op_bge_i;
            assign bjp_op_bgeu_o               = bjp_op_bgeu_i;
            assign bjp_op_jalr_o               = bjp_op_jalr_i;
            assign bjp_adder_result_o          = bjp_adder_result_i;

            assign req_mul_o                   = action_valid && req_mul_i;
            assign mul_op1_o                   = rs1_rdata_i;
            assign mul_op2_o                   = rs2_rdata_i;
            assign mul_op_mul_o                = mul_op_mul_i;
            assign mul_op_mulh_o               = mul_op_mulh_i;
            assign mul_op_mulhsu_o             = mul_op_mulhsu_i;
            assign mul_op_mulhu_o              = mul_op_mulhu_i;
            assign mul_op_clmul_o              = mul_op_clmul_i;
            assign mul_op_clmulh_o             = mul_op_clmulh_i;
            assign mul_op_clmulr_o             = mul_op_clmulr_i;

            assign req_div_o                   = action_valid && req_div_i;
            assign div_op1_o                   = rs1_rdata_i;
            assign div_op2_o                   = rs2_rdata_i;
            assign div_op_div_o                = div_op_div_i;
            assign div_op_divu_o               = div_op_divu_i;
            assign div_op_rem_o                = div_op_rem_i;
            assign div_op_remu_o               = div_op_remu_i;
            assign div_op_word_o               = ENABLE_RV64 && div_op_word_i;

            assign req_csr_o                   = action_valid && req_csr_i;
            assign csr_addr_o                  = {{(`BUS_ADDR_WIDTH - `CSR_ADDR_WIDTH){1'b0}}, inst_i[31:20]};
            assign csr_read_sel_o              = encode_csr_read_sel(inst_i[31:20]);
            assign csr_op1_o                   = inst_i[14] ?
                                                 {{(`REG_DATA_WIDTH - 5){1'b0}}, inst_i[19:15]} :
                                                 rs1_rdata_i;
            assign csr_csrrw_o                 = csr_csrrw_i;
            assign csr_csrrs_o                 = csr_csrrs_i;
            assign csr_csrrc_o                 = csr_csrrc_i;

            assign req_mem_o                   = action_valid && req_mem_i;
            assign mem_op_lb_o                 = mem_op_lb_i;
            assign mem_op_lh_o                 = mem_op_lh_i;
            assign mem_op_lw_o                 = mem_op_lw_i;
            assign mem_op_lbu_o                = mem_op_lbu_i;
            assign mem_op_lhu_o                = mem_op_lhu_i;
            assign mem_op_lwu_o                = mem_op_lwu_i;
            assign mem_op_ld_o                 = mem_op_ld_i;
            assign mem_op_load_o               = mem_op_load_i;
            assign mem_op_store_o              = mem_op_store_i;
            assign mem_op_sb_o                 = mem_op_sb_i;
            assign mem_op_sh_o                 = mem_op_sh_i;
            assign mem_op_sw_o                 = mem_op_sw_i;
            assign mem_op_sd_o                 = ENABLE_RV64 && mem_op_sd_i;
            assign mem_op_amo_o                = ENABLE_A && mem_op_amo_i;
            assign mem_amo_op_o                = ENABLE_A ? mem_amo_op_i : `AMO_OP_NONE;
            assign mem_op_amo_d_o              = ENABLE_A && ENABLE_RV64 && mem_op_amo_d_i;
            assign mem_addr_o                  = mem_addr_i;
            assign mem_wdata_o                 = rs2_rdata_i;
            assign mem_wmask_o                 = mem_wmask_i;
            assign mem_misaligned_load_o       = action_valid && mem_misaligned_load_i;
            assign mem_misaligned_store_o      = action_valid && mem_misaligned_store_i;
            assign lsu_hot_cache_hit_o         = ENABLE_LSU_HOT_CACHE && action_valid && req_mem_i &&
                                                 !lsu_hot_cache_meta_update_i &&
                                                 (lsu_hot_cache_hit_i || lsu_hot_cache_raw_hit_i);
            assign lsu_hot_cache_way_o         = ENABLE_LSU_HOT_CACHE && action_valid && req_mem_i &&
                                                 !lsu_hot_cache_meta_update_i &&
                                                 (lsu_hot_cache_way_i || lsu_hot_cache_raw_way_i);
            assign lsu_hot_cache_epoch_o       = ENABLE_LSU_HOT_CACHE ?
                                                 lsu_hot_cache_epoch_i :
                                                 {LSU_HOT_CACHE_EPOCH_WIDTH{1'b0}};

            assign {sys_op_nop_o, sys_op_mret_o, sys_op_ecall_o,
                    sys_op_ebreak_o, sys_op_fence_o, sys_op_dret_o} =
                {sys_op_nop_i, sys_op_mret_i, sys_op_ecall_i,
                 sys_op_ebreak_i, sys_op_fence_i, sys_op_dret_i} & {6{action_valid}};
            assign is_pred_branch_o            = action_valid && is_pred_branch_i;
            assign is_pred_jalr_o              = action_valid && is_pred_jalr_i;
            assign pred_target_o               = pred_target_i;
            assign illegal_inst_o              = action_valid && illegal_inst_i;

        end else begin : gen_registered_profiles
            // P4/P5 寄存流水级控制：flush 清除有效位，stall 冻结载荷寄存器
            logic flush_en;
            logic stall_en;
            logic reg_update_en;
            assign flush_en      = stall_flag_i[`CU_STALL_ID] || stall_flag_i[`CU_FLUSH];
            assign stall_en      = stall_flag_i[`CU_STALL_DISPATCH];
            assign reg_update_en = !stall_en;

            logic unused_reg_pipe_inputs;
            assign unused_reg_pipe_inputs = csr_we_i ^ stall_flag_i[`CU_STALL_IF];

            // 主载荷结构体（仅保存基础字段；可选扩展与热缓存字段按 generate 隔离）
            localparam int BYPASS_CTRL_WIDTH = (`BYPASS_SRC_WIDTH * 2) + 3;
            typedef struct packed {
                logic [`INST_ADDR_WIDTH-1:0]      inst_addr;
                logic [`COMMIT_ID_WIDTH-1:0]      commit_id;
                logic                             arch_result_ticket_valid;
                logic                             reg_we;
                logic [`REG_ADDR_WIDTH-1:0]       reg_waddr;
                logic [`REG_DATA_WIDTH-1:0]       rs1_rdata;
                logic [`REG_DATA_WIDTH-1:0]       rs2_rdata;
                logic [`REG_DATA_WIDTH-1:0]       alu_op1;
                logic [`REG_DATA_WIDTH-1:0]       alu_op2;
                logic [`INST_ADDR_WIDTH-1:0]      bjp_adder_result;
                logic [`BUS_ADDR_WIDTH-1:0]       mem_addr;
                logic [(`BUS_DATA_WIDTH/8)-1:0]   mem_wmask;
                logic                             mem_misaligned_load;
                logic                             mem_misaligned_store;
                logic                             is_pred_branch;
                logic                             is_pred_jalr;
                logic [`INST_ADDR_WIDTH-1:0]      pred_target;
                logic [`INST_DATA_WIDTH-1:0]      inst;
                logic [`CSR_ADDR_WIDTH-1:0]       csr_addr;
                logic [`CSR_READ_SEL_WIDTH-1:0]   csr_read_sel;
                logic [`ALU_OP_WIDTH-1:0]         alu_op_info;
                logic [`ALU_RESULT_SEL_WIDTH-1:0] alu_result_sel;
                logic [7:0]                       bjp_ctrl;
                logic [6:0]                       mul_ctrl;
                logic [4:0]                       div_ctrl;
                logic [2:0]                       csr_ctrl;
                logic [12:0]                      mem_ctrl;
                logic [BYPASS_CTRL_WIDTH-1:0]     bypass_ctrl;
            } pipe_payload_t;

            pipe_payload_t payload_q;
            pipe_payload_t payload_d;

            // 独立复位的有效位与执行单元请求标志寄存器
            logic       inst_valid_q;
            logic       illegal_inst_q;
            logic       req_alu_q;
            logic       req_bjp_q;
            logic       req_mul_q;
            logic       req_div_q;
            logic       req_csr_q;
            logic       req_mem_q;
            logic [5:0] sys_ctrl_q;

            logic div_op_word_pipe_i;
            if (ENABLE_RV64) begin : gen_rv64_div_ctrl
                assign div_op_word_pipe_i = div_op_word_i;
            end else begin : gen_no_rv64_div_ctrl
                assign div_op_word_pipe_i = 1'b0;
            end

            // C 扩展压缩指令长度标志寄存器（仅 ENABLE_C=1 生成）
            if (ENABLE_C) begin : gen_c_inst_len
                logic inst_len_2_q;
                always_ff @(posedge clk) begin
                    if (reg_update_en) begin
                        inst_len_2_q <= inst_len_2_i;
                    end
                end
                assign inst_len_2_o = inst_len_2_q;
            end else begin : gen_no_c_inst_len
                assign inst_len_2_o = 1'b0;
            end

            // A 扩展原子控制寄存器（仅 ENABLE_A=1 生成）
            if (ENABLE_A) begin : gen_a_amo_ctrl
                logic [`AMO_OP_WIDTH+1:0] amo_ctrl_q;
                logic [`AMO_OP_WIDTH+1:0] amo_ctrl_d;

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

                assign mem_op_amo_o = amo_ctrl_q[`AMO_OP_WIDTH+1];
                assign mem_amo_op_o = amo_ctrl_q[`AMO_OP_WIDTH:1];
                if (ENABLE_RV64) begin : gen_rv64_amo_out
                    assign mem_op_amo_d_o = amo_ctrl_q[0];
                end else begin : gen_rv32_amo_out
                    assign mem_op_amo_d_o = 1'b0;
                end
            end else begin : gen_no_a_amo_ctrl
                assign mem_op_amo_o   = 1'b0;
                assign mem_amo_op_o   = `AMO_OP_NONE;
                assign mem_op_amo_d_o = 1'b0;
            end

            // 增强 BPU 条件分支恢复 PC/GHR 及预测方向寄存（仅 ENABLE_BPU_ENHANCED=1 生成）
            if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_meta_out
                logic                          pred_taken_q;
                logic [BPU_GHR_BITS-1:0]       pred_ghr_q;
                logic [`INST_ADDR_WIDTH-1:0]   bpu_cond_recovery_pc_q;
                logic [BPU_GHR_BITS-1:0]       bpu_cond_recovery_ghr_q;
                logic [BPU_GHR_BITS-1:0]       bpu_cond_recovery_ghr_d;
                logic [`INST_ADDR_WIDTH-1:0]   bpu_cond_recovery_pc_d;

                if (BPU_GHR_BITS == 1) begin : gen_single_bit_bpu_cond_recovery_ghr
                    assign bpu_cond_recovery_ghr_d = !pred_taken_i;
                end else begin : gen_multi_bit_bpu_cond_recovery_ghr
                    assign bpu_cond_recovery_ghr_d = {pred_ghr_i[BPU_GHR_BITS-2:0], !pred_taken_i};
                end

                assign bpu_cond_recovery_pc_d = pred_taken_i ?
                    (inst_addr_i + (ENABLE_C && inst_len_2_i ?
                        `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4)) :
                    bjp_adder_result_i;

                always_ff @(posedge clk) begin
                    if (reg_update_en) begin
                        pred_taken_q            <= pred_taken_i;
                        pred_ghr_q              <= pred_ghr_i;
                        bpu_cond_recovery_pc_q  <= bpu_cond_recovery_pc_d;
                        bpu_cond_recovery_ghr_q <= bpu_cond_recovery_ghr_d;
                    end
                end

                assign pred_taken_o            = inst_valid_q && pred_taken_q;
                assign pred_ghr_o              = pred_ghr_q;
                assign bpu_cond_recovery_pc_o  = bpu_cond_recovery_pc_q;
                assign bpu_cond_recovery_ghr_o = bpu_cond_recovery_ghr_q;
            end else begin : gen_no_enhanced_meta_out
                assign pred_taken_o            = 1'b0;
                assign pred_ghr_o              = {BPU_GHR_BITS{1'b0}};
                assign bpu_cond_recovery_pc_o  = {`INST_ADDR_WIDTH{1'b0}};
                assign bpu_cond_recovery_ghr_o = {BPU_GHR_BITS{1'b0}};
            end

            // LSU 热缓存命中寄存器（仅 ENABLE_LSU_HOT_CACHE=1 生成）
            if (ENABLE_LSU_HOT_CACHE) begin : gen_hot_cache_pipe
                logic                                 lsu_hot_cache_action_valid_q;
                logic                                 lsu_hot_cache_hit_q;
                logic                                 lsu_hot_cache_way_q;
                logic                                 lsu_hot_cache_raw_hit_q;
                logic                                 lsu_hot_cache_raw_way_q;
                logic [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] lsu_hot_cache_epoch_q;

                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        lsu_hot_cache_action_valid_q <= 1'b0;
                    end else if (reg_update_en) begin
                        lsu_hot_cache_action_valid_q <= flush_en ? 1'b0 : inst_valid_i;
                    end
                end

                always_ff @(posedge clk) begin
                    if (reg_update_en) begin
                        lsu_hot_cache_hit_q     <= lsu_hot_cache_hit_i;
                        lsu_hot_cache_way_q     <= lsu_hot_cache_way_i;
                        lsu_hot_cache_raw_hit_q <= lsu_hot_cache_raw_hit_i;
                        lsu_hot_cache_raw_way_q <= lsu_hot_cache_raw_way_i;
                        lsu_hot_cache_epoch_q   <= lsu_hot_cache_epoch_i;
                    end else if (lsu_hot_cache_meta_update_i) begin
                        lsu_hot_cache_hit_q     <= 1'b0;
                        lsu_hot_cache_way_q     <= 1'b0;
                        lsu_hot_cache_raw_hit_q <= 1'b0;
                        lsu_hot_cache_raw_way_q <= 1'b0;
                    end
                end

                assign lsu_hot_cache_hit_o =
                    lsu_hot_cache_action_valid_q &&
                    !lsu_hot_cache_meta_update_i &&
                    (lsu_hot_cache_hit_q || lsu_hot_cache_raw_hit_q);
                assign lsu_hot_cache_way_o =
                    lsu_hot_cache_action_valid_q &&
                    !lsu_hot_cache_meta_update_i &&
                    (lsu_hot_cache_way_q || lsu_hot_cache_raw_way_q);
                assign lsu_hot_cache_epoch_o = lsu_hot_cache_epoch_q;
            end else begin : gen_no_hot_cache_pipe
                assign lsu_hot_cache_hit_o   = 1'b0;
                assign lsu_hot_cache_way_o   = 1'b0;
                assign lsu_hot_cache_epoch_o = {LSU_HOT_CACHE_EPOCH_WIDTH{1'b0}};
            end

            // 组合组装下一拍主载荷（去除 bjp_adder_result / mem_addr / mem_wmask 冗余零门控）
            always_comb begin
                payload_d.inst_addr                = inst_addr_i;
                payload_d.commit_id                = commit_id_i;
                payload_d.arch_result_ticket_valid = stage3_issue_ticket_valid_i;
                payload_d.reg_we                   = reg_we_i;
                payload_d.reg_waddr                = reg_waddr_i;
                payload_d.rs1_rdata                = rs1_rdata_i;
                payload_d.rs2_rdata                = rs2_rdata_i;
                payload_d.alu_op1                  = alu_op1_i;
                payload_d.alu_op2                  = alu_op2_i;
                payload_d.bjp_adder_result         = bjp_adder_result_i;
                payload_d.mem_addr                 = mem_addr_i;
                payload_d.mem_wmask                = mem_wmask_i;
                payload_d.mem_misaligned_load      = req_mem_i && mem_misaligned_load_i;
                payload_d.mem_misaligned_store     = req_mem_i && mem_misaligned_store_i;
                payload_d.is_pred_branch           = is_pred_branch_i;
                payload_d.is_pred_jalr             = is_pred_jalr_i;
                payload_d.pred_target              = pred_target_i;
                payload_d.inst                     = inst_i;
                payload_d.csr_addr                 = inst_i[31:20];
                payload_d.csr_read_sel             = encode_csr_read_sel(inst_i[31:20]);
                payload_d.alu_op_info              = alu_op_info_i;
                payload_d.alu_result_sel           = encode_alu_result_sel(alu_op_info_i);
                if (PIPELINE_STAGES == 5) begin
                    payload_d.alu_result_sel[0]    = alu_result_sel_lsb_i;
                end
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

            // 主载荷寄存器打拍（无需复位，stall 时保持）
            always_ff @(posedge clk) begin
                if (reg_update_en) begin
                    payload_q <= payload_d;
                end
            end

            // 有效位与请求标志打拍（异步复位清零）
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    inst_valid_q   <= 1'b0;
                    illegal_inst_q <= 1'b0;
                    req_alu_q      <= 1'b0;
                    req_bjp_q      <= 1'b0;
                    req_mul_q      <= 1'b0;
                    req_div_q      <= 1'b0;
                    req_csr_q      <= 1'b0;
                    req_mem_q      <= 1'b0;
                    sys_ctrl_q     <= 6'b0;
                end else if (reg_update_en) begin
                    inst_valid_q   <= flush_en ? 1'b0 : inst_valid_i;
                    illegal_inst_q <= illegal_inst_i;
                    req_alu_q      <= req_alu_i;
                    req_bjp_q      <= req_bjp_i;
                    req_mul_q      <= req_mul_i;
                    req_div_q      <= req_div_i;
                    req_csr_q      <= req_csr_i;
                    req_mem_q      <= req_mem_i;
                    sys_ctrl_q     <= {sys_op_nop_i, sys_op_mret_i, sys_op_ecall_i,
                                       sys_op_ebreak_i, sys_op_fence_i, sys_op_dret_i};
                end
            end

            // 寄存输出映射（所有动作类信号统一由 inst_valid_q 门控）
            assign inst_addr_o                 = payload_q.inst_addr;
            assign commit_id_o                 = payload_q.commit_id;
            assign stage3_issue_ticket_valid_o = inst_valid_q && payload_q.arch_result_ticket_valid;
            assign inst_valid_o                = inst_valid_q;
            assign inst_o                      = payload_q.inst;
            assign reg_we_o                    = inst_valid_q && payload_q.reg_we;
            assign reg_waddr_o                 = payload_q.reg_waddr;
            assign csr_we_o                    = inst_valid_q && req_csr_q;
            assign rs1_rdata_o                 = payload_q.rs1_rdata;

            assign req_alu_o                   = inst_valid_q && req_alu_q;
            assign alu_op1_o                   = payload_q.alu_op1;
            assign alu_op2_o                   = payload_q.alu_op2;
            assign alu_op_info_o               = payload_q.alu_op_info;
            assign alu_result_sel_o            = payload_q.alu_result_sel;
            assign bypass_src_op1_o            = payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH-1:0];
            assign bypass_src_op2_o            = payload_q.bypass_ctrl[(`BYPASS_SRC_WIDTH*2)-1:`BYPASS_SRC_WIDTH];
            assign bypass_bank_op1_o           = payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH*2];
            assign bypass_bank_op2_o           = payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH*2+1];
            assign alu_result_bank_o           = payload_q.bypass_ctrl[BYPASS_CTRL_WIDTH-1];

            assign req_bjp_o                   = inst_valid_q && req_bjp_q;
            assign {bjp_op_jal_o, bjp_op_beq_o, bjp_op_bne_o,
                    bjp_op_blt_o, bjp_op_bltu_o, bjp_op_bge_o,
                    bjp_op_bgeu_o, bjp_op_jalr_o} = payload_q.bjp_ctrl;
            assign bjp_adder_result_o          = payload_q.bjp_adder_result;

            assign req_mul_o                   = inst_valid_q && req_mul_q;
            assign mul_op1_o                   = payload_q.rs1_rdata;
            assign mul_op2_o                   = payload_q.rs2_rdata;
            assign {mul_op_mul_o, mul_op_mulh_o, mul_op_mulhsu_o,
                    mul_op_mulhu_o, mul_op_clmul_o, mul_op_clmulh_o,
                    mul_op_clmulr_o}           = payload_q.mul_ctrl;

            assign req_div_o                   = inst_valid_q && req_div_q;
            assign div_op1_o                   = payload_q.rs1_rdata;
            assign div_op2_o                   = payload_q.rs2_rdata;
            assign {div_op_div_o, div_op_divu_o, div_op_rem_o,
                    div_op_remu_o, div_op_word_o} = payload_q.div_ctrl;

            assign req_csr_o                   = inst_valid_q && req_csr_q;
            assign csr_addr_o                  = {{(`BUS_ADDR_WIDTH - `CSR_ADDR_WIDTH){1'b0}}, payload_q.csr_addr};
            assign csr_read_sel_o              = payload_q.csr_read_sel;
            assign csr_op1_o                   = payload_q.inst[14] ?
                                                 {{(`REG_DATA_WIDTH - 5){1'b0}}, payload_q.inst[19:15]} :
                                                 payload_q.rs1_rdata;
            assign {csr_csrrw_o, csr_csrrs_o, csr_csrrc_o} = payload_q.csr_ctrl;

            assign req_mem_o                   = inst_valid_q && req_mem_q;
            assign {mem_op_lb_o, mem_op_lh_o, mem_op_lw_o, mem_op_lbu_o,
                    mem_op_lhu_o, mem_op_lwu_o, mem_op_ld_o, mem_op_load_o,
                    mem_op_store_o, mem_op_sb_o, mem_op_sh_o, mem_op_sw_o,
                    mem_op_sd_o}               = payload_q.mem_ctrl;
            assign mem_addr_o                  = payload_q.mem_addr;
            assign mem_wdata_o                 = payload_q.rs2_rdata;
            assign mem_wmask_o                 = payload_q.mem_wmask;
            assign mem_misaligned_load_o       = payload_q.mem_misaligned_load;
            assign mem_misaligned_store_o      = payload_q.mem_misaligned_store;

            assign {sys_op_nop_o, sys_op_mret_o, sys_op_ecall_o,
                    sys_op_ebreak_o, sys_op_fence_o, sys_op_dret_o} =
                sys_ctrl_q & {6{inst_valid_q}};
            assign is_pred_branch_o            = payload_q.is_pred_branch;
            assign is_pred_jalr_o              = payload_q.is_pred_jalr;
            assign pred_target_o               = payload_q.pred_target;
            assign illegal_inst_o              = inst_valid_q && illegal_inst_q;
        end
    endgenerate

endmodule
