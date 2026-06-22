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
module dispatch_pipe (
    input wire                     clk,
    input wire                     rst_n,
    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i, // 流水线暂停标志

    // 指令有效信号输入
    input wire                        inst_valid_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,        // 指令内容

    // 指令信息输入端口
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 额外的信号直接从IDU传递
    input wire                       reg_we_i,
    input wire [`REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire                       csr_we_i,
    input wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_i,
    input wire [`BUS_ADDR_WIDTH-1:0] csr_raddr_i,
    input wire [ `REG_DATA_WIDTH-1:0] dec_imm_i,
    // 寄存rs1/rs2数据
    input wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_i,
    input wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_i,
    input wire                       is_pred_branch_i,  // 预测分支信号输入
    input wire                       is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    // 非法指令信号输入
    input wire                       illegal_inst_i,

    // ALU输入端口
    input wire                     req_alu_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_op2_i,
    input wire [`ALU_OP_WIDTH-1:0] alu_op_info_i,
    input wire                     alu_pass_op1_i,
    input wire                     alu_pass_op2_i,
    input wire                     alu_bypass_bank_op1_i,
    input wire                     alu_bypass_bank_op2_i,
    input wire                     lsu_bypass_op1_i,
    input wire                     lsu_bypass_op2_i,
    input wire                     lsu_bypass_bank_op1_i,
    input wire                     lsu_bypass_bank_op2_i,
    input wire                     mul_bypass_op1_i,
    input wire                     mul_bypass_op2_i,
    input wire                     mul_bypass_bank_op1_i,
    input wire                     mul_bypass_bank_op2_i,
    input wire                     alu_result_bank_i,
    // 旁路信号输入
    input wire                     mul_pass_op1_i,
    input wire                     mul_pass_op2_i,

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
    input wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_i,
    input wire        bjp_pass_op1_i,
    input wire        bjp_pass_op2_i,

    // MUL输入端口
    input wire        req_mul_i,
    input wire [`REG_DATA_WIDTH-1:0] mul_op1_i,
    input wire [`REG_DATA_WIDTH-1:0] mul_op2_i,
    input wire        mul_op_mul_i,
    input wire        mul_op_mulh_i,
    input wire        mul_op_mulhsu_i,
    input wire        mul_op_mulhu_i,

    // DIV输入端口
    input wire        req_div_i,
    input wire [`REG_DATA_WIDTH-1:0] div_op1_i,
    input wire [`REG_DATA_WIDTH-1:0] div_op2_i,
    input wire        div_op_div_i,
    input wire        div_op_divu_i,
    input wire        div_op_rem_i,
    input wire        div_op_remu_i,

    // CSR输入端口
    input wire        req_csr_i,
    input wire [`REG_DATA_WIDTH-1:0] csr_op1_i,
    input wire [`BUS_ADDR_WIDTH-1:0] csr_addr_i,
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
    input wire [`BUS_ADDR_WIDTH-1:0] mem_addr_i,
    input wire [`REG_DATA_WIDTH-1:0] mem_wdata_i,
    input wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_i,
    input wire mem_misaligned_load_i,
    input wire mem_misaligned_store_i,
    input wire mem_pass_op2_i,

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
    // 指令有效信号输出
    output wire                        inst_valid_o,
    output wire [`INST_DATA_WIDTH-1:0] inst_o,        // 指令内容

    // 额外的信号输出到其他模块
    output wire                       reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire                       csr_we_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_raddr_o,
    output wire [ `REG_DATA_WIDTH-1:0] dec_imm_o,
    // 寄存rs1/rs2数据
    output wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_o,
    output wire [ `REG_DATA_WIDTH-1:0] rs2_rdata_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,

    // ALU输出端口
    output wire                     req_alu_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op2_o,
    output wire [`ALU_OP_WIDTH-1:0] alu_op_info_o,
    // 旁路信号输出
    output wire                     alu_pass_op1_o,
    output wire                     alu_pass_op2_o,
    output wire                     alu_bypass_bank_op1_o,
    output wire                     alu_bypass_bank_op2_o,
    output wire                     lsu_bypass_op1_o,
    output wire                     lsu_bypass_op2_o,
    output wire                     lsu_bypass_bank_op1_o,
    output wire                     lsu_bypass_bank_op2_o,
    output wire                     mul_bypass_op1_o,
    output wire                     mul_bypass_op2_o,
    output wire                     mul_bypass_bank_op1_o,
    output wire                     mul_bypass_bank_op2_o,
    output wire                     alu_result_bank_o,
    // MUL/DIV旁路信号输出
    output wire                     mul_pass_op1_o,
    output wire                     mul_pass_op2_o,
    output wire                     div_pass_op1_o,
    output wire                     div_pass_op2_o,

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
    output wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_o,
    output wire        bjp_pass_op1_o,
    output wire        bjp_pass_op2_o,

    // MUL输出端口
    output wire        req_mul_o,
    output wire [`REG_DATA_WIDTH-1:0] mul_op1_o,
    output wire [`REG_DATA_WIDTH-1:0] mul_op2_o,
    output wire        mul_op_mul_o,
    output wire        mul_op_mulh_o,
    output wire        mul_op_mulhsu_o,
    output wire        mul_op_mulhu_o,

    // DIV输出端口
    output wire        req_div_o,
    output wire [`REG_DATA_WIDTH-1:0] div_op1_o,
    output wire [`REG_DATA_WIDTH-1:0] div_op2_o,
    output wire        div_op_div_o,
    output wire        div_op_divu_o,
    output wire        div_op_rem_o,
    output wire        div_op_remu_o,

    // CSR输出端口
    output wire        req_csr_o,
    output wire [`REG_DATA_WIDTH-1:0] csr_op1_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_addr_o,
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
    output wire [`BUS_ADDR_WIDTH-1:0] mem_addr_o,
    output wire [`REG_DATA_WIDTH-1:0] mem_wdata_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire mem_misaligned_load_o,
    output wire mem_misaligned_store_o,
    output wire mem_pass_op2_o,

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

    wire                        flush_en = stall_flag_i[`CU_STALL_ID] |
                                           stall_flag_i[`CU_FLUSH];
    wire stall_en = stall_flag_i[`CU_STALL_DISPATCH];
    wire reg_update_en = ~stall_en;

    // 指令地址寄存器
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_dnxt = inst_addr_i;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr;
    gnrl_dffl #(`INST_ADDR_WIDTH) inst_addr_ff (
        clk,
        reg_update_en,
        inst_addr_dnxt,
        inst_addr
    );
    assign inst_addr_o = inst_addr;

    // 指令ID寄存器
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_dnxt = commit_id_i;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id;
    gnrl_dffl #(`COMMIT_ID_WIDTH) commit_id_ff (
        clk,
        reg_update_en,
        commit_id_dnxt,
        commit_id
    );
    assign commit_id_o = commit_id;

    // 寄存器写使能寄存器
    wire reg_we_dnxt = reg_we_i;
    wire reg_we;
    gnrl_dffl #(1) reg_we_ff (
        clk,
        reg_update_en,
        reg_we_dnxt,
        reg_we
    );
    assign reg_we_o = reg_we;

    // 寄存器写地址寄存器
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_dnxt = reg_waddr_i;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr;
    gnrl_dffl #(`REG_ADDR_WIDTH) reg_waddr_ff (
        clk,
        reg_update_en,
        reg_waddr_dnxt,
        reg_waddr
    );
    assign reg_waddr_o = reg_waddr;

    // CSR写使能寄存器
    wire csr_we_dnxt = csr_we_i;
    wire csr_we;
    gnrl_dffl #(1) csr_we_ff (
        clk,
        reg_update_en,
        csr_we_dnxt,
        csr_we
    );
    assign csr_we_o = csr_we;

    // CSR写地址寄存器
    wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_dnxt = csr_waddr_i;
    wire [`BUS_ADDR_WIDTH-1:0] csr_waddr;
    gnrl_dffl #(`BUS_ADDR_WIDTH) csr_waddr_ff (
        clk,
        reg_update_en,
        csr_waddr_dnxt,
        csr_waddr
    );
    assign csr_waddr_o = csr_waddr;

    // CSR读地址寄存器
    wire [`BUS_ADDR_WIDTH-1:0] csr_raddr_dnxt = csr_raddr_i;
    wire [`BUS_ADDR_WIDTH-1:0] csr_raddr;
    gnrl_dffl #(`BUS_ADDR_WIDTH) csr_raddr_ff (
        clk,
        reg_update_en,
        csr_raddr_dnxt,
        csr_raddr
    );
    assign csr_raddr_o = csr_raddr;

    // 立即数寄存器
    wire [`REG_DATA_WIDTH-1:0] dec_imm_dnxt = dec_imm_i;
    wire [`REG_DATA_WIDTH-1:0] dec_imm;
    gnrl_dffl #(`REG_DATA_WIDTH) dec_imm_ff (
        clk,
        reg_update_en,
        dec_imm_dnxt,
        dec_imm
    );
    assign dec_imm_o = dec_imm;

    // rs1_rdata寄存器
    wire [`REG_DATA_WIDTH-1:0] rs1_rdata_dnxt = rs1_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] rs1_rdata;
    gnrl_dffl #(`REG_DATA_WIDTH) rs1_rdata_ff (
        clk,
        reg_update_en,
        rs1_rdata_dnxt,
        rs1_rdata
    );
    assign rs1_rdata_o = rs1_rdata;

    // rs2_rdata寄存器
    wire [`REG_DATA_WIDTH-1:0] rs2_rdata_dnxt = rs2_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] rs2_rdata;
    gnrl_dffl #(`REG_DATA_WIDTH) rs2_rdata_ff (
        clk,
        reg_update_en,
        rs2_rdata_dnxt,
        rs2_rdata
    );
    assign rs2_rdata_o = rs2_rdata;

    wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_dnxt = rs1_dep_id_i;
    wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id;
    gnrl_dffl #(`COMMIT_ID_WIDTH) rs1_dep_id_ff (
        clk,
        reg_update_en,
        rs1_dep_id_dnxt,
        rs1_dep_id
    );
    assign rs1_dep_id_o = rs1_dep_id;

    wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_dnxt = rs2_dep_id_i;
    wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id;
    gnrl_dffl #(`COMMIT_ID_WIDTH) rs2_dep_id_ff (
        clk,
        reg_update_en,
        rs2_dep_id_dnxt,
        rs2_dep_id
    );
    assign rs2_dep_id_o = rs2_dep_id;

    // ALU操作数寄存
    wire [`REG_DATA_WIDTH-1:0] alu_op1_dnxt = alu_op1_i;
    wire [`REG_DATA_WIDTH-1:0] alu_op1;
    gnrl_dffl #(`REG_DATA_WIDTH) alu_op1_ff (
        clk,
        reg_update_en,
        alu_op1_dnxt,
        alu_op1
    );
    assign alu_op1_o = alu_op1;

    wire [`REG_DATA_WIDTH-1:0] alu_op2_dnxt = alu_op2_i;
    wire [`REG_DATA_WIDTH-1:0] alu_op2;
    gnrl_dffl #(`REG_DATA_WIDTH) alu_op2_ff (
        clk,
        reg_update_en,
        alu_op2_dnxt,
        alu_op2
    );
    assign alu_op2_o = alu_op2;

    // BJP数据寄存
    wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_dnxt = bjp_adder_result_i;
    wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result;
    gnrl_dffl #(`INST_ADDR_WIDTH) bjp_adder_result_ff (
        clk,
        reg_update_en,
        bjp_adder_result_dnxt,
        bjp_adder_result
    );
    assign bjp_adder_result_o = bjp_adder_result;

    wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_dnxt = bjp_next_pc_i;
    wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc;
    gnrl_dffl #(`INST_ADDR_WIDTH) bjp_next_pc_ff (
        clk,
        reg_update_en,
        bjp_next_pc_dnxt,
        bjp_next_pc
    );
    assign bjp_next_pc_o = bjp_next_pc;

    wire bjp_pass_op1_dnxt = bjp_pass_op1_i;
    wire bjp_pass_op1;
    gnrl_dffl #(1) bjp_pass_op1_ff (
        clk,
        reg_update_en,
        bjp_pass_op1_dnxt,
        bjp_pass_op1
    );
    assign bjp_pass_op1_o = bjp_pass_op1;

    wire bjp_pass_op2_dnxt = bjp_pass_op2_i;
    wire bjp_pass_op2;
    gnrl_dffl #(1) bjp_pass_op2_ff (
        clk,
        reg_update_en,
        bjp_pass_op2_dnxt,
        bjp_pass_op2
    );
    assign bjp_pass_op2_o = bjp_pass_op2;

    // MUL操作数寄存器
    wire [`REG_DATA_WIDTH-1:0] mul_op1_dnxt = mul_op1_i;
    wire [`REG_DATA_WIDTH-1:0] mul_op1;
    gnrl_dffl #(`REG_DATA_WIDTH) mul_op1_ff (
        clk,
        reg_update_en,
        mul_op1_dnxt,
        mul_op1
    );
    assign mul_op1_o = mul_op1;

    wire [`REG_DATA_WIDTH-1:0] mul_op2_dnxt = mul_op2_i;
    wire [`REG_DATA_WIDTH-1:0] mul_op2;
    gnrl_dffl #(`REG_DATA_WIDTH) mul_op2_ff (
        clk,
        reg_update_en,
        mul_op2_dnxt,
        mul_op2
    );
    assign mul_op2_o = mul_op2;

    // DIV操作数寄存器
    wire [`REG_DATA_WIDTH-1:0] div_op1_dnxt = div_op1_i;
    wire [`REG_DATA_WIDTH-1:0] div_op1;
    gnrl_dffl #(`REG_DATA_WIDTH) div_op1_ff (
        clk,
        reg_update_en,
        div_op1_dnxt,
        div_op1
    );
    assign div_op1_o = div_op1;

    wire [`REG_DATA_WIDTH-1:0] div_op2_dnxt = div_op2_i;
    wire [`REG_DATA_WIDTH-1:0] div_op2;
    gnrl_dffl #(`REG_DATA_WIDTH) div_op2_ff (
        clk,
        reg_update_en,
        div_op2_dnxt,
        div_op2
    );
    assign div_op2_o = div_op2;

    // CSR操作数寄存
    wire [`REG_DATA_WIDTH-1:0] csr_op1_dnxt = csr_op1_i;
    wire [`REG_DATA_WIDTH-1:0] csr_op1;
    gnrl_dffl #(`REG_DATA_WIDTH) csr_op1_ff (
        clk,
        reg_update_en,
        csr_op1_dnxt,
        csr_op1
    );
    assign csr_op1_o = csr_op1;

    // MEM地址寄存
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr_dnxt = mem_addr_i;
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr;
    gnrl_dffl #(`BUS_ADDR_WIDTH) mem_addr_ff (
        clk,
        reg_update_en,
        mem_addr_dnxt,
        mem_addr
    );
    assign mem_addr_o = mem_addr;

    wire [`REG_DATA_WIDTH-1:0] mem_wdata_dnxt = mem_wdata_i;
    wire [`REG_DATA_WIDTH-1:0] mem_wdata;
    gnrl_dffl #(`REG_DATA_WIDTH) mem_wdata_ff (
        clk,
        reg_update_en,
        mem_wdata_dnxt,
        mem_wdata
    );
    assign mem_wdata_o = mem_wdata;

    wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_dnxt = mem_wmask_i;
    wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask;
    gnrl_dffl #(`BUS_DATA_WIDTH/8) mem_wmask_ff (
        clk,
        reg_update_en,
        mem_wmask_dnxt,
        mem_wmask
    );
    assign mem_wmask_o = mem_wmask;

    wire mem_misaligned_load_dnxt = mem_misaligned_load_i;
    wire mem_misaligned_load;
    gnrl_dffl #(1) mem_misaligned_load_ff (
        clk,
        reg_update_en,
        mem_misaligned_load_dnxt,
        mem_misaligned_load
    );
    assign mem_misaligned_load_o = mem_misaligned_load;

    wire mem_misaligned_store_dnxt = mem_misaligned_store_i;
    wire mem_misaligned_store;
    gnrl_dffl #(1) mem_misaligned_store_ff (
        clk,
        reg_update_en,
        mem_misaligned_store_dnxt,
        mem_misaligned_store
    );
    assign mem_misaligned_store_o = mem_misaligned_store;

    // 预测分支信号寄存器
    wire is_pred_branch_dnxt = is_pred_branch_i;
    wire is_pred_branch;
    gnrl_dffl #(1) is_pred_branch_ff (
        clk,
        reg_update_en,
        is_pred_branch_dnxt,
        is_pred_branch
    );
    assign is_pred_branch_o = is_pred_branch;

    wire is_pred_jalr_dnxt = is_pred_jalr_i;
    wire is_pred_jalr;
    gnrl_dffl #(1) is_pred_jalr_ff (
        clk,
        reg_update_en,
        is_pred_jalr_dnxt,
        is_pred_jalr
    );
    assign is_pred_jalr_o = is_pred_jalr;

    wire [`INST_ADDR_WIDTH-1:0] pred_target_dnxt = pred_target_i;
    wire [`INST_ADDR_WIDTH-1:0] pred_target;
    gnrl_dffl #(`INST_ADDR_WIDTH) pred_target_ff (
        clk,
        reg_update_en,
        pred_target_dnxt,
        pred_target
    );
    assign pred_target_o = pred_target;

    // 指令有效信号寄存器
    wire inst_valid_dnxt = flush_en ? 1'b0 : inst_valid_i;
    wire inst_valid;
    gnrl_dfflr #(1) inst_valid_ff (
        clk,
        rst_n,
        reg_update_en,
        inst_valid_dnxt,
        inst_valid
    );
    assign inst_valid_o = inst_valid;

    // 指令内容流水线寄存器
    wire [`INST_DATA_WIDTH-1:0] inst_dnxt = inst_i;
    wire [`INST_DATA_WIDTH-1:0] inst;
    gnrl_dffl #(`INST_DATA_WIDTH) inst_ff (
        clk,
        reg_update_en,
        inst_dnxt,
        inst
    );
    assign inst_o = inst;

    // 非法指令流水线寄存器
    wire illegal_inst_dnxt = flush_en ? 1'b0 : illegal_inst_i;
    wire illegal_inst;
    gnrl_dfflr #(1) illegal_inst_ff (
        clk,
        rst_n,
        reg_update_en,
        illegal_inst_dnxt,
        illegal_inst
    );
    assign illegal_inst_o = illegal_inst;

    wire ctrl_clear = flush_en || !inst_valid_i;

    wire req_alu_dnxt = ctrl_clear ? 1'b0 : req_alu_i;
    wire req_alu;
    gnrl_dfflr #(1) req_alu_ff (
        clk,
        rst_n,
        reg_update_en,
        req_alu_dnxt,
        req_alu
    );
    assign req_alu_o = req_alu;

    wire [`ALU_OP_WIDTH-1:0] alu_op_info_dnxt = alu_op_info_i;
    wire [`ALU_OP_WIDTH-1:0] alu_op_info;
    gnrl_dffl #(`ALU_OP_WIDTH) alu_op_info_ff (
        clk,
        reg_update_en,
        alu_op_info_dnxt,
        alu_op_info
    );
    assign alu_op_info_o = alu_op_info;

    wire req_bjp_dnxt = ctrl_clear ? 1'b0 : req_bjp_i;
    wire req_bjp;
    gnrl_dfflr #(1) req_bjp_ff (
        clk,
        rst_n,
        reg_update_en,
        req_bjp_dnxt,
        req_bjp
    );
    assign req_bjp_o = req_bjp;

    wire [7:0] bjp_ctrl_dnxt =
        {bjp_op_jal_i, bjp_op_beq_i, bjp_op_bne_i, bjp_op_blt_i,
         bjp_op_bltu_i, bjp_op_bge_i, bjp_op_bgeu_i, bjp_op_jalr_i};
    wire [7:0] bjp_ctrl;
    gnrl_dffl #(8) bjp_ctrl_ff (
        clk,
        reg_update_en,
        bjp_ctrl_dnxt,
        bjp_ctrl
    );
    assign {bjp_op_jal_o, bjp_op_beq_o, bjp_op_bne_o,
            bjp_op_blt_o, bjp_op_bltu_o, bjp_op_bge_o, bjp_op_bgeu_o,
            bjp_op_jalr_o} = bjp_ctrl;

    wire req_mul_dnxt = ctrl_clear ? 1'b0 : req_mul_i;
    wire req_mul;
    gnrl_dfflr #(1) req_mul_ff (
        clk,
        rst_n,
        reg_update_en,
        req_mul_dnxt,
        req_mul
    );
    assign req_mul_o = req_mul;

    wire [3:0] mul_ctrl_dnxt =
        {mul_op_mul_i, mul_op_mulh_i, mul_op_mulhsu_i, mul_op_mulhu_i};
    wire [3:0] mul_ctrl;
    gnrl_dffl #(4) mul_ctrl_ff (
        clk,
        reg_update_en,
        mul_ctrl_dnxt,
        mul_ctrl
    );
    assign {mul_op_mul_o, mul_op_mulh_o, mul_op_mulhsu_o,
            mul_op_mulhu_o} = mul_ctrl;

    wire req_div_dnxt = ctrl_clear ? 1'b0 : req_div_i;
    wire req_div;
    gnrl_dfflr #(1) req_div_ff (
        clk,
        rst_n,
        reg_update_en,
        req_div_dnxt,
        req_div
    );
    assign req_div_o = req_div;

    wire [3:0] div_ctrl_dnxt =
        {div_op_div_i, div_op_divu_i, div_op_rem_i, div_op_remu_i};
    wire [3:0] div_ctrl;
    gnrl_dffl #(4) div_ctrl_ff (
        clk,
        reg_update_en,
        div_ctrl_dnxt,
        div_ctrl
    );
    assign {div_op_div_o, div_op_divu_o, div_op_rem_o,
            div_op_remu_o} = div_ctrl;

    wire req_csr_dnxt = ctrl_clear ? 1'b0 : req_csr_i;
    wire req_csr;
    gnrl_dfflr #(1) req_csr_ff (
        clk,
        rst_n,
        reg_update_en,
        req_csr_dnxt,
        req_csr
    );
    assign req_csr_o = req_csr;

    wire [2:0] csr_ctrl_dnxt = {csr_csrrw_i, csr_csrrs_i, csr_csrrc_i};
    wire [2:0] csr_ctrl;
    gnrl_dffl #(3) csr_ctrl_ff (
        clk,
        reg_update_en,
        csr_ctrl_dnxt,
        csr_ctrl
    );
    assign {csr_csrrw_o, csr_csrrs_o, csr_csrrc_o} = csr_ctrl;

    wire [`BUS_ADDR_WIDTH-1:0] csr_addr_dnxt = csr_addr_i;
    wire [`BUS_ADDR_WIDTH-1:0] csr_addr;
    gnrl_dffl #(`BUS_ADDR_WIDTH) csr_addr_ff (
        clk,
        reg_update_en,
        csr_addr_dnxt,
        csr_addr
    );
    assign csr_addr_o = csr_addr;

    wire req_mem_dnxt = ctrl_clear ? 1'b0 : req_mem_i;
    wire req_mem;
    gnrl_dfflr #(1) req_mem_ff (
        clk,
        rst_n,
        reg_update_en,
        req_mem_dnxt,
        req_mem
    );
    assign req_mem_o = req_mem;

    wire [12:0] mem_ctrl_dnxt =
        {mem_op_lb_i, mem_op_lh_i, mem_op_lw_i, mem_op_lbu_i,
         mem_op_lhu_i, mem_op_lwu_i, mem_op_ld_i, mem_op_load_i, mem_op_store_i,
         mem_op_sb_i, mem_op_sh_i, mem_op_sw_i, mem_op_sd_i};
    wire [12:0] mem_ctrl;
    gnrl_dffl #(13) mem_ctrl_ff (
        clk,
        reg_update_en,
        mem_ctrl_dnxt,
        mem_ctrl
    );
    assign {mem_op_lb_o, mem_op_lh_o, mem_op_lw_o, mem_op_lbu_o,
            mem_op_lhu_o, mem_op_lwu_o, mem_op_ld_o, mem_op_load_o,
            mem_op_store_o, mem_op_sb_o, mem_op_sh_o, mem_op_sw_o,
            mem_op_sd_o} = mem_ctrl;

    wire [5:0] sys_ctrl_dnxt = ctrl_clear ? 6'b0 :
        {sys_op_nop_i, sys_op_mret_i, sys_op_ecall_i, sys_op_ebreak_i,
         sys_op_fence_i, sys_op_dret_i};
    wire [5:0] sys_ctrl;
    gnrl_dfflr #(6) sys_ctrl_ff (
        clk,
        rst_n,
        reg_update_en,
        sys_ctrl_dnxt,
        sys_ctrl
    );
    assign {sys_op_nop_o, sys_op_mret_o, sys_op_ecall_o, sys_op_ebreak_o,
            sys_op_fence_o, sys_op_dret_o} = sys_ctrl;

    // EXU-local bypass control. Data stays inside EXU; dispatch only carries
    // these one-bit selects through the pipe.
    wire [15:0] pass_ctrl_dnxt =
        {alu_result_bank_i,
         mul_bypass_bank_op2_i, mul_bypass_bank_op1_i,
         mul_bypass_op2_i, mul_bypass_op1_i,
         lsu_bypass_bank_op2_i, lsu_bypass_bank_op1_i,
         lsu_bypass_op2_i, lsu_bypass_op1_i,
         alu_bypass_bank_op2_i, alu_bypass_bank_op1_i,
         mem_pass_op2_i, mul_pass_op2_i, mul_pass_op1_i,
         alu_pass_op2_i, alu_pass_op1_i};
    wire [15:0] pass_ctrl;
    gnrl_dffl #(16) pass_ctrl_ff (
        clk,
        reg_update_en,
        pass_ctrl_dnxt,
        pass_ctrl
    );

    assign alu_pass_op1_o = pass_ctrl[0];
    assign alu_pass_op2_o = pass_ctrl[1];
    assign mul_pass_op1_o = pass_ctrl[2];
    assign mul_pass_op2_o = pass_ctrl[3];
    assign div_pass_op1_o = 1'b0;
    assign div_pass_op2_o = 1'b0;
    assign mem_pass_op2_o = pass_ctrl[4];
    assign alu_bypass_bank_op1_o = pass_ctrl[5];
    assign alu_bypass_bank_op2_o = pass_ctrl[6];
    assign lsu_bypass_op1_o = pass_ctrl[7];
    assign lsu_bypass_op2_o = pass_ctrl[8];
    assign lsu_bypass_bank_op1_o = pass_ctrl[9];
    assign lsu_bypass_bank_op2_o = pass_ctrl[10];
    assign mul_bypass_op1_o = pass_ctrl[11];
    assign mul_bypass_op2_o = pass_ctrl[12];
    assign mul_bypass_bank_op1_o = pass_ctrl[13];
    assign mul_bypass_bank_op2_o = pass_ctrl[14];
    assign alu_result_bank_o = pass_ctrl[15];

endmodule
