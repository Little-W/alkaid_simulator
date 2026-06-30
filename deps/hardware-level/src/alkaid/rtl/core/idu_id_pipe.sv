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

// 将译码结果向执行模块传递
module idu_id_pipe (

    input wire clk,
    input wire rst_n,
    // 输入
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,  // 指令地址
    input wire                        inst_len_2_i,
    input wire reg_we_i,  // 写通用寄存器标志
    input wire [`REG_ADDR_WIDTH-1:0] reg_waddr_i,  // 写通用寄存器地址
    input wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_i,  // 读通用寄存器1地址
    input wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_i,  // 读通用寄存器2地址
    input wire csr_we_i,  // 写CSR寄存器标志
    input wire [`DECINFO_WIDTH-1:0] dec_info_bus_i,
    input wire [`REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire is_pred_branch_i,  // 添加预测分支指令标志输入
    input wire is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_i,
    input wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_i,
    input wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_i,
    input wire inst_valid_i,  // 指令有效输入
    input wire illegal_inst_i,  // 非法指令输入
    input wire [`INST_DATA_WIDTH-1:0] inst_i,  // 指令内容输入
    input wire rs1_re,  // rs1寄存器是否需要访问
    input wire rs2_re,  // rs2寄存器是否需要访问
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_i,  // 

    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i,  // 流水线暂停标志

    output wire [  `INST_ADDR_WIDTH-1:0] inst_addr_o,       // 指令地址
    output wire                          inst_len_2_o,
    output wire                          reg_we_o,          // 写通用寄存器标志
    output wire [   `REG_ADDR_WIDTH-1:0] reg_waddr_o,       // 写通用寄存器地址
    output wire [   `REG_ADDR_WIDTH-1:0] reg1_raddr_o,      // 读通用寄存器1地址
    output wire [   `REG_ADDR_WIDTH-1:0] reg2_raddr_o,      // 读通用寄存器2地址
    output wire                          csr_we_o,          // 写CSR寄存器标志
    output wire [ `REG_DATA_WIDTH-1:0] dec_imm_o,         // 立即数
    output wire [    `DECINFO_WIDTH-1:0] dec_info_bus_o,    // 译码信息总线
    output wire                          is_pred_branch_o,  // 添加预测分支指令标志输出
    output wire                          is_pred_jalr_o,
    output wire [  `INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_o,
    output wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_o,
    output wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_o,
    output wire                          inst_valid_o,      // 指令有效输出
    output wire                          illegal_inst_o,    // 非法指令输出
    output wire [  `INST_DATA_WIDTH-1:0] inst_o,            // 指令内容输出
    output wire                          rs1_re_o,
    output wire                          rs2_re_o,
    output wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_o      // 
);

    wire                        flush_en = stall_flag_i[`CU_FLUSH];
    wire                        stall_en = stall_flag_i[`CU_STALL_ID];
    wire                        reg_update_en = ~stall_en;

    wire [`INST_ADDR_WIDTH-1:0] inst_addr_dnxt = inst_addr_i;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr;
    gnrl_dffl #(`INST_ADDR_WIDTH) inst_addr_ff (
        clk,
        reg_update_en,
        inst_addr_dnxt,
        inst_addr
    );
    assign inst_addr_o = inst_addr;

`ifdef ALKAID_ENABLE_C
    wire inst_len_2;
    gnrl_dffl #(1) inst_len_2_ff (
        clk,
        reg_update_en,
        inst_len_2_i,
        inst_len_2
    );
    assign inst_len_2_o = inst_len_2;
`else
    assign inst_len_2_o = 1'b0;
`endif

    wire reg_we_dnxt = flush_en ? `WriteDisable : reg_we_i;
    wire reg_we;
    gnrl_dfflr #(1) reg_we_ff (
        clk,
        rst_n,
        reg_update_en,
        reg_we_dnxt,
        reg_we
    );
    assign reg_we_o = reg_we;

    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_dnxt = reg_waddr_i;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr;
    gnrl_dffl #(`REG_ADDR_WIDTH) reg_waddr_ff (
        clk,
        reg_update_en,
        reg_waddr_dnxt,
        reg_waddr
    );
    assign reg_waddr_o = reg_waddr;

    // 传递寄存器地址而非数据
    wire [`REG_ADDR_WIDTH-1:0] reg1_raddr;
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_dnxt =
        flush_en ? reg1_raddr : reg1_raddr_i;
`else
    wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_dnxt = reg1_raddr_i;
`endif
    gnrl_dffl #(`REG_ADDR_WIDTH) reg1_raddr_ff (
        clk,
        reg_update_en,
        reg1_raddr_dnxt,
        reg1_raddr
    );
    assign reg1_raddr_o = reg1_raddr;

    wire [`REG_ADDR_WIDTH-1:0] reg2_raddr;
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_dnxt =
        flush_en ? reg2_raddr : reg2_raddr_i;
`else
    wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_dnxt = reg2_raddr_i;
`endif
    gnrl_dffl #(`REG_ADDR_WIDTH) reg2_raddr_ff (
        clk,
        reg_update_en,
        reg2_raddr_dnxt,
        reg2_raddr
    );
    assign reg2_raddr_o = reg2_raddr;

    wire csr_we_dnxt = flush_en ? `WriteDisable : csr_we_i;
    wire csr_we;
    gnrl_dfflr #(1) csr_we_ff (
        clk,
        rst_n,
        reg_update_en,
        csr_we_dnxt,
        csr_we
    );
    assign csr_we_o = csr_we;

    // 译码信息总线传递
    wire [`DECINFO_WIDTH-1:0] dec_info_bus_dnxt = dec_info_bus_i;
    wire [`DECINFO_WIDTH-1:0] dec_info_bus;
    gnrl_dffl #(`DECINFO_WIDTH) dec_info_bus_ff (
        clk,
        reg_update_en,
        dec_info_bus_dnxt,
        dec_info_bus
    );
    assign dec_info_bus_o = dec_info_bus;

    // 立即数传递
    wire [`REG_DATA_WIDTH-1:0] dec_imm_dnxt = dec_imm_i;
    wire [`REG_DATA_WIDTH-1:0] dec_imm;
    gnrl_dffl #(`REG_DATA_WIDTH) dec_imm_ff (
        clk,
        reg_update_en,
        dec_imm_dnxt,
        dec_imm
    );
    assign dec_imm_o = dec_imm;

    // 预测分支信号传递
    wire is_pred_branch_dnxt = flush_en ? 1'b0 : is_pred_branch_i;
    wire is_pred_branch;
    gnrl_dfflr #(1) is_pred_branch_ff (
        clk,
        rst_n,
        reg_update_en,
        is_pred_branch_dnxt,
        is_pred_branch
    );
    assign is_pred_branch_o = is_pred_branch;

    wire is_pred_jalr_dnxt = flush_en ? 1'b0 : is_pred_jalr_i;
    wire is_pred_jalr;
    gnrl_dfflr #(1) is_pred_jalr_ff (
        clk,
        rst_n,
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

    wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_dnxt = pred_history_i;
    wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history;
    gnrl_dffl #(`ALKAID_BPU_GHR_BITS) pred_history_ff (
        clk,
        reg_update_en,
        pred_history_dnxt,
        pred_history
    );
    assign pred_history_o = pred_history;

    wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_dnxt = pred_counter_i;
    wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter;
    gnrl_dffl #(`ALKAID_BPU_CTR_BITS) pred_counter_ff (
        clk,
        reg_update_en,
        pred_counter_dnxt,
        pred_counter
    );
    assign pred_counter_o = pred_counter;

    wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_dnxt = ras_sp_i;
    wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp;
    gnrl_dffl #(`ALKAID_RAS_IDX_BITS) ras_sp_ff (
        clk,
        reg_update_en,
        ras_sp_dnxt,
        ras_sp
    );
    assign ras_sp_o = ras_sp;

    wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_dnxt = ras_count_i;
    wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count;
    gnrl_dffl #(`ALKAID_RAS_COUNT_BITS) ras_count_ff (
        clk,
        reg_update_en,
        ras_count_dnxt,
        ras_count
    );
    assign ras_count_o = ras_count;

    // 指令有效信号传递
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

    // 非法指令信号传递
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

    // 指令内容传递
    wire [`INST_DATA_WIDTH-1:0] inst_dnxt = inst_i;
    wire [`INST_DATA_WIDTH-1:0] inst;
    gnrl_dffl #(`INST_DATA_WIDTH) inst_ff (
        clk,
        reg_update_en,
        inst_dnxt,
        inst
    );
    assign inst_o = inst;

    // 传递rs1_re
    wire rs1_re_dnxt = flush_en ? 1'b0 : rs1_re;
    wire rs1_re_q;
    gnrl_dfflr #(1) rs1_re_ff (
        clk,
        rst_n,
        reg_update_en,
        rs1_re_dnxt,
        rs1_re_q
    );
    assign rs1_re_o = rs1_re_q;

    // 传递rs2_re
    wire rs2_re_dnxt = flush_en ? 1'b0 : rs2_re;
    wire rs2_re_q;
    gnrl_dfflr #(1) rs2_re_ff (
        clk,
        rst_n,
        reg_update_en,
        rs2_re_dnxt,
        rs2_re_q
    );
    assign rs2_re_o = rs2_re_q;

    // ex_info_bus流水传递
    wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_dnxt = ex_info_bus_i;
    wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_q;
    gnrl_dffl #(`EX_INFO_BUS_WIDTH) ex_info_bus_ff (
        clk,
        reg_update_en,
        ex_info_bus_dnxt,
        ex_info_bus_q
    );
    assign ex_info_bus_o = ex_info_bus_q;

endmodule
