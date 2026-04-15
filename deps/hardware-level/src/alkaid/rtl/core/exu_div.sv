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

// 除法控制单元 - 管理一个除法器实例和一个等待缓冲
module exu_div (
    input wire clk,
    input wire rst_n,
    input wire wb_ready,

    // 指令和操作数输入
    input wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire [ `REG_DATA_WIDTH-1:0] reg1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] reg2_rdata_i,
    // 旁路输入和选择信号
    input wire [ `REG_DATA_WIDTH-1:0] alu_result_bypass_i,
    input wire                        div_pass_op1_i,
    input wire                        div_pass_op2_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 译码输入
    input wire req_div_i,
    input wire div_op_div_i,
    input wire div_op_divu_i,
    input wire div_op_rem_i,
    input wire div_op_remu_i,
    input wire div_op_word_i,

    // 中断信号
    input wire int_assert_i,

    // 控制输出
    output wire div_stall_flag_o,

    // 寄存器写回接口
    output wire [ `REG_DATA_WIDTH-1:0] reg_wdata_o,
    output wire                        reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o
);

    // 保存除法指令写回信息
    wire [`REG_ADDR_WIDTH-1:0] saved_div_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] saved_div_commit_id;

    wire [3:0] div_op_mux;
    wire div_word_mux;
    wire ctrl_ready;
    wire div_start;

    wire [`REG_DATA_WIDTH-1:0] div_dividend;
    wire [`REG_DATA_WIDTH-1:0] div_divisor;

    // 除法器输出信号
    wire [`REG_DATA_WIDTH-1:0] div_result;
    wire div_busy;
    wire div_valid;

    // 直接使用输入的总除法信号
    wire is_div_op = req_div_i && !int_assert_i;

    wire div_result_pending = div_valid;
    wire div_available = !div_busy && !div_result_pending;
    wire div_wb_accept = div_valid && wb_ready;

    // Buffer寄存器定义
    reg [`REG_ADDR_WIDTH-1:0] waddr_buffer;
    reg [`REG_DATA_WIDTH-1:0] dividend_buffer;
    reg [`REG_DATA_WIDTH-1:0] divisor_buffer;
    reg [`COMMIT_ID_WIDTH-1:0] commit_id_buffer;
    reg [3:0] div_op_buffer;  // 4位：div_op_remu_i, div_op_rem_i, div_op_divu_i, div_op_div_i
    reg div_word_buffer;
    reg buffer_req_valid;

    // Buffer数据选择
    wire use_buffer = buffer_req_valid;
    // 旁路mux
    wire [`REG_DATA_WIDTH-1:0] reg1_rdata_pre_mux = use_buffer ? dividend_buffer : reg1_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] reg2_rdata_pre_mux = use_buffer ? divisor_buffer : reg2_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] reg1_rdata_mux =
        div_pass_op1_i ? alu_result_bypass_i : reg1_rdata_pre_mux;
    wire [`REG_DATA_WIDTH-1:0] reg2_rdata_mux =
        div_pass_op2_i ? alu_result_bypass_i : reg2_rdata_pre_mux;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_mux = use_buffer ? waddr_buffer : reg_waddr_i;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_mux = use_buffer ? commit_id_buffer : commit_id_i;
    wire [3:0] div_op_mux_data =
        use_buffer
            ? div_op_buffer
            : {div_op_remu_i, div_op_rem_i, div_op_divu_i, div_op_div_i};
    wire div_word_mux_data = use_buffer ? div_word_buffer : div_op_word_i;

    assign div_op_mux = div_op_mux_data;
    assign div_word_mux = div_word_mux_data;
    assign div_dividend = reg1_rdata_mux;
    assign div_divisor  = reg2_rdata_mux;

    // 保存除法器写回地址和commit_id
    gnrl_dfflr #(
        .DW(`REG_ADDR_WIDTH)
    ) saved_div_waddr_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (div_start),
        .dnxt (reg_waddr_mux),
        .qout (saved_div_waddr)
    );

    gnrl_dfflr #(
        .DW(`COMMIT_ID_WIDTH)
    ) saved_div_commit_id_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (div_start),
        .dnxt (commit_id_mux),
        .qout (saved_div_commit_id)
    );

    // Buffer写入条件
    wire buffer_write_en = is_div_op && !div_available && !div_wb_accept && !buffer_req_valid;

    always @(posedge clk) begin
        if (!rst_n) begin
            buffer_req_valid <= 1'b0;
            waddr_buffer     <= {`REG_ADDR_WIDTH{1'b0}};
            dividend_buffer  <= {`REG_DATA_WIDTH{1'b0}};
            divisor_buffer   <= {`REG_DATA_WIDTH{1'b0}};
            commit_id_buffer <= {`COMMIT_ID_WIDTH{1'b0}};
            div_op_buffer    <= 4'b0;
            div_word_buffer  <= 1'b0;
        end else if (buffer_write_en) begin
            buffer_req_valid <= 1'b1;
            waddr_buffer     <= reg_waddr_i;
            // buffer写入时使用mux数据
            dividend_buffer  <= reg1_rdata_mux;
            divisor_buffer   <= reg2_rdata_mux;
            commit_id_buffer <= commit_id_i;
            div_op_buffer    <= {div_op_remu_i, div_op_rem_i, div_op_divu_i, div_op_div_i};
            div_word_buffer  <= div_op_word_i;
        end else if (div_start) begin
            buffer_req_valid <= 1'b0;
        end
    end

    // 流水线保持控制逻辑
    assign div_stall_flag_o = buffer_req_valid & is_div_op;
    assign ctrl_ready        = wb_ready || !div_valid;

    // 启动条件：空闲时直接启动；结果刚被写回确认时也允许无气泡接续启动
    assign div_start = (is_div_op || buffer_req_valid) && (div_available || div_wb_accept);

    // 结果写回数据和地址选择逻辑
    assign reg_wdata_o = div_valid ? div_result : {`REG_DATA_WIDTH{1'b0}};
    assign reg_waddr_o = div_valid ? saved_div_waddr : {`REG_ADDR_WIDTH{1'b0}};
    assign commit_id_o = div_valid ? saved_div_commit_id : {`COMMIT_ID_WIDTH{1'b0}};

    // 结果写回使能控制逻辑
    assign reg_we_o = div_valid;

    div u_div (
        .clk         (clk),
        .rst_n       (rst_n),
        .dividend_i  (div_dividend),
        .divisor_i   (div_divisor),
        .start_i     (div_start),
        .ctrl_ready_i(ctrl_ready),
        .op_i        (div_op_mux),
        .word_i      (div_word_mux),
        .result_o    (div_result),
        .busy_o      (div_busy),
        .valid_o     (div_valid)
    );

endmodule
