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
    input wire [ `DECINFO_WIDTH-1:0] dec_info_bus_i,
    // 寄存rs1/rs2数据
    input wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_i,
    input wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_i,
    input wire                       is_pred_branch_i,  // 预测分支信号输入
    // 非法指令信号输入
    input wire                       illegal_inst_i,

    // ALU输入端口
    input wire [ `REG_DATA_WIDTH-1:0] alu_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_op2_i,
    input wire                     alu_pass_op1_i,
    input wire                     alu_pass_op2_i,
    // 旁路信号输入
    input wire                     mul_pass_op1_i,
    input wire                     mul_pass_op2_i,

    // BJP输入端口
    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,
    input wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_i,
    input wire        bjp_pass_op1_i,
    input wire        bjp_pass_op2_i,

    // MUL输入端口
    input wire [`REG_DATA_WIDTH-1:0] mul_op1_i,
    input wire [`REG_DATA_WIDTH-1:0] mul_op2_i,

    // DIV输入端口
    input wire [`REG_DATA_WIDTH-1:0] div_op1_i,
    input wire [`REG_DATA_WIDTH-1:0] div_op2_i,

    // CSR输入端口
    input wire [`REG_DATA_WIDTH-1:0] csr_op1_i,

    // MEM输入端口
    input wire [`BUS_ADDR_WIDTH-1:0] mem_addr_i,
    input wire [`REG_DATA_WIDTH-1:0] mem_wdata_i,
    input wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_i,
    input wire mem_misaligned_load_i,
    input wire mem_misaligned_store_i,
    input wire mem_pass_op1_i,
    input wire mem_pass_op2_i,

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
    output wire [ `DECINFO_WIDTH-1:0] dec_info_bus_o,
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
    // MUL/DIV/CSR旁路信号输出
    output wire                     mul_pass_op1_o,
    output wire                     mul_pass_op2_o,
    output wire                     div_pass_op1_o,
    output wire                     div_pass_op2_o,
    output wire                     csr_pass_op1_o,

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
    output wire [`BUS_ADDR_WIDTH-1:0] mem_addr_o,
    output wire [`REG_DATA_WIDTH-1:0] mem_wdata_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire mem_misaligned_load_o,
    output wire mem_misaligned_store_o,
    output wire mem_pass_op1_o,
    output wire mem_pass_op2_o,

    // SYS输出端口
    output wire sys_op_nop_o,
    output wire sys_op_mret_o,
    output wire sys_op_ecall_o,
    output wire sys_op_ebreak_o,
    output wire sys_op_fence_o,
    output wire sys_op_dret_o,
    output wire is_pred_branch_o,  // 预测分支信号输出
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
    gnrl_dfflr #(`INST_ADDR_WIDTH) inst_addr_ff (
        clk,
        rst_n,
        reg_update_en,
        inst_addr_dnxt,
        inst_addr
    );
    assign inst_addr_o = inst_addr;

    // 指令ID寄存器
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_dnxt = commit_id_i;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id;
    gnrl_dfflr #(`COMMIT_ID_WIDTH) commit_id_ff (
        clk,
        rst_n,
        reg_update_en,
        commit_id_dnxt,
        commit_id
    );
    assign commit_id_o = commit_id;

    // 寄存器写使能寄存器
    wire reg_we_dnxt = reg_we_i;
    wire reg_we;
    gnrl_dfflr #(1) reg_we_ff (
        clk,
        rst_n,
        reg_update_en,
        reg_we_dnxt,
        reg_we
    );
    assign reg_we_o = reg_we;

    // 寄存器写地址寄存器
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_dnxt = reg_waddr_i;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr;
    gnrl_dfflr #(`REG_ADDR_WIDTH) reg_waddr_ff (
        clk,
        rst_n,
        reg_update_en,
        reg_waddr_dnxt,
        reg_waddr
    );
    assign reg_waddr_o = reg_waddr;

    // CSR写使能寄存器
    wire csr_we_dnxt = csr_we_i;
    wire csr_we;
    gnrl_dfflr #(1) csr_we_ff (
        clk,
        rst_n,
        reg_update_en,
        csr_we_dnxt,
        csr_we
    );
    assign csr_we_o = csr_we;

    // CSR写地址寄存器
    wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_dnxt = csr_waddr_i;
    wire [`BUS_ADDR_WIDTH-1:0] csr_waddr;
    gnrl_dfflr #(`BUS_ADDR_WIDTH) csr_waddr_ff (
        clk,
        rst_n,
        reg_update_en,
        csr_waddr_dnxt,
        csr_waddr
    );
    assign csr_waddr_o = csr_waddr;

    // CSR读地址寄存器
    wire [`BUS_ADDR_WIDTH-1:0] csr_raddr_dnxt = csr_raddr_i;
    wire [`BUS_ADDR_WIDTH-1:0] csr_raddr;
    gnrl_dfflr #(`BUS_ADDR_WIDTH) csr_raddr_ff (
        clk,
        rst_n,
        reg_update_en,
        csr_raddr_dnxt,
        csr_raddr
    );
    assign csr_raddr_o = csr_raddr;

    // 立即数寄存器
    wire [`REG_DATA_WIDTH-1:0] dec_imm_dnxt = dec_imm_i;
    wire [`REG_DATA_WIDTH-1:0] dec_imm;
    gnrl_dfflr #(`REG_DATA_WIDTH) dec_imm_ff (
        clk,
        rst_n,
        reg_update_en,
        dec_imm_dnxt,
        dec_imm
    );
    assign dec_imm_o = dec_imm;

    // 译码信息总线寄存器
    wire [`DECINFO_WIDTH-1:0] dec_info_bus_dnxt =
        (flush_en || !inst_valid_i) ? {`DECINFO_WIDTH{1'b0}} : dec_info_bus_i;
    wire [`DECINFO_WIDTH-1:0] dec_info_bus;
    gnrl_dfflr #(`DECINFO_WIDTH) dec_info_bus_ff (
        clk,
        rst_n,
        reg_update_en,
        dec_info_bus_dnxt,
        dec_info_bus
    );
    assign dec_info_bus_o = dec_info_bus;

    // rs1_rdata寄存器
    wire [`REG_DATA_WIDTH-1:0] rs1_rdata_dnxt = rs1_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] rs1_rdata;
    gnrl_dfflr #(`REG_DATA_WIDTH) rs1_rdata_ff (
        clk,
        rst_n,
        reg_update_en,
        rs1_rdata_dnxt,
        rs1_rdata
    );
    assign rs1_rdata_o = rs1_rdata;

    // rs2_rdata寄存器
    wire [`REG_DATA_WIDTH-1:0] rs2_rdata_dnxt = rs2_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] rs2_rdata;
    gnrl_dfflr #(`REG_DATA_WIDTH) rs2_rdata_ff (
        clk,
        rst_n,
        reg_update_en,
        rs2_rdata_dnxt,
        rs2_rdata
    );
    assign rs2_rdata_o = rs2_rdata;

    wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_dnxt =
        flush_en ? {`COMMIT_ID_WIDTH{1'b0}} : rs1_dep_id_i;
    wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id;
    gnrl_dfflr #(`COMMIT_ID_WIDTH) rs1_dep_id_ff (
        clk,
        rst_n,
        reg_update_en,
        rs1_dep_id_dnxt,
        rs1_dep_id
    );
    assign rs1_dep_id_o = rs1_dep_id;

    wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_dnxt =
        flush_en ? {`COMMIT_ID_WIDTH{1'b0}} : rs2_dep_id_i;
    wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id;
    gnrl_dfflr #(`COMMIT_ID_WIDTH) rs2_dep_id_ff (
        clk,
        rst_n,
        reg_update_en,
        rs2_dep_id_dnxt,
        rs2_dep_id
    );
    assign rs2_dep_id_o = rs2_dep_id;

    // ALU操作数寄存
    wire [`REG_DATA_WIDTH-1:0] alu_op1_dnxt = alu_op1_i;
    wire [`REG_DATA_WIDTH-1:0] alu_op1;
    gnrl_dfflr #(`REG_DATA_WIDTH) alu_op1_ff (
        clk,
        rst_n,
        reg_update_en,
        alu_op1_dnxt,
        alu_op1
    );
    assign alu_op1_o = alu_op1;

    wire [`REG_DATA_WIDTH-1:0] alu_op2_dnxt = alu_op2_i;
    wire [`REG_DATA_WIDTH-1:0] alu_op2;
    gnrl_dfflr #(`REG_DATA_WIDTH) alu_op2_ff (
        clk,
        rst_n,
        reg_update_en,
        alu_op2_dnxt,
        alu_op2
    );
    assign alu_op2_o = alu_op2;

    // BJP数据寄存
    wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_dnxt = bjp_adder_result_i;
    wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result;
    gnrl_dfflr #(`INST_ADDR_WIDTH) bjp_adder_result_ff (
        clk,
        rst_n,
        reg_update_en,
        bjp_adder_result_dnxt,
        bjp_adder_result
    );
    assign bjp_adder_result_o = bjp_adder_result;

    wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_dnxt = bjp_next_pc_i;
    wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc;
    gnrl_dfflr #(`INST_ADDR_WIDTH) bjp_next_pc_ff (
        clk,
        rst_n,
        reg_update_en,
        bjp_next_pc_dnxt,
        bjp_next_pc
    );
    assign bjp_next_pc_o = bjp_next_pc;

    wire bjp_pass_op1_dnxt = bjp_pass_op1_i;
    wire bjp_pass_op1;
    gnrl_dfflr #(1) bjp_pass_op1_ff (
        clk,
        rst_n,
        reg_update_en,
        bjp_pass_op1_dnxt,
        bjp_pass_op1
    );
    assign bjp_pass_op1_o = bjp_pass_op1;

    wire bjp_pass_op2_dnxt = bjp_pass_op2_i;
    wire bjp_pass_op2;
    gnrl_dfflr #(1) bjp_pass_op2_ff (
        clk,
        rst_n,
        reg_update_en,
        bjp_pass_op2_dnxt,
        bjp_pass_op2
    );
    assign bjp_pass_op2_o = bjp_pass_op2;

    // MUL操作数寄存器
    wire [`REG_DATA_WIDTH-1:0] mul_op1_dnxt = mul_op1_i;
    wire [`REG_DATA_WIDTH-1:0] mul_op1;
    gnrl_dfflr #(`REG_DATA_WIDTH) mul_op1_ff (
        clk,
        rst_n,
        reg_update_en,
        mul_op1_dnxt,
        mul_op1
    );
    assign mul_op1_o = mul_op1;

    wire [`REG_DATA_WIDTH-1:0] mul_op2_dnxt = mul_op2_i;
    wire [`REG_DATA_WIDTH-1:0] mul_op2;
    gnrl_dfflr #(`REG_DATA_WIDTH) mul_op2_ff (
        clk,
        rst_n,
        reg_update_en,
        mul_op2_dnxt,
        mul_op2
    );
    assign mul_op2_o = mul_op2;

    // DIV操作数寄存器
    wire [`REG_DATA_WIDTH-1:0] div_op1_dnxt = div_op1_i;
    wire [`REG_DATA_WIDTH-1:0] div_op1;
    gnrl_dfflr #(`REG_DATA_WIDTH) div_op1_ff (
        clk,
        rst_n,
        reg_update_en,
        div_op1_dnxt,
        div_op1
    );
    assign div_op1_o = div_op1;

    wire [`REG_DATA_WIDTH-1:0] div_op2_dnxt = div_op2_i;
    wire [`REG_DATA_WIDTH-1:0] div_op2;
    gnrl_dfflr #(`REG_DATA_WIDTH) div_op2_ff (
        clk,
        rst_n,
        reg_update_en,
        div_op2_dnxt,
        div_op2
    );
    assign div_op2_o = div_op2;

    // CSR操作数寄存
    wire [`REG_DATA_WIDTH-1:0] csr_op1_dnxt = csr_op1_i;
    wire [`REG_DATA_WIDTH-1:0] csr_op1;
    gnrl_dfflr #(`REG_DATA_WIDTH) csr_op1_ff (
        clk,
        rst_n,
        reg_update_en,
        csr_op1_dnxt,
        csr_op1
    );
    assign csr_op1_o = csr_op1;

    // MEM地址寄存
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr_dnxt = mem_addr_i;
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr;
    gnrl_dfflr #(`BUS_ADDR_WIDTH) mem_addr_ff (
        clk,
        rst_n,
        reg_update_en,
        mem_addr_dnxt,
        mem_addr
    );
    assign mem_addr_o = mem_addr;

    wire [`REG_DATA_WIDTH-1:0] mem_wdata_dnxt = mem_wdata_i;
    wire [`REG_DATA_WIDTH-1:0] mem_wdata;
    gnrl_dfflr #(`REG_DATA_WIDTH) mem_wdata_ff (
        clk,
        rst_n,
        reg_update_en,
        mem_wdata_dnxt,
        mem_wdata
    );
    assign mem_wdata_o = mem_wdata;

    wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_dnxt = mem_wmask_i;
    wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask;
    gnrl_dfflr #(`BUS_DATA_WIDTH/8) mem_wmask_ff (
        clk,
        rst_n,
        reg_update_en,
        mem_wmask_dnxt,
        mem_wmask
    );
    assign mem_wmask_o = mem_wmask;

    wire mem_misaligned_load_dnxt =
        (flush_en || !inst_valid_i) ? 1'b0 : mem_misaligned_load_i;
    wire mem_misaligned_load;
    gnrl_dfflr #(1) mem_misaligned_load_ff (
        clk,
        rst_n,
        reg_update_en,
        mem_misaligned_load_dnxt,
        mem_misaligned_load
    );
    assign mem_misaligned_load_o = mem_misaligned_load;

    wire mem_misaligned_store_dnxt =
        (flush_en || !inst_valid_i) ? 1'b0 : mem_misaligned_store_i;
    wire mem_misaligned_store;
    gnrl_dfflr #(1) mem_misaligned_store_ff (
        clk,
        rst_n,
        reg_update_en,
        mem_misaligned_store_dnxt,
        mem_misaligned_store
    );
    assign mem_misaligned_store_o = mem_misaligned_store;

    // 预测分支信号寄存器
    wire is_pred_branch_dnxt = is_pred_branch_i;
    wire is_pred_branch;
    gnrl_dfflr #(1) is_pred_branch_ff (
        clk,
        rst_n,
        reg_update_en,
        is_pred_branch_dnxt,
        is_pred_branch
    );
    assign is_pred_branch_o = is_pred_branch;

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
    gnrl_dfflr #(`INST_DATA_WIDTH) inst_ff (
        clk,
        rst_n,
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

    wire [`DECINFO_GRP_WIDTH-1:0] pipe_grp =
        dec_info_bus[`DECINFO_GRP_BUS];
    wire pipe_op_alu    = (pipe_grp == `DECINFO_GRP_ALU);
    wire pipe_op_bjp    = (pipe_grp == `DECINFO_GRP_BJP);
    wire pipe_op_muldiv = (pipe_grp == `DECINFO_GRP_MULDIV);
    wire pipe_op_csr    = (pipe_grp == `DECINFO_GRP_CSR);
    wire pipe_op_mem    = (pipe_grp == `DECINFO_GRP_MEM);
    wire pipe_op_sys    = (pipe_grp == `DECINFO_GRP_SYS);
    wire [`DECINFO_WIDTH-1:0] pipe_alu_info =
        {`DECINFO_WIDTH{pipe_op_alu}} & dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] pipe_bjp_info =
        {`DECINFO_WIDTH{pipe_op_bjp}} & dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] pipe_muldiv_info =
        {`DECINFO_WIDTH{pipe_op_muldiv}} & dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] pipe_csr_info =
        {`DECINFO_WIDTH{pipe_op_csr}} & dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] pipe_sys_info =
        {`DECINFO_WIDTH{pipe_op_sys}} & dec_info_bus;

    wire pipe_bjp_wb_req = pipe_bjp_info[`DECINFO_BJP_JUMP];
    assign req_alu_o = inst_valid && (pipe_op_alu || pipe_bjp_wb_req);
    assign alu_op_info_o = {
`ifdef DECINFO_ALU_BINV
        pipe_alu_info[`DECINFO_ALU_BINV],
`endif
`ifdef DECINFO_ALU_BCLR
        pipe_alu_info[`DECINFO_ALU_BCLR],
`endif
        pipe_alu_info[`DECINFO_ALU_BEXT],
        pipe_alu_info[`DECINFO_ALU_BSET],
        pipe_alu_info[`DECINFO_ALU_ZEXT_H],
        pipe_alu_info[`DECINFO_ALU_SEXT_H],
        pipe_alu_info[`DECINFO_ALU_MAXU],
        pipe_alu_info[`DECINFO_ALU_MINU],
        pipe_alu_info[`DECINFO_ALU_MAX],
        pipe_alu_info[`DECINFO_ALU_MIN],
        pipe_alu_info[`DECINFO_ALU_ANDN],
        pipe_alu_info[`DECINFO_ALU_SH3ADD],
        pipe_alu_info[`DECINFO_ALU_SH2ADD],
        pipe_alu_info[`DECINFO_ALU_SH1ADD],
        pipe_alu_info[`DECINFO_ALU_ZEXT32],
        pipe_alu_info[`DECINFO_ALU_WORD],
        pipe_bjp_wb_req,
        pipe_alu_info[`DECINFO_ALU_AUIPC],
        pipe_alu_info[`DECINFO_ALU_LUI],
        pipe_alu_info[`DECINFO_ALU_AND],
        pipe_alu_info[`DECINFO_ALU_OR],
        pipe_alu_info[`DECINFO_ALU_SRA],
        pipe_alu_info[`DECINFO_ALU_SRL],
        pipe_alu_info[`DECINFO_ALU_XOR],
        pipe_alu_info[`DECINFO_ALU_SLTU],
        pipe_alu_info[`DECINFO_ALU_SLT],
        pipe_alu_info[`DECINFO_ALU_SLL],
        pipe_alu_info[`DECINFO_ALU_SUB],
        pipe_alu_info[`DECINFO_ALU_ADD]
    };

    wire pipe_req_bjp = inst_valid && pipe_op_bjp;
    wire pipe_bjp_op1_rs1 = pipe_bjp_info[`DECINFO_BJP_OP1RS1];
    assign req_bjp_o      = pipe_req_bjp;
    assign bjp_op_jal_o   = pipe_req_bjp && pipe_bjp_wb_req && !pipe_bjp_op1_rs1;
    assign bjp_op_beq_o   = pipe_req_bjp && pipe_bjp_info[`DECINFO_BJP_BEQ];
    assign bjp_op_bne_o   = pipe_req_bjp && pipe_bjp_info[`DECINFO_BJP_BNE];
    assign bjp_op_blt_o   = pipe_req_bjp && pipe_bjp_info[`DECINFO_BJP_BLT];
    assign bjp_op_bltu_o  = pipe_req_bjp && pipe_bjp_info[`DECINFO_BJP_BLTU];
    assign bjp_op_bge_o   = pipe_req_bjp && pipe_bjp_info[`DECINFO_BJP_BGE];
    assign bjp_op_bgeu_o  = pipe_req_bjp && pipe_bjp_info[`DECINFO_BJP_BGEU];
    assign bjp_op_jalr_o  = pipe_req_bjp && pipe_bjp_op1_rs1;

    assign req_mul_o       = inst_valid && pipe_muldiv_info[`DECINFO_MULDIV_OP_MUL];
    assign mul_op_mul_o    = pipe_muldiv_info[`DECINFO_MULDIV_MUL];
    assign mul_op_mulh_o   = pipe_muldiv_info[`DECINFO_MULDIV_MULH];
    assign mul_op_mulhsu_o = pipe_muldiv_info[`DECINFO_MULDIV_MULHSU];
    assign mul_op_mulhu_o  = pipe_muldiv_info[`DECINFO_MULDIV_MULHU];

    assign req_div_o       = inst_valid && pipe_muldiv_info[`DECINFO_MULDIV_OP_DIV];
    assign div_op_div_o    = pipe_muldiv_info[`DECINFO_MULDIV_DIV];
    assign div_op_divu_o   = pipe_muldiv_info[`DECINFO_MULDIV_DIVU];
    assign div_op_rem_o    = pipe_muldiv_info[`DECINFO_MULDIV_REM];
    assign div_op_remu_o   = pipe_muldiv_info[`DECINFO_MULDIV_REMU];

    assign req_csr_o   = inst_valid && pipe_op_csr;
    assign csr_addr_o  = {{(`BUS_ADDR_WIDTH-12){1'b0}},
                          pipe_csr_info[`DECINFO_CSR_CSRADDR]};
    assign csr_csrrw_o = pipe_csr_info[`DECINFO_CSR_CSRRW];
    assign csr_csrrs_o = pipe_csr_info[`DECINFO_CSR_CSRRS];
    assign csr_csrrc_o = pipe_csr_info[`DECINFO_CSR_CSRRC];

    assign req_mem_o = inst_valid && pipe_op_mem;

    assign sys_op_nop_o    = inst_valid && pipe_sys_info[`DECINFO_SYS_NOP];
    assign sys_op_mret_o   = inst_valid && pipe_sys_info[`DECINFO_SYS_MRET];
    assign sys_op_ecall_o  = inst_valid && pipe_sys_info[`DECINFO_SYS_ECALL];
    assign sys_op_ebreak_o = inst_valid && pipe_sys_info[`DECINFO_SYS_EBREAK];
    assign sys_op_fence_o  = inst_valid && pipe_sys_info[`DECINFO_SYS_FENCE];
    assign sys_op_dret_o   = inst_valid && pipe_sys_info[`DECINFO_SYS_DRET];

    // EXU-local bypass control. Data stays inside EXU; dispatch only carries
    // these one-bit selects through the pipe.
    wire [5:0] pass_ctrl_dnxt = flush_en ?
        6'b0 :
        {mem_pass_op2_i, mem_pass_op1_i, mul_pass_op2_i, mul_pass_op1_i,
         alu_pass_op2_i, alu_pass_op1_i};
    wire [5:0] pass_ctrl;
    gnrl_dfflr #(6) pass_ctrl_ff (
        clk,
        rst_n,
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
    assign csr_pass_op1_o = 1'b0;
    assign mem_pass_op1_o = pass_ctrl[4];
    assign mem_pass_op2_o = pass_ctrl[5];

endmodule
