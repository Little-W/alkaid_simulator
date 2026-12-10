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

// ID/EX 级间打拍寄存器模块（供 5 级流水线使用）
// 功能：锁存译码后的控制字、立即数、寄存器编号及分支预测元数据，支持停顿保持与单拍延迟冲刷屏蔽。
//       本模块仅使用标准可综合 RTL 寄存器（不含厂商原语与仿真延时），并按参数隔离 RV64/C/增强 BPU 字段。
module idu_id_pipe #(
    parameter int PIPELINE_STAGES     = 5,    // 流水线级数
    parameter bit ENABLE_RV64         = 1'b0, // 使能 RV64
    parameter bit ENABLE_C            = 1'b0, // 使能 RVC 压缩指令
    parameter bit ENABLE_BPU_ENHANCED = 1'b0, // 使能增强分支预测器元数据
    parameter int BPU_GHR_BITS        = 2     // 增强分支预测器全局历史位宽
) (
    input  wire                          clk,
    input  wire                          rst_n,

    // 来自译码器与保留栈的输入载荷
    input  wire [`INST_ADDR_WIDTH-1:0]   inst_addr_i,      // 指令地址
    input  wire                          inst_len_2_i,     // 压缩指令标志
    input  wire                          reg_we_i,         // 写通用寄存器使能
    input  wire [`REG_ADDR_WIDTH-1:0]    reg_waddr_i,      // 写通用寄存器地址
    input  wire [`REG_ADDR_WIDTH-1:0]    reg1_raddr_i,     // rs1 地址
    input  wire [`REG_ADDR_WIDTH-1:0]    reg2_raddr_i,     // rs2 地址
    input  wire                          csr_we_i,         // 写 CSR 使能
    input  wire [`DECINFO_WIDTH-1:0]     dec_info_bus_i,   // 译码控制信息总线
    input  wire [`REG_DATA_WIDTH-1:0]    dec_imm_i,        // 立即数
    input  wire                          pred_taken_i,     // 预测跳转标志
    input  wire                          is_pred_branch_i, // 预测条件分支标志
    input  wire                          is_pred_jalr_i,   // 预测 JALR 标志
    input  wire [`INST_ADDR_WIDTH-1:0]   pred_target_i,    // 预测目标地址
    input  wire [BPU_GHR_BITS-1:0]       pred_ghr_i,       // 预测全局历史快照
    input  wire                          inst_valid_i,     // 指令有效输入
    input  wire                          illegal_inst_i,   // 非法指令输入
    input  wire [`INST_DATA_WIDTH-1:0]   inst_i,           // 指令码输入
    input  wire                          rs1_re,           // rs1 读使能
    input  wire                          rs2_re,           // rs2 读使能
    input  wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_i,    // 执行单元类型

    // 来自控制单元的停顿与冲刷总线
    input  wire [`CU_BUS_WIDTH-1:0]      stall_flag_i,

    // 输出到执行/发射级的打拍结果
    output wire [`INST_ADDR_WIDTH-1:0]   inst_addr_o,      // 指令地址
    output wire                          inst_len_2_o,     // 压缩指令标志
    output wire                          reg_we_o,         // 写通用寄存器使能
    output wire [`REG_ADDR_WIDTH-1:0]    reg_waddr_o,      // 写通用寄存器地址
    output wire [`REG_ADDR_WIDTH-1:0]    reg1_raddr_o,     // rs1 地址
    output wire [`REG_ADDR_WIDTH-1:0]    reg2_raddr_o,     // rs2 地址
    output wire                          csr_we_o,         // 写 CSR 使能
    output wire [`REG_DATA_WIDTH-1:0]    dec_imm_o,        // 立即数
    output wire [`DECINFO_WIDTH-1:0]     dec_info_bus_o,   // 译码控制信息总线
    output wire                          pred_taken_o,     // 预测跳转标志
    output wire                          is_pred_branch_o, // 预测条件分支标志
    output wire                          is_pred_jalr_o,   // 预测 JALR 标志
    output wire [`INST_ADDR_WIDTH-1:0]   pred_target_o,    // 预测目标地址
    output wire [BPU_GHR_BITS-1:0]       pred_ghr_o,       // 预测全局历史快照
    output wire                          inst_valid_o,     // 指令有效输出
    output wire                          illegal_inst_o,   // 非法指令输出
    output wire [`INST_DATA_WIDTH-1:0]   inst_o,           // 指令码输出
    output wire                          rs1_re_o,         // rs1 读使能输出
    output wire                          rs2_re_o,         // rs2 读使能输出
    output wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_o     // 执行单元类型输出
);

    // 停顿与单拍延迟冲刷控制
    logic flush_en;
    logic stall_en;
    logic payload_update_en;
    logic flush_pending;
    logic valid_update_en;
    logic inst_valid;
    logic visible_inst_valid;

    assign flush_en           = stall_flag_i[`CU_FLUSH];
    assign stall_en           = stall_flag_i[`CU_STALL_ID];
    assign payload_update_en  = ~stall_en;
    assign valid_update_en    = payload_update_en | flush_pending;
    assign visible_inst_valid = inst_valid && !flush_pending;

    gnrl_dff #(1) flush_pending_ff (
        .clk  (clk),
        .rst_n(rst_n),
        .dnxt (flush_en),
        .qout (flush_pending)
    );

    // 指令地址打拍寄存器
    logic [`INST_ADDR_WIDTH-1:0] inst_addr_q;
    gnrl_dffl_dmux #(`INST_ADDR_WIDTH) inst_addr_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (inst_addr_i),
        .qout (inst_addr_q)
    );
    assign inst_addr_o = inst_addr_q;

    // 压缩指令长度标志（未启用 C 扩展时恒零）
    generate
        if (ENABLE_C) begin : gen_c_inst_len_2
            logic inst_len_2_q;
            gnrl_dffl #(1) inst_len_2_ff (
                .clk  (clk),
                .lden (payload_update_en),
                .dnxt (inst_len_2_i),
                .qout (inst_len_2_q)
            );
            assign inst_len_2_o = inst_len_2_q;
        end else begin : gen_no_c_inst_len_2
            assign inst_len_2_o = 1'b0;
        end
    endgenerate

    // 通用寄存器写使能与读写地址打拍
    logic                       reg_we_q;
    logic [`REG_ADDR_WIDTH-1:0] reg_waddr_q;
    logic [`REG_ADDR_WIDTH-1:0] reg1_raddr_q;
    logic [`REG_ADDR_WIDTH-1:0] reg2_raddr_q;

    gnrl_dffl_dmux #(1) reg_we_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (reg_we_i),
        .qout (reg_we_q)
    );
    assign reg_we_o = visible_inst_valid && reg_we_q;

    gnrl_dffl_dmux #(`REG_ADDR_WIDTH) reg_waddr_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (reg_waddr_i),
        .qout (reg_waddr_q)
    );
    assign reg_waddr_o = reg_waddr_q;

    gnrl_dffl_dmux #(`REG_ADDR_WIDTH) reg1_raddr_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (reg1_raddr_i),
        .qout (reg1_raddr_q)
    );
    assign reg1_raddr_o = reg1_raddr_q;

    gnrl_dffl_dmux #(`REG_ADDR_WIDTH) reg2_raddr_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (reg2_raddr_i),
        .qout (reg2_raddr_q)
    );
    assign reg2_raddr_o = reg2_raddr_q;

    // CSR 写使能打拍
    logic csr_we_q;
    gnrl_dffl #(1) csr_we_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (csr_we_i),
        .qout (csr_we_q)
    );
    assign csr_we_o = visible_inst_valid && csr_we_q;

    // 译码信息总线打拍：使用标准无复位触发器，RV32 模式下将 RV64 专属位恒置为零
    logic [`DECINFO_WIDTH-1:0] dec_info_bus_q;
    generate
        for (genvar dec_info_bit = 0;
             dec_info_bit < `DECINFO_WIDTH;
             dec_info_bit = dec_info_bit + 1) begin : gen_dec_info_ff
            if (!ENABLE_RV64 &&
                ((dec_info_bit == `DECINFO_ALU_WORD) ||
                 (dec_info_bit == `DECINFO_ALU_ZEXT32))) begin : gen_rv32_const
                assign dec_info_bus_q[dec_info_bit] = 1'b0;
            end else begin : gen_payload_ff
                logic bit_q;
                always_ff @(posedge clk) begin
                    if (payload_update_en) begin
                        bit_q <= dec_info_bus_i[dec_info_bit];
                    end
                end
                assign dec_info_bus_q[dec_info_bit] = bit_q;
            end
        end
    endgenerate
    assign dec_info_bus_o = dec_info_bus_q;

    // 立即数打拍：5 级流水采用双 Bank 乒乓结构降低停顿信号扇出，其余配置采用单级打拍
    logic [`REG_DATA_WIDTH-1:0] dec_imm_q;
    generate
        if (PIPELINE_STAGES == 5) begin : gen_p5_dec_imm_pingpong
            logic                       dec_imm_bank_sel_q;
            logic [`REG_DATA_WIDTH-1:0] dec_imm_bank0_q;
            logic [`REG_DATA_WIDTH-1:0] dec_imm_bank1_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    dec_imm_bank_sel_q <= 1'b0;
                end else if (payload_update_en) begin
                    dec_imm_bank_sel_q <= ~dec_imm_bank_sel_q;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    dec_imm_bank0_q <= {`REG_DATA_WIDTH{1'b0}};
                    dec_imm_bank1_q <= {`REG_DATA_WIDTH{1'b0}};
                end else if (dec_imm_bank_sel_q) begin
                    dec_imm_bank0_q <= dec_imm_i;
                end else begin
                    dec_imm_bank1_q <= dec_imm_i;
                end
            end

            assign dec_imm_q = dec_imm_bank_sel_q ? dec_imm_bank1_q : dec_imm_bank0_q;
        end else begin : gen_standard_dec_imm
            gnrl_dffl_dmux #(`REG_DATA_WIDTH) dec_imm_ff (
                .clk  (clk),
                .lden (payload_update_en),
                .dnxt (dec_imm_i),
                .qout (dec_imm_q)
            );
        end
    endgenerate
    assign dec_imm_o = dec_imm_q;

    // 分支预测元数据打拍
    logic                        is_pred_branch_q;
    logic                        is_pred_jalr_q;
    logic [`INST_ADDR_WIDTH-1:0] pred_target_q;

    gnrl_dffl_dmux #(1) is_pred_branch_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (is_pred_branch_i),
        .qout (is_pred_branch_q)
    );
    assign is_pred_branch_o = visible_inst_valid && is_pred_branch_q;

    gnrl_dffl #(1) is_pred_jalr_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (is_pred_jalr_i),
        .qout (is_pred_jalr_q)
    );
    assign is_pred_jalr_o = visible_inst_valid && is_pred_jalr_q;

    gnrl_dffl_dmux #(`INST_ADDR_WIDTH) pred_target_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (pred_target_i),
        .qout (pred_target_q)
    );
    assign pred_target_o = pred_target_q;

    // 增强分支预测器专用元数据打拍
    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_meta
            logic                    pred_taken_q;
            logic [BPU_GHR_BITS-1:0] pred_ghr_q;

            gnrl_dffl_dmux #(1) pred_taken_ff (
                .clk  (clk),
                .lden (payload_update_en),
                .dnxt (pred_taken_i),
                .qout (pred_taken_q)
            );
            assign pred_taken_o = visible_inst_valid && pred_taken_q;

            gnrl_dffl_dmux #(BPU_GHR_BITS) pred_ghr_ff (
                .clk  (clk),
                .lden (payload_update_en),
                .dnxt (pred_ghr_i),
                .qout (pred_ghr_q)
            );
            assign pred_ghr_o = pred_ghr_q;
        end else begin : gen_no_enhanced_meta
            assign pred_taken_o = 1'b0;
            assign pred_ghr_o   = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate

    // 指令有效位、非法标志、原始指令码、源寄存器读使能与执行单元类别打拍
    logic                          inst_valid_dnxt;
    logic                          illegal_inst_q;
    logic [`INST_DATA_WIDTH-1:0]   inst_q;
    logic                          rs1_re_q;
    logic                          rs2_re_q;
    logic [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_q;

    assign inst_valid_dnxt = payload_update_en ? inst_valid_i : 1'b0;
    gnrl_dfflr_dmux #(1) inst_valid_ff (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (valid_update_en),
        .dnxt (inst_valid_dnxt),
        .qout (inst_valid)
    );
    assign inst_valid_o = visible_inst_valid;

    gnrl_dffl_dmux #(1) illegal_inst_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (illegal_inst_i),
        .qout (illegal_inst_q)
    );
    assign illegal_inst_o = visible_inst_valid && illegal_inst_q;

    gnrl_dffl_dmux #(`INST_DATA_WIDTH) inst_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (inst_i),
        .qout (inst_q)
    );
    assign inst_o = inst_q;

    gnrl_dffl_dmux #(1) rs1_re_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (rs1_re),
        .qout (rs1_re_q)
    );
    assign rs1_re_o = visible_inst_valid && rs1_re_q;

    gnrl_dffl_dmux #(1) rs2_re_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (rs2_re),
        .qout (rs2_re_q)
    );
    assign rs2_re_o = visible_inst_valid && rs2_re_q;

    gnrl_dffl_dmux #(`EX_INFO_BUS_WIDTH) ex_info_bus_ff (
        .clk  (clk),
        .lden (payload_update_en),
        .dnxt (ex_info_bus_i),
        .qout (ex_info_bus_q)
    );
    assign ex_info_bus_o = ex_info_bus_q;

endmodule
