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
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FITCM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// 指令获取模块(顶层)
module ifu (

    input wire clk,
    input wire rst_n,

    // 来自控制模块
    input wire                        jump_flag_i,  // 跳转标志
    input wire [`INST_ADDR_WIDTH-1:0] jump_addr_i,  // 跳转地址
    input wire                        fast_redirect_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_addr_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_next_addr_i,
    input wire [   `CU_BUS_WIDTH-1:0] stall_flag_i, // 流水线暂停标志
    input wire                        bp_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_target_i,
    input wire [`BP_KIND_WIDTH-1:0]   bp_update_kind_i,
    input wire                        bp_update_taken_i,
    input wire                        bp_update_static_taken_i,
    input wire                        bp_update_backward_i,
    input wire                        jalr_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_i,

    // 输出到ID阶段的信息
    output wire [`INST_DATA_WIDTH-1:0] inst_o,             // 指令内容
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,        // 指令地址
    output wire                        inst_len_2_o,
	    output wire [`INST_DATA_WIDTH-1:0] inst1_o,
	    output wire [`INST_ADDR_WIDTH-1:0] inst1_addr_o,
	    output wire                        inst1_valid_o,
	    output wire                        inst1_is_pred_branch_o,
	    output wire                        inst1_is_pred_jalr_o,
	    output wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_o,
	    output wire                        read_resp_error_o,  // AXI读响应错误信号
    output wire                        is_pred_branch_o,   // 添加预测分支指令标志输出
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire                        inst_valid_o,       // 添加指令有效信号输出

    // AXI-Lite接口
    // AXI读地址通道
    output wire [`INST_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                 2:0] M_AXI_ARPROT,
    output wire                        M_AXI_ARVALID,
    input  wire                        M_AXI_ARREADY,
    // AXI读数据通道
    input  wire [`BUS_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                 1:0] M_AXI_RRESP,
    input  wire                        M_AXI_RVALID,
    output wire                        M_AXI_RREADY
);
    // 内部信号定义
    wire [`INST_ADDR_WIDTH-1:0] pc;  // 内部PC信号
    wire [`INST_DATA_WIDTH-1:0] inst_data;  // 从AXI读取的指令数据
    wire [`INST_ADDR_WIDTH-1:0] inst_addr;  // 从AXI读取的指令地址
    wire [`INST_DATA_WIDTH-1:0] inst1_data;
    wire [`INST_ADDR_WIDTH-1:0] inst1_addr;
    wire inst1_valid;
    wire inst_valid;  // 指令有效信号
    wire [`INST_DATA_WIDTH-1:0] pred_inst_data;
    wire [`INST_ADDR_WIDTH-1:0] pred_inst_addr;
    wire                        pred_inst_len_2;
    wire                        pred_inst_valid;
    wire [`INST_DATA_WIDTH-1:0] pred_inst1_data;
    wire [`INST_ADDR_WIDTH-1:0] pred_inst1_addr;
    wire                        pred_inst1_valid;
    wire                        c_stream_fetch_stall;

    // 分支预测相关信号
	    wire branch_taken;  // 分支预测结果：是否跳转
	    wire [`INST_ADDR_WIDTH-1:0] branch_addr;  // 预测的分支目标地址
	    wire lane0_branch_taken;
	    wire [`INST_ADDR_WIDTH-1:0] lane0_branch_addr;
	    wire lane1_branch_taken;
	    wire [`INST_ADDR_WIDTH-1:0] lane1_branch_addr;
	    wire is_pred_branch;  // 当前指令是否为预测分支指令
	    wire is_pred_branch_r;  // 预测分支信号寄存后
	    wire is_pred_jalr;
	    wire is_pred_jalr_r;
	    wire [`INST_ADDR_WIDTH-1:0] pred_target;
	    wire [`INST_ADDR_WIDTH-1:0] pred_target_r;
	    wire inst1_is_pred_branch;
	    wire inst1_is_pred_branch_r;
	    wire inst1_is_pred_jalr;
	    wire inst1_is_pred_jalr_r;
	    wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target;
	    wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_r;

	    wire lane1_predict_valid =
	        pred_inst1_valid && !lane0_branch_taken && !is_pred_jalr;
	    assign branch_taken = lane0_branch_taken | lane1_branch_taken;
	    assign branch_addr = lane0_branch_taken ? lane0_branch_addr : lane1_branch_addr;

	    // 合并跳转信号和地址
	    wire jump_flag = jump_flag_i | branch_taken;  // 跳转标志
	    wire [`INST_ADDR_WIDTH-1:0] jump_addr = jump_flag_i ? jump_addr_i : branch_addr;  // 跳转地址

    wire pc_misaligned;  // PC非对齐信号

    wire axi_pc_stall;
    wire stall_if = stall_flag_i[`CU_STALL_IF];  // IF阶段暂停信号
    wire flush_flag = stall_flag_i[`CU_FLUSH];  // 冲刷信号
    wire stall_fetch = stall_if | pc_misaligned | c_stream_fetch_stall;
    wire stall_predict = stall_if | pc_misaligned;
    wire stall_pc = stall_fetch || axi_pc_stall;  // PC暂停信号
    wire fast_redirect_fire;
    reg redirect_pending;
    reg [`INST_ADDR_WIDTH-1:0] redirect_target_q;
    wire redirect_target_match =
        pred_inst_valid && (pred_inst_addr == redirect_target_q);
    wire redirect_squash = redirect_pending && !redirect_target_match;
    wire pipe_inst_valid = pred_inst_valid && !redirect_squash;
    wire pipe_inst1_valid = pred_inst1_valid && !redirect_squash;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            redirect_pending <= 1'b0;
            redirect_target_q <= {`INST_ADDR_WIDTH{1'b0}};
        end else if (jump_flag_i) begin
            redirect_pending <= 1'b1;
            redirect_target_q <= jump_addr_i;
        end else if (!stall_if && redirect_target_match) begin
            redirect_pending <= 1'b0;
        end
    end
	    // 实例化静态分支预测单元
	    sbpu u_sbpu (
        .clk             (clk),
        .rst_n           (rst_n),
        .inst_i          (pred_inst_data),      // 指令内容
        .inst_valid_i    (pred_inst_valid),     // 指令有效信号
        .inst_len_2_i    (pred_inst_len_2),
        .pc_i            (pred_inst_addr),      // 指令地址
        .any_stall_i     (stall_predict),  // 流水线暂停信号
        .bp_update_valid_i(bp_update_valid_i),
        .bp_update_pc_i   (bp_update_pc_i),
        .bp_update_target_i(bp_update_target_i),
        .bp_update_kind_i (bp_update_kind_i),
        .bp_update_taken_i(bp_update_taken_i),
        .bp_update_static_taken_i(bp_update_static_taken_i),
        .bp_update_backward_i(bp_update_backward_i),
        .jalr_update_valid_i(jalr_update_valid_i),
        .jalr_update_pc_i   (jalr_update_pc_i),
        .jalr_update_target_i(jalr_update_target_i),
	        .branch_taken_o  (lane0_branch_taken),   // 预测是否为分支
	        .branch_addr_o   (lane0_branch_addr),    // 预测的分支地址
	        .is_pred_branch_o(is_pred_branch), // 当前指令是否为预测分支
	        .is_pred_jalr_o  (is_pred_jalr),
	        .pred_target_o   (pred_target)
	    );

	    sbpu u_sbpu_lane1 (
	        .clk             (clk),
	        .rst_n           (rst_n),
	        .inst_i          (pred_inst1_data),
	        .inst_valid_i    (lane1_predict_valid),
	        .inst_len_2_i    (1'b0),
	        .pc_i            (pred_inst1_addr),
	        .any_stall_i     (stall_predict),
	        .bp_update_valid_i(bp_update_valid_i),
	        .bp_update_pc_i   (bp_update_pc_i),
	        .bp_update_target_i(bp_update_target_i),
	        .bp_update_kind_i (bp_update_kind_i),
	        .bp_update_taken_i(bp_update_taken_i),
	        .bp_update_static_taken_i(bp_update_static_taken_i),
	        .bp_update_backward_i(bp_update_backward_i),
	        .jalr_update_valid_i(jalr_update_valid_i),
	        .jalr_update_pc_i   (jalr_update_pc_i),
	        .jalr_update_target_i(jalr_update_target_i),
	        .branch_taken_o  (lane1_branch_taken),
	        .branch_addr_o   (lane1_branch_addr),
	        .is_pred_branch_o(inst1_is_pred_branch),
	        .is_pred_jalr_o  (inst1_is_pred_jalr),
	        .pred_target_o   (inst1_pred_target)
	    );

    // 实例化IFetch模块，现不再包含ifu_pipe功能
    ifu_ifetch u_ifu_ifetch (
        .clk            (clk),
        .rst_n          (rst_n),
        .jump_flag_i    (jump_flag),      // 使用合并后的跳转标志
        .jump_addr_i    (jump_addr),      // 使用合并后的跳转地址
        .fast_redirect_fire_i(fast_redirect_fire),
        .fast_redirect_next_addr_i(fast_redirect_next_addr_i),
        .stall_pc_i     (stall_pc),
        .axi_arready_i  (M_AXI_ARREADY),  // 连接AXI读地址通道准备好信号
        .pc_o           (pc),             // PC输出
        .pc_misaligned_o(pc_misaligned)   // 连接PC非对齐信号
    );

    // 实例化ifu_pipe模块
    ifu_pipe u_ifu_pipe (
        .clk             (clk),
        .rst_n           (rst_n),
        .inst_i          (pred_inst_data),    // 使用解压后的指令流
        .inst_addr_i     (pred_inst_addr),
        .inst_len_2_i    (pred_inst_len_2),
        .inst1_i         (pred_inst1_data),
        .inst1_addr_i    (pred_inst1_addr),
	        .inst1_valid_i   (pipe_inst1_valid && !lane0_branch_taken && !is_pred_jalr),
	        .is_pred_branch_i(is_pred_branch),    // 连接预测分支信号
	        .is_pred_jalr_i  (is_pred_jalr),
	        .pred_target_i   (pred_target),
	        .inst1_is_pred_branch_i(inst1_is_pred_branch),
	        .inst1_is_pred_jalr_i  (inst1_is_pred_jalr),
	        .inst1_pred_target_i   (inst1_pred_target),
        .flush_flag_i    (flush_flag),
        .inst_valid_i    (pipe_inst_valid),    // stream输出的有效信号
        .stall_i         (stall_if),          // 连接IF阶段暂停信号
        .inst_o          (inst_o),            // 指令输出
        .inst_addr_o     (inst_addr_o),       // 指令地址输出
        .inst_len_2_o    (inst_len_2_o),
        .inst1_o         (inst1_o),
        .inst1_addr_o    (inst1_addr_o),
	        .inst1_valid_o   (inst1_valid_o),
	        .is_pred_branch_o(is_pred_branch_r),  // 连接预测分支信号输出
	        .is_pred_jalr_o  (is_pred_jalr_r),
	        .pred_target_o   (pred_target_r),
	        .inst1_is_pred_branch_o(inst1_is_pred_branch_r),
	        .inst1_is_pred_jalr_o  (inst1_is_pred_jalr_r),
	        .inst1_pred_target_o   (inst1_pred_target_r),
	        .inst_valid_o    (inst_valid_o)       // 连接指令有效信号输出
    );

    generate
        if (`HAS_C) begin : gen_c_stream
            ifu_c_stream u_ifu_c_stream (
                .clk            (clk),
                .rst_n          (rst_n),
                .flush_i        (jump_flag | flush_flag),
                .stall_i        (stall_if),
                .fetch_inst_i   (inst_data),
                .fetch_addr_i   (inst_addr),
                .fetch_valid_i  (inst_valid),
                .fetch_stall_o  (c_stream_fetch_stall),
                .inst_o         (pred_inst_data),
                .inst_addr_o    (pred_inst_addr),
                .inst_len_2_o   (pred_inst_len_2),
                .inst_valid_o   (pred_inst_valid)
            );
            assign pred_inst1_data = {`INST_DATA_WIDTH{1'b0}};
            assign pred_inst1_addr = {`INST_ADDR_WIDTH{1'b0}};
            assign pred_inst1_valid = 1'b0;
        end else begin : gen_no_c_stream
            assign pred_inst_data = inst_data;
            assign pred_inst_addr = inst_addr;
            assign pred_inst_len_2 = 1'b0;
            assign pred_inst_valid = inst_valid;
            assign pred_inst1_data = inst1_data;
            assign pred_inst1_addr = inst1_addr;
            assign pred_inst1_valid = inst1_valid;
            assign c_stream_fetch_stall = 1'b0;
        end
    endgenerate

    // 将内部信号连接到输出端口
	    assign is_pred_branch_o = is_pred_branch_r;
	    assign is_pred_jalr_o = is_pred_jalr_r;
	    assign pred_target_o = pred_target_r;
	    assign inst1_is_pred_branch_o = inst1_is_pred_branch_r;
	    assign inst1_is_pred_jalr_o = inst1_is_pred_jalr_r;
	    assign inst1_pred_target_o = inst1_pred_target_r;

    // 实例化AXI主机模块
    ifu_axi_master #(
        .ID_WIDTH(`BUS_ID_WIDTH),
        .C_M_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_M_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH)
    ) u_ifu_axi_master (
        .clk              (clk),
        .rst_n            (rst_n),
        .stall_axi_i      (stall_fetch),
        .jump_flag_i      (jump_flag),          // 连接跳转标志信号
        .fast_redirect_valid_i(fast_redirect_valid_i),
        .fast_redirect_addr_i (fast_redirect_addr_i),
        .pc_i             (pc),
        .read_resp_error_o(read_resp_error_o),
        .inst_data_o      (inst_data),          // 连接指令数据输出
        .inst_addr_o      (inst_addr),          // 连接指令地址输出
        .inst_valid_o     (inst_valid),         // 连接指令有效信号输出
        .inst1_data_o     (inst1_data),
        .inst1_addr_o     (inst1_addr),
        .inst1_valid_o    (inst1_valid),
        .pc_stall_o       (axi_pc_stall),       // 连接PC暂停信号输出
        .fast_redirect_fire_o(fast_redirect_fire),

        // AXI-Lite读地址通道
        .M_AXI_ARADDR (M_AXI_ARADDR),
        .M_AXI_ARPROT (M_AXI_ARPROT),
        .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY),

        // AXI-Lite读数据通道
        .M_AXI_RDATA (M_AXI_RDATA),
        .M_AXI_RRESP (M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY(M_AXI_RREADY)
    );

endmodule
