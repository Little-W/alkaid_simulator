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


module dispatch_logic #(
    parameter bit ENABLE_RV64            = 1'b0,
    parameter bit ENABLE_ZBA             = 1'b0,
    parameter bit ENABLE_ZBB             = 1'b0,
    parameter bit ENABLE_ZBS             = 1'b0,
    parameter bit ENABLE_A               = 1'b0,
    parameter bit ENABLE_MISALIGNED_DATA = 1'b0,
    parameter bit ENABLE_BPU_ENHANCED    = 1'b0,
    parameter bit USE_SPLIT_ADDR_ADDERS  = 1'b0
) (

    input wire [`DECINFO_WIDTH-1:0] dec_info_bus_i,
    input wire op_alu_i,
    input wire op_bjp_i,
    input wire op_muldiv_i,
    input wire op_csr_i,
    input wire op_mem_i,
    input wire op_sys_i,
    input wire [ `REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0] dec_pc_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_i,
    input wire [ `BUS_ADDR_WIDTH-1:0] mem_rs1_rdata_i,
    input wire [ `BUS_ADDR_WIDTH-1:0] mem_addr_precomputed_i,
    // dispatch to ALU
    output wire                     req_alu_o,
    output wire [`ALU_OP_WIDTH-1:0] alu_op_info_o,

    // dispatch to Bru
    output wire req_bjp_o,
    output wire bjp_op_jal_o,
    output wire bjp_op_beq_o,
    output wire bjp_op_bne_o,
    output wire bjp_op_blt_o,
    output wire bjp_op_bltu_o,
    output wire bjp_op_bge_o,
    output wire bjp_op_bgeu_o,
    output wire bjp_op_jalr_o,

    // 输出
    output wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_o,

    // dispatch to MUL
    output wire        mul_op_mul_o,
    output wire        mul_op_mulh_o,
    output wire        mul_op_mulhsu_o,
    output wire        mul_op_mulhu_o,
    output wire        mul_op_clmul_o,
    output wire        mul_op_clmulh_o,
    output wire        mul_op_clmulr_o,
    output wire        req_mul_o,

    // dispatch to DIV
    output wire        div_op_div_o,
    output wire        div_op_divu_o,
    output wire        div_op_rem_o,
    output wire        div_op_remu_o,
    output wire        div_op_word_o,
    output wire        req_div_o,

    // dispatch to CSR
    output wire        req_csr_o,
    output wire        csr_csrrw_o,
    output wire        csr_csrrs_o,
    output wire        csr_csrrc_o,

    // dispatch to MEM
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
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire misaligned_load_o,
    output wire misaligned_store_o,

    // dispatch to SYS
    output wire sys_op_nop_o,
    output wire sys_op_mret_o,
    output wire sys_op_ecall_o,
    output wire sys_op_ebreak_o,
    output wire sys_op_fence_o,
    output wire sys_op_dret_o
);

    wire op_bjp = op_bjp_i;
    wire op_mem = op_mem_i;
    wire [`DECINFO_WIDTH-1:0] bjp_info;
    wire [`REG_DATA_WIDTH-1:0] rs1_rdata = rs1_rdata_i;
    wire bjp_op1_rs1 = bjp_info[`DECINFO_BJP_OP1RS1];
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr_sum;
    wire [`INST_ADDR_WIDTH-1:0] bjp_addr_sum;

    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_precomputed_mem_addr
            assign mem_addr_sum = mem_addr_precomputed_i;
            assign bjp_addr_sum =
                dec_pc_i + dec_imm_i[`INST_ADDR_WIDTH-1:0];
        end else if (USE_SPLIT_ADDR_ADDERS) begin : gen_split_addr_adders
            assign mem_addr_sum =
                mem_rs1_rdata_i + dec_imm_i[`BUS_ADDR_WIDTH-1:0];
            assign bjp_addr_sum =
                dec_pc_i + dec_imm_i[`INST_ADDR_WIDTH-1:0];
        end else begin : gen_shared_addr_adder
            wire [`BUS_ADDR_WIDTH-1:0] shared_addr_op1 =
                op_mem ? mem_rs1_rdata_i :
                dec_pc_i[`BUS_ADDR_WIDTH-1:0];
            wire [`BUS_ADDR_WIDTH-1:0] shared_addr_sum =
                shared_addr_op1 +
                dec_imm_i[`BUS_ADDR_WIDTH-1:0];

            assign mem_addr_sum = shared_addr_sum;
            assign bjp_addr_sum = shared_addr_sum[`INST_ADDR_WIDTH-1:0];
        end
    endgenerate

    // ALU info
    wire bjp_wb_req = bjp_info[`DECINFO_BJP_JUMP];
    wire bjp_cond_req = op_bjp && !bjp_wb_req;
    wire bjp_eq_compare = bjp_cond_req &&
                          (bjp_info[`DECINFO_BJP_BEQ] |
                           bjp_info[`DECINFO_BJP_BNE]);
    wire bjp_signed_compare = bjp_cond_req &&
                              (bjp_info[`DECINFO_BJP_BLT] |
                               bjp_info[`DECINFO_BJP_BGE]);
    wire bjp_unsigned_compare = bjp_cond_req &&
                                (bjp_info[`DECINFO_BJP_BLTU] |
                                 bjp_info[`DECINFO_BJP_BGEU]);
    wire bjp_eq_compare_alu;
    wire bjp_signed_compare_alu;
    wire bjp_unsigned_compare_alu;
    generate
        if (ENABLE_RV64) begin : gen_rv64_bjp_compare
            assign bjp_eq_compare_alu = 1'b0;
            assign bjp_signed_compare_alu = 1'b0;
            assign bjp_unsigned_compare_alu = 1'b0;
        end else begin : gen_rv32_bjp_compare
            assign bjp_eq_compare_alu = bjp_eq_compare;
            assign bjp_signed_compare_alu = bjp_signed_compare;
            assign bjp_unsigned_compare_alu = bjp_unsigned_compare;
        end
    endgenerate
    wire op_alu = op_alu_i;
    wire [`DECINFO_WIDTH-1:0] alu_info = {`DECINFO_WIDTH{op_alu}} & dec_info_bus_i;

    generate
        if (ENABLE_ZBB) begin : gen_zbb_alu_op_info
            assign alu_op_info_o = {
                alu_info[`DECINFO_ALU_ROR],  // ALU_OP_ROR
                alu_info[`DECINFO_ALU_ROL],  // ALU_OP_ROL
                alu_info[`DECINFO_ALU_REV8],  // ALU_OP_REV8
                alu_info[`DECINFO_ALU_ORC_B],  // ALU_OP_ORC_B
                alu_info[`DECINFO_ALU_SEXT_B],  // ALU_OP_SEXT_B
                alu_info[`DECINFO_ALU_CPOP],  // ALU_OP_CPOP
                alu_info[`DECINFO_ALU_CTZ],  // ALU_OP_CTZ
                alu_info[`DECINFO_ALU_CLZ],  // ALU_OP_CLZ
                alu_info[`DECINFO_ALU_XNOR],  // ALU_OP_XNOR
                alu_info[`DECINFO_ALU_ORN],  // ALU_OP_ORN
                alu_info[`DECINFO_ALU_BINV],  // ALU_OP_BINV
                alu_info[`DECINFO_ALU_BCLR],  // ALU_OP_BCLR
                alu_info[`DECINFO_ALU_BEXT],  // ALU_OP_BEXT
                alu_info[`DECINFO_ALU_BSET],  // ALU_OP_BSET
                alu_info[`DECINFO_ALU_ZEXT_H],  // ALU_OP_ZEXT_H
                alu_info[`DECINFO_ALU_SEXT_H],  // ALU_OP_SEXT_H
                alu_info[`DECINFO_ALU_MAXU],  // ALU_OP_MAXU
                alu_info[`DECINFO_ALU_MINU],  // ALU_OP_MINU
                alu_info[`DECINFO_ALU_MAX],  // ALU_OP_MAX
                alu_info[`DECINFO_ALU_MIN],  // ALU_OP_MIN
                alu_info[`DECINFO_ALU_ANDN],  // ALU_OP_ANDN
                alu_info[`DECINFO_ALU_SH3ADD],  // ALU_OP_SH3ADD
                alu_info[`DECINFO_ALU_SH2ADD],  // ALU_OP_SH2ADD
                alu_info[`DECINFO_ALU_SH1ADD],  // ALU_OP_SH1ADD
                alu_info[`DECINFO_ALU_ZEXT32],  // ALU_OP_ZEXT32
                alu_info[`DECINFO_ALU_WORD],  // ALU_OP_WORD
                bjp_wb_req,  // ALU_OP_JUMP
                alu_info[`DECINFO_ALU_AUIPC],  // ALU_OP_AUIPC
                alu_info[`DECINFO_ALU_LUI],  // ALU_OP_LUI
                alu_info[`DECINFO_ALU_AND],  // ALU_OP_AND
                alu_info[`DECINFO_ALU_OR],  // ALU_OP_OR
                alu_info[`DECINFO_ALU_SRA],  // ALU_OP_SRA
                alu_info[`DECINFO_ALU_SRL],  // ALU_OP_SRL
                alu_info[`DECINFO_ALU_XOR],  // ALU_OP_XOR
                (alu_info[`DECINFO_ALU_SLTU] | bjp_unsigned_compare_alu),  // ALU_OP_SLTU
                (alu_info[`DECINFO_ALU_SLT] | bjp_signed_compare_alu),  // ALU_OP_SLT
                alu_info[`DECINFO_ALU_SLL],  // ALU_OP_SLL
                (alu_info[`DECINFO_ALU_SUB] | bjp_eq_compare_alu),  // ALU_OP_SUB
                alu_info[`DECINFO_ALU_ADD]  // ALU_OP_ADD
            };
        end else begin : gen_no_zbb_alu_op_info
            assign alu_op_info_o = {
                alu_info[`DECINFO_ALU_BINV],  // ALU_OP_BINV
                alu_info[`DECINFO_ALU_BCLR],  // ALU_OP_BCLR
                alu_info[`DECINFO_ALU_BEXT],  // ALU_OP_BEXT
                alu_info[`DECINFO_ALU_BSET],  // ALU_OP_BSET
                alu_info[`DECINFO_ALU_ZEXT_H],  // ALU_OP_ZEXT_H
                alu_info[`DECINFO_ALU_SEXT_H],  // ALU_OP_SEXT_H
                alu_info[`DECINFO_ALU_MAXU],  // ALU_OP_MAXU
                alu_info[`DECINFO_ALU_MINU],  // ALU_OP_MINU
                alu_info[`DECINFO_ALU_MAX],  // ALU_OP_MAX
                alu_info[`DECINFO_ALU_MIN],  // ALU_OP_MIN
                alu_info[`DECINFO_ALU_ANDN],  // ALU_OP_ANDN
                alu_info[`DECINFO_ALU_SH3ADD],  // ALU_OP_SH3ADD
                alu_info[`DECINFO_ALU_SH2ADD],  // ALU_OP_SH2ADD
                alu_info[`DECINFO_ALU_SH1ADD],  // ALU_OP_SH1ADD
                alu_info[`DECINFO_ALU_ZEXT32],  // ALU_OP_ZEXT32
                alu_info[`DECINFO_ALU_WORD],  // ALU_OP_WORD
                bjp_wb_req,  // ALU_OP_JUMP
                alu_info[`DECINFO_ALU_AUIPC],  // ALU_OP_AUIPC
                alu_info[`DECINFO_ALU_LUI],  // ALU_OP_LUI
                alu_info[`DECINFO_ALU_AND],  // ALU_OP_AND
                alu_info[`DECINFO_ALU_OR],  // ALU_OP_OR
                alu_info[`DECINFO_ALU_SRA],  // ALU_OP_SRA
                alu_info[`DECINFO_ALU_SRL],  // ALU_OP_SRL
                alu_info[`DECINFO_ALU_XOR],  // ALU_OP_XOR
                (alu_info[`DECINFO_ALU_SLTU] | bjp_unsigned_compare_alu),  // ALU_OP_SLTU
                (alu_info[`DECINFO_ALU_SLT] | bjp_signed_compare_alu),  // ALU_OP_SLT
                alu_info[`DECINFO_ALU_SLL],  // ALU_OP_SLL
                (alu_info[`DECINFO_ALU_SUB] | bjp_eq_compare_alu),  // ALU_OP_SUB
                alu_info[`DECINFO_ALU_ADD]  // ALU_OP_ADD
            };
        end
    endgenerate

    assign req_alu_o = op_alu | bjp_wb_req | bjp_cond_req;

    // MULDIV info
    wire                      op_muldiv = op_muldiv_i;
    wire [`DECINFO_WIDTH-1:0] muldiv_info = {`DECINFO_WIDTH{op_muldiv}} & dec_info_bus_i;
    // MUL signals
    assign req_mul_o       = muldiv_info[`DECINFO_MULDIV_OP_MUL];  // 所有乘法指令
    assign mul_op_mul_o    = muldiv_info[`DECINFO_MULDIV_MUL];  // MUL指令
    assign mul_op_mulh_o   = muldiv_info[`DECINFO_MULDIV_MULH];  // MULH指令
    assign mul_op_mulhu_o  = muldiv_info[`DECINFO_MULDIV_MULHU];  // MULHU指令
    assign mul_op_mulhsu_o = muldiv_info[`DECINFO_MULDIV_MULHSU];  // MULHSU指令
    assign mul_op_clmul_o  = muldiv_info[`DECINFO_MULDIV_CLMUL];
    assign mul_op_clmulh_o = muldiv_info[`DECINFO_MULDIV_CLMULH];
    assign mul_op_clmulr_o = muldiv_info[`DECINFO_MULDIV_CLMULR];

    // DIV signals
    assign req_div_o       = muldiv_info[`DECINFO_MULDIV_OP_DIV];  // 所有除法指令
    assign div_op_div_o    = muldiv_info[`DECINFO_MULDIV_DIV];  // DIV指令
    assign div_op_divu_o   = muldiv_info[`DECINFO_MULDIV_DIVU];  // DIVU指令
    assign div_op_rem_o    = muldiv_info[`DECINFO_MULDIV_REM];  // REM指令
    assign div_op_remu_o   = muldiv_info[`DECINFO_MULDIV_REMU];  // REMU指令
    generate
        if (ENABLE_RV64) begin : gen_rv64_div_word
            assign div_op_word_o = muldiv_info[`DECINFO_MULDIV_WORD];
        end else begin : gen_no_rv64_div_word
            assign div_op_word_o = 1'b0;
        end
    endgenerate

    // Bru info

    assign bjp_info = {`DECINFO_WIDTH{op_bjp}} & dec_info_bus_i;
    // BJP op1
    assign bjp_op_beq_o  = bjp_info[`DECINFO_BJP_BEQ];  // BEQ指令
    assign bjp_op_bne_o  = bjp_info[`DECINFO_BJP_BNE];  // BNE指令
    assign bjp_op_blt_o  = bjp_info[`DECINFO_BJP_BLT];  // BLT指令
    assign bjp_op_bltu_o = bjp_info[`DECINFO_BJP_BLTU];  // BLTU指令
    assign bjp_op_bge_o  = bjp_info[`DECINFO_BJP_BGE];  // BGE指令
    assign bjp_op_bgeu_o = bjp_info[`DECINFO_BJP_BGEU];  // BGEU指令
    assign req_bjp_o     = op_bjp;
    assign bjp_op_jal_o  = bjp_info[`DECINFO_BJP_JUMP] && !bjp_op1_rs1;  // JAL指令标志
    assign bjp_op_jalr_o = bjp_op1_rs1;  // JALR指令标志

    assign bjp_adder_result_o =
        op_bjp ? bjp_addr_sum :
                 {`INST_ADDR_WIDTH{1'b0}};  // JAL/branch目标

    // CSR info

    wire op_csr = op_csr_i;
    wire [`DECINFO_WIDTH-1:0] csr_info = {`DECINFO_WIDTH{op_csr}} & dec_info_bus_i;
    assign csr_csrrw_o = csr_info[`DECINFO_CSR_CSRRW];  // CSRRW/CSRRWI指令
    assign csr_csrrs_o = csr_info[`DECINFO_CSR_CSRRS];  // CSRRS/CSRRSI指令
    assign csr_csrrc_o = csr_info[`DECINFO_CSR_CSRRC];  // CSRRC/CSRRCI指令
    assign req_csr_o   = op_csr;

    // MEM info

    wire [`DECINFO_WIDTH-1:0] mem_info = {`DECINFO_WIDTH{op_mem}} & dec_info_bus_i;
    assign mem_op_sb_o = mem_info[`DECINFO_MEM_SB];
    assign mem_op_sh_o = mem_info[`DECINFO_MEM_SH];
    assign mem_op_sw_o = mem_info[`DECINFO_MEM_SW];
    generate
        if (ENABLE_RV64) begin : gen_rv64_mem_sd
            assign mem_op_sd_o = mem_info[`DECINFO_MEM_SD];
        end else begin : gen_no_rv64_mem_sd
            assign mem_op_sd_o = 1'b0;
        end
    endgenerate

    generate
        if (ENABLE_A) begin : gen_a_mem
            assign mem_op_amo_o = mem_info[`DECINFO_MEM_AMO];
            assign mem_amo_op_o = mem_info[`DECINFO_MEM_AMO_OP];
            if (ENABLE_RV64) begin : gen_rv64_amo_d
                assign mem_op_amo_d_o = mem_info[`DECINFO_MEM_AMO_D];
            end else begin : gen_no_rv64_amo_d
                assign mem_op_amo_d_o = 1'b0;
            end
        end else begin : gen_no_a_mem
            assign mem_op_amo_o = 1'b0;
            assign mem_amo_op_o = `AMO_OP_NONE;
            assign mem_op_amo_d_o = 1'b0;
        end
    endgenerate

    agu #(
        .ENABLE_RV64           (ENABLE_RV64),
        .ENABLE_MISALIGNED_DATA(ENABLE_MISALIGNED_DATA)
    ) u_dispatch_agu (
        .op_mem              (op_mem),
        .mem_info            (mem_info),
        .mem_addr_i          (mem_addr_sum),
        .mem_op_lb_o         (mem_op_lb_o),
        .mem_op_lh_o         (mem_op_lh_o),
        .mem_op_lw_o         (mem_op_lw_o),
        .mem_op_lbu_o        (mem_op_lbu_o),
        .mem_op_lhu_o        (mem_op_lhu_o),
        .mem_op_lwu_o        (mem_op_lwu_o),
        .mem_op_ld_o         (mem_op_ld_o),
        .mem_op_load_o       (mem_op_load_o),
        .mem_op_store_o      (mem_op_store_o),
        .mem_addr_o          (mem_addr_o),
        .mem_wmask_o         (mem_wmask_o),
        .misaligned_load_o   (misaligned_load_o),
        .misaligned_store_o  (misaligned_store_o)
    );

    assign req_mem_o = op_mem;

    // SYS info

    wire                      op_sys = op_sys_i;
    wire [`DECINFO_WIDTH-1:0] sys_info = {`DECINFO_WIDTH{op_sys}} & dec_info_bus_i;
    assign sys_op_nop_o    = sys_info[`DECINFO_SYS_NOP];  // NOP指令
    assign sys_op_mret_o   = sys_info[`DECINFO_SYS_MRET];  // MRET指令：从机器模式返回
    assign sys_op_ecall_o  = sys_info[`DECINFO_SYS_ECALL];  // ECALL指令：环境调用
    assign sys_op_ebreak_o = sys_info[`DECINFO_SYS_EBREAK];  // EBREAK指令：断点
    assign sys_op_fence_o  = sys_info[`DECINFO_SYS_FENCE];  // FENCE指令：内存屏障
    assign sys_op_dret_o   = sys_info[`DECINFO_SYS_DRET];  // DRET指令：从调试模式返回

endmodule
