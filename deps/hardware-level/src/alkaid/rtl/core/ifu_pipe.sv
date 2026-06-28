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

// 将指令向译码模块传递
module ifu_pipe (

    input wire clk,
    input wire rst_n,

    input wire [`INST_DATA_WIDTH-1:0] inst_i,      // 指令内容
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i, // 指令地址
    input wire                        inst_len_2_i,
    input wire [`INST_DATA_WIDTH-1:0] inst1_i,
    input wire [`INST_ADDR_WIDTH-1:0] inst1_addr_i,
	    input wire                        inst1_valid_i,
	    input wire                        is_pred_branch_i, // 是否为预测分支指令
	    input wire                        is_pred_jalr_i,
	    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
	    input wire                        inst1_is_pred_branch_i,
	    input wire                        inst1_is_pred_jalr_i,
	    input wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_i,

    input wire flush_flag_i,  // 流水线冲刷标志
    input wire inst_valid_i,  // 指令有效信号
    input wire stall_i,       // 保持信号，为1时触发器保持不更新

    output wire [`INST_DATA_WIDTH-1:0] inst_o,      // 指令内容
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o, // 指令地址
    output wire                        inst_len_2_o,
    output wire [`INST_DATA_WIDTH-1:0] inst1_o,
    output wire [`INST_ADDR_WIDTH-1:0] inst1_addr_o,
	    output wire                        inst1_valid_o,
	    output wire                        is_pred_branch_o,  // 输出到ID/EXU的预测分支标志
	    output wire                        is_pred_jalr_o,
	    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
	    output wire                        inst1_is_pred_branch_o,
	    output wire                        inst1_is_pred_jalr_o,
	    output wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_o,
	    output wire                        inst_valid_o       // 输出指令有效信号
);

    // 直接使用flush_flag_i，不再寄存
    wire                        flush_en = flush_flag_i;

    // 储存指令内容
    wire [`INST_DATA_WIDTH-1:0] inst_r;
    gnrl_dffl #(`INST_DATA_WIDTH) inst_ff (
        .clk  (clk),
        .lden (!stall_i),       // 当stall_i为1时不更新
        .dnxt (inst_i),
        .qout (inst_r)
    );

    wire [`INST_ADDR_WIDTH-1:0] inst_addr;
    gnrl_dffl #(`INST_ADDR_WIDTH) inst_addr_ff (
        .clk  (clk),
        .lden (!stall_i),       // 当stall_i为1时不更新
        .dnxt (inst_addr_i),
        .qout (inst_addr)
    );
    assign inst_addr_o = inst_addr;

    wire [`INST_DATA_WIDTH-1:0] inst1_r;
    gnrl_dffl #(`INST_DATA_WIDTH) inst1_ff (
        .clk  (clk),
        .lden (!stall_i),
        .dnxt (inst1_i),
        .qout (inst1_r)
    );

    wire [`INST_ADDR_WIDTH-1:0] inst1_addr;
    gnrl_dffl #(`INST_ADDR_WIDTH) inst1_addr_ff (
        .clk  (clk),
        .lden (!stall_i),
        .dnxt (inst1_addr_i),
        .qout (inst1_addr)
    );
    assign inst1_addr_o = inst1_addr;

`ifdef ALKAID_ENABLE_C
    wire inst_len_2_r;
    gnrl_dffl #(1) inst_len_2_ff (
        .clk  (clk),
        .lden (!stall_i),
        .dnxt (inst_len_2_i),
        .qout (inst_len_2_r)
    );
    assign inst_len_2_o = inst_len_2_r;

    wire [`INST_DATA_WIDTH-1:0] decomp_inst;
    rvc_decompressor u_rvc_decompressor (
        .inst_i(inst_r[15:0]),
        .inst_o(decomp_inst)
    );
    assign inst_o = inst_len_2_r ? decomp_inst : inst_r;
    assign inst1_o = {`INST_DATA_WIDTH{1'b0}};
`else
    assign inst_o = inst_r;
    assign inst1_o = inst1_r;
    assign inst_len_2_o = 1'b0;
`endif

    // 寄存预测分支指令标志
    wire is_pred_branch_r;
    gnrl_dfflr #(1) is_pred_branch_ff (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (!stall_i),       // 当stall_i为1时不更新
        .dnxt (flush_en ? 1'b0 : is_pred_branch_i),
        .qout (is_pred_branch_r)
    );
    assign is_pred_branch_o = is_pred_branch_r;

    wire is_pred_jalr_r;
    gnrl_dfflr #(1) is_pred_jalr_ff (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (!stall_i),
        .dnxt (flush_en ? 1'b0 : is_pred_jalr_i),
        .qout (is_pred_jalr_r)
    );
    assign is_pred_jalr_o = is_pred_jalr_r;

    wire [`INST_ADDR_WIDTH-1:0] pred_target_r;
    gnrl_dffl #(`INST_ADDR_WIDTH) pred_target_ff (
        .clk  (clk),
        .lden (!stall_i),
        .dnxt (pred_target_i),
        .qout (pred_target_r)
    );
	    assign pred_target_o = pred_target_r;

	    wire inst1_is_pred_branch_r;
	    gnrl_dfflr #(1) inst1_is_pred_branch_ff (
	        .clk  (clk),
	        .rst_n(rst_n),
	        .lden (!stall_i),
	        .dnxt (flush_en ? 1'b0 : inst1_is_pred_branch_i),
	        .qout (inst1_is_pred_branch_r)
	    );
	    assign inst1_is_pred_branch_o = inst1_is_pred_branch_r;

	    wire inst1_is_pred_jalr_r;
	    gnrl_dfflr #(1) inst1_is_pred_jalr_ff (
	        .clk  (clk),
	        .rst_n(rst_n),
	        .lden (!stall_i),
	        .dnxt (flush_en ? 1'b0 : inst1_is_pred_jalr_i),
	        .qout (inst1_is_pred_jalr_r)
	    );
	    assign inst1_is_pred_jalr_o = inst1_is_pred_jalr_r;

	    wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_r;
	    gnrl_dffl #(`INST_ADDR_WIDTH) inst1_pred_target_ff (
	        .clk  (clk),
	        .lden (!stall_i),
	        .dnxt (inst1_pred_target_i),
	        .qout (inst1_pred_target_r)
	    );
	    assign inst1_pred_target_o = inst1_pred_target_r;

    // 寄存指令有效信号
    wire inst_valid_r;
    gnrl_dfflr #(1) inst_valid_ff (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (!stall_i),       // 当stall_i为1时不更新
        .dnxt (flush_en ? 1'b0 : inst_valid_i),
        .qout (inst_valid_r)
    );
    assign inst_valid_o = inst_valid_r;

    wire inst1_valid_r;
    gnrl_dfflr #(1) inst1_valid_ff (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (!stall_i),
        .dnxt (flush_en ? 1'b0 : inst1_valid_i),
        .qout (inst1_valid_r)
    );
`ifdef ALKAID_ENABLE_C
    assign inst1_valid_o = 1'b0;
`else
    assign inst1_valid_o = inst1_valid_r;
`endif

endmodule
