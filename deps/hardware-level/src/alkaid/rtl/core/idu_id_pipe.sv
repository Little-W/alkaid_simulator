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
module idu_id_pipe #(
    parameter int PIPELINE_STAGES = 5,
    parameter bit ENABLE_RV64 = 1'b0,
    parameter bit ENABLE_C = 1'b0,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2
) (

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
    input wire pred_taken_i,
    input wire is_pred_branch_i,  // 输入当前指令是否为预测的条件分支
    input wire is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0] pred_ghr_i,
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
    output wire                          pred_taken_o,
    output wire                          is_pred_branch_o,  // 输出当前指令是否为预测的条件分支
    output wire                          is_pred_jalr_o,
    output wire [  `INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0]       pred_ghr_o,
    output wire                          inst_valid_o,      // 指令有效输出
    output wire                          illegal_inst_o,    // 非法指令输出
    output wire [  `INST_DATA_WIDTH-1:0] inst_o,            // 指令内容输出
    output wire                          rs1_re_o,
    output wire                          rs2_re_o,
    output wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_o      // 
);

    wire                        flush_en = stall_flag_i[`CU_FLUSH];
    wire                        stall_en = stall_flag_i[`CU_STALL_ID];
    wire                        payload_update_en = ~stall_en;
    // 在此本地寄存位置一次性捕获较晚已解析的跳转修正跳转修正有效位在同一沿后立即屏蔽该项，
    // 若流水仍停顿，则让有效触发器在下一沿实体化气泡；停顿释放时，该沿按相同规则接收跳转修正后的新指令
    wire                        flush_pending;
    gnrl_dff #(1) flush_pending_ff (
        .clk  (clk),
        .rst_n(rst_n),
        .dnxt (flush_en),
        .qout (flush_pending)
    );
    // 当前刷新不再驱动有效寄存器 CE/D，仅附近寄存的跳转修正有效位能将保持的陈旧有效位置零
    wire                        valid_update_en =
        payload_update_en | flush_pending;
    wire                        inst_valid;
    wire                        visible_inst_valid =
        inst_valid && !flush_pending;

    wire [`INST_ADDR_WIDTH-1:0] inst_addr_dnxt = inst_addr_i;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr;
    // 对较晚 CU_STALL_ID 组合锥上的数据项组使用显式 D 输入保持，使保持选择器可复制至各寄存器附近
    // csr_we、is_pred_jalr 及可选 C inst_len 字段保持原生 CE 实现；inst_valid_ff 仍是独立可复位有效寄存位置，
    // 并保留刷新优先级
    gnrl_dffl_dmux #(`INST_ADDR_WIDTH) inst_addr_ff (
        clk,
        payload_update_en,
        inst_addr_dnxt,
        inst_addr
    );
    assign inst_addr_o = inst_addr;

    generate
        if (ENABLE_C) begin : gen_c_inst_len_2
            wire inst_len_2;
            gnrl_dffl #(1) inst_len_2_ff (
                clk,
                payload_update_en,
                inst_len_2_i,
                inst_len_2
            );
            assign inst_len_2_o = inst_len_2;
        end else begin : gen_no_c_inst_len_2
            assign inst_len_2_o = 1'b0;
        end
    endgenerate

    wire reg_we;
    gnrl_dffl_dmux #(1) reg_we_ff (
        clk,
        payload_update_en,
        reg_we_i,
        reg_we
    );
    assign reg_we_o = visible_inst_valid && reg_we;

    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_dnxt = reg_waddr_i;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr;
    gnrl_dffl_dmux #(`REG_ADDR_WIDTH) reg_waddr_ff (
        clk,
        payload_update_en,
        reg_waddr_dnxt,
        reg_waddr
    );
    assign reg_waddr_o = reg_waddr;

    // 传递寄存器地址而非数据
    wire [`REG_ADDR_WIDTH-1:0] reg1_raddr;
    wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_dnxt = reg1_raddr_i;
    gnrl_dffl_dmux #(`REG_ADDR_WIDTH) reg1_raddr_ff (
        clk,
        payload_update_en,
        reg1_raddr_dnxt,
        reg1_raddr
    );
    assign reg1_raddr_o = reg1_raddr;

    wire [`REG_ADDR_WIDTH-1:0] reg2_raddr;
    wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_dnxt = reg2_raddr_i;
    gnrl_dffl_dmux #(`REG_ADDR_WIDTH) reg2_raddr_ff (
        clk,
        payload_update_en,
        reg2_raddr_dnxt,
        reg2_raddr
    );
    assign reg2_raddr_o = reg2_raddr;

    wire csr_we;
    gnrl_dffl #(1) csr_we_ff (
        clk,
        payload_update_en,
        csr_we_i,
        csr_we
    );
    assign csr_we_o = visible_inst_valid && csr_we;

    // 译码信息总线传递下游只在同一个有效时刻使用这些
    // 数据项字段，所以它们共享 payload_update_en 的 CE在 Xilinx 综合时显式保留
    // FDRE 的 R=0，防止常量零译码位被重写为异步 R 输入；后者会把
    // 指令 FIFO 的主数据路径放到更严格的 Setup_fdre_C_R 约束上这是同一拍
    // 的寄存器实现选择，不增加流水级，也不依赖任何 P5 配置
    wire [`DECINFO_WIDTH-1:0] dec_info_bus_dnxt = dec_info_bus_i;
    wire [`DECINFO_WIDTH-1:0] dec_info_bus;
`ifdef SYNTHESIS
    for (genvar dec_info_bit = 0;
         dec_info_bit < `DECINFO_WIDTH;
         dec_info_bit = dec_info_bit + 1) begin : gen_dec_info_force_d
        // RV32 译码器永久清除 RV64 专用 WORD/ZEXT32 数据项位已知常量不实例化触发器，
        // 否则 Vivado 会先创建再立即删除它们
        if (!ENABLE_RV64 &&
            ((dec_info_bit == `DECINFO_ALU_WORD) ||
             (dec_info_bit == `DECINFO_ALU_ZEXT32))) begin : gen_rv32_const
            assign dec_info_bus[dec_info_bit] = 1'b0;
        end else begin : gen_payload_ff
            FDRE #(
                .INIT(1'b0)
            ) dec_info_bus_ff (
                .C (clk),
                .CE(payload_update_en),
                .D (dec_info_bus_dnxt[dec_info_bit]),
                .R (1'b0),
                .Q (dec_info_bus[dec_info_bit])
            );
        end
    end
`else
    // 仿真模型保持通用寄存器；FPGA 的硬件实现在上面显式选定
    gnrl_dffl #(`DECINFO_WIDTH) dec_info_bus_ff (
        clk,
        payload_update_en,
        dec_info_bus_dnxt,
        dec_info_bus
    );
`endif
    assign dec_info_bus_o = dec_info_bus;

    // 立即数传递
    wire [`REG_DATA_WIDTH-1:0] dec_imm;
    generate
        if (PIPELINE_STAGES == 5) begin : gen_p5_dec_imm_pingpong
            // ID 保持决定包含较晚写回归属检查将该组合锥保留在一枚本地选择器，
            // 而不驱动每个立即数位的置位/复位或数据引脚停顿时可覆盖未活动数据组；更新沿在其中捕获新立即数并原子选择它
            reg dec_imm_bank_sel_q;
            reg [`REG_DATA_WIDTH-1:0] dec_imm_bank0_q;
            reg [`REG_DATA_WIDTH-1:0] dec_imm_bank1_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    dec_imm_bank_sel_q <= 1'b0;
                end else if (payload_update_en) begin
                    dec_imm_bank_sel_q <= #1 ~dec_imm_bank_sel_q;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    dec_imm_bank0_q <= {`REG_DATA_WIDTH{1'b0}};
                    dec_imm_bank1_q <= {`REG_DATA_WIDTH{1'b0}};
                end else if (dec_imm_bank_sel_q) begin
                    dec_imm_bank0_q <= #1 dec_imm_i;
                end else begin
                    dec_imm_bank1_q <= #1 dec_imm_i;
                end
            end

            assign dec_imm =
                dec_imm_bank_sel_q ? dec_imm_bank1_q : dec_imm_bank0_q;
        end else begin : gen_standard_dec_imm
            wire [`REG_DATA_WIDTH-1:0] dec_imm_dnxt = dec_imm_i;
            gnrl_dffl_dmux #(`REG_DATA_WIDTH) dec_imm_ff (
                clk,
                payload_update_en,
                dec_imm_dnxt,
                dec_imm
            );
        end
    endgenerate
    assign dec_imm_o = dec_imm;

    // 预测分支信号传递
    wire is_pred_branch;
    gnrl_dffl_dmux #(1) is_pred_branch_ff (
        clk,
        payload_update_en,
        is_pred_branch_i,
        is_pred_branch
    );
    assign is_pred_branch_o = visible_inst_valid && is_pred_branch;

    wire is_pred_jalr;
    gnrl_dffl #(1) is_pred_jalr_ff (
        clk,
        payload_update_en,
        is_pred_jalr_i,
        is_pred_jalr
    );
    assign is_pred_jalr_o = visible_inst_valid && is_pred_jalr;

    wire [`INST_ADDR_WIDTH-1:0] pred_target_dnxt = pred_target_i;
    wire [`INST_ADDR_WIDTH-1:0] pred_target;
    gnrl_dffl_dmux #(`INST_ADDR_WIDTH) pred_target_ff (
        clk,
        payload_update_en,
        pred_target_dnxt,
        pred_target
    );
    assign pred_target_o = pred_target;

    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_meta
            wire pred_taken;
            gnrl_dffl_dmux #(1) pred_taken_ff (
                clk,
                payload_update_en,
                pred_taken_i,
                pred_taken
            );
            assign pred_taken_o = visible_inst_valid && pred_taken;

            wire [BPU_GHR_BITS-1:0] pred_ghr_dnxt = pred_ghr_i;
            wire [BPU_GHR_BITS-1:0] pred_ghr;
            gnrl_dffl_dmux #(BPU_GHR_BITS) pred_ghr_ff (
                clk,
                payload_update_en,
                pred_ghr_dnxt,
                pred_ghr
            );
            assign pred_ghr_o = pred_ghr;
        end else begin : gen_no_enhanced_meta
            assign pred_taken_o = 1'b0;
            assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate

    // 指令有效信号传递
    wire inst_valid_dnxt = payload_update_en ? inst_valid_i : 1'b0;
    gnrl_dfflr_dmux #(1) inst_valid_ff (
        clk,
        rst_n,
        valid_update_en,
        inst_valid_dnxt,
        inst_valid
    );
    assign inst_valid_o = visible_inst_valid;

    // 非法指令信号传递
    wire illegal_inst;
    gnrl_dffl_dmux #(1) illegal_inst_ff (
        clk,
        payload_update_en,
        illegal_inst_i,
        illegal_inst
    );
    assign illegal_inst_o = visible_inst_valid && illegal_inst;

    // 指令内容传递
    wire [`INST_DATA_WIDTH-1:0] inst_dnxt = inst_i;
    wire [`INST_DATA_WIDTH-1:0] inst;
    gnrl_dffl_dmux #(`INST_DATA_WIDTH) inst_ff (
        clk,
        payload_update_en,
        inst_dnxt,
        inst
    );
    assign inst_o = inst;

    // 传递rs1_re
    wire rs1_re_q;
    gnrl_dffl_dmux #(1) rs1_re_ff (
        clk,
        payload_update_en,
        rs1_re,
        rs1_re_q
    );
    assign rs1_re_o = visible_inst_valid && rs1_re_q;

    // 传递rs2_re
    wire rs2_re_q;
    gnrl_dffl_dmux #(1) rs2_re_ff (
        clk,
        payload_update_en,
        rs2_re,
        rs2_re_q
    );
    assign rs2_re_o = visible_inst_valid && rs2_re_q;

    // ex_info_bus流水传递
    wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_dnxt = ex_info_bus_i;
    wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_q;
    gnrl_dffl_dmux #(`EX_INFO_BUS_WIDTH) ex_info_bus_ff (
        clk,
        payload_update_en,
        ex_info_bus_dnxt,
        ex_info_bus_q
    );
    assign ex_info_bus_o = ex_info_bus_q;

endmodule
