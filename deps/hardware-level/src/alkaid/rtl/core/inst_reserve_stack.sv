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

// 保留栈FIFO模块 - 用于暂存idu输入信号
module inst_reserve_stack #(
    parameter FIFO_DEPTH = 4
) (
    input wire clk,
    input wire rst_n,

    // FIFO控制信号
    input  wire push_req_i,
    input  wire fifo_stall_i,
    input  wire fifo_flush_i,
    output wire fifo_full_o,

    // from if_id
    input wire [`INST_DATA_WIDTH-1:0] inst_i,            // 指令内容
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,       // 指令地址
    input wire                        inst_len_2_i,
    input wire                        is_pred_branch_i,  // 预测分支指令标志
	    input wire                        is_pred_jalr_i,
		    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
		    input wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_i,
		    input wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_i,
		    input wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_i,
	    input wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_i,
	    input wire                        inst_valid_i,      // 指令有效

    // 输出信号组
    output wire [`INST_DATA_WIDTH-1:0] inst_o,
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,
    output wire                        inst_len_2_o,
    output wire                        is_pred_branch_o,
    output wire                        is_pred_jalr_o,
		    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
		    output wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_o,
		    output wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_o,
		    output wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_o,
	    output wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_o,
	    output wire                        inst_valid_o
);

    generate
        if (FIFO_DEPTH == 2) begin : gen_depth2
            typedef struct packed {
                logic [`INST_DATA_WIDTH-1:0] inst;
                logic [`INST_ADDR_WIDTH-1:0] inst_addr;
`ifdef ALKAID_ENABLE_C
                logic                        inst_len_2;
`endif
                logic                        is_pred_branch;
	                logic                        is_pred_jalr;
		                logic [`INST_ADDR_WIDTH-1:0] pred_target;
		                logic [`ALKAID_BPU_GHR_BITS-1:0] pred_history;
		                logic [`ALKAID_BPU_CTR_BITS-1:0] pred_counter;
		                logic [`ALKAID_RAS_IDX_BITS-1:0] ras_sp;
	                logic [`ALKAID_RAS_COUNT_BITS-1:0] ras_count;
	            } fifo_data_t;

            localparam int FIFO_DATA_WIDTH = $bits(fifo_data_t);

            reg [1:0] fifo_count;
            reg       wr_ptr;
            reg       rd_ptr;
            (* ram_style = "distributed" *) reg [FIFO_DATA_WIDTH-1:0] fifo_mem [0:1];

            wire fifo_empty = (fifo_count == 2'd0);
            wire fifo_full = (fifo_count == 2'd2);
            wire push_en = inst_valid_i && (push_req_i || !fifo_empty);
            wire pop_en = !fifo_empty && !fifo_stall_i;
            wire push_do = push_en && !fifo_full;
            wire [1:0] fifo_op = {push_do, pop_en};

            fifo_data_t input_data;
            assign input_data.inst           = inst_i;
            assign input_data.inst_addr      = inst_addr_i;
`ifdef ALKAID_ENABLE_C
            assign input_data.inst_len_2     = inst_len_2_i;
`endif
            assign input_data.is_pred_branch = is_pred_branch_i;
	            assign input_data.is_pred_jalr   = is_pred_jalr_i;
		            assign input_data.pred_target    = pred_target_i;
		            assign input_data.pred_history   = pred_history_i;
		            assign input_data.pred_counter   = pred_counter_i;
		            assign input_data.ras_sp         = ras_sp_i;
	            assign input_data.ras_count      = ras_count_i;

            fifo_data_t output_data;
            assign output_data = fifo_empty ? input_data : fifo_data_t'(fifo_mem[rd_ptr]);

            assign inst_o           = output_data.inst;
            assign inst_addr_o      = output_data.inst_addr;
`ifdef ALKAID_ENABLE_C
            assign inst_len_2_o     = output_data.inst_len_2;
`else
            assign inst_len_2_o     = 1'b0;
`endif
            assign is_pred_branch_o = output_data.is_pred_branch;
	            assign is_pred_jalr_o   = output_data.is_pred_jalr;
		            assign pred_target_o    = output_data.pred_target;
		            assign pred_history_o   = output_data.pred_history;
		            assign pred_counter_o   = output_data.pred_counter;
		            assign ras_sp_o         = output_data.ras_sp;
	            assign ras_count_o      = output_data.ras_count;
	            assign inst_valid_o     = fifo_empty ? inst_valid_i : 1'b1;
            assign fifo_full_o      = fifo_full;

            always_ff @(posedge clk) begin
                if (push_do) begin
                    fifo_mem[wr_ptr] <= input_data;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo_count <= 2'd0;
                    wr_ptr <= 1'b0;
                    rd_ptr <= 1'b0;
                end else if (fifo_flush_i) begin
                    fifo_count <= 2'd0;
                    wr_ptr <= 1'b0;
                    rd_ptr <= 1'b0;
                end else begin
                    case (fifo_op)
                        2'b10: begin
                            wr_ptr <= ~wr_ptr;
                            fifo_count <= fifo_count + 2'd1;
                        end
                        2'b01: begin
                            rd_ptr <= ~rd_ptr;
                            fifo_count <= fifo_count - 2'd1;
                        end
                        2'b11: begin
                            wr_ptr <= ~wr_ptr;
                            rd_ptr <= ~rd_ptr;
                        end
                        default: begin
                        end
                    endcase
                end
            end
        end else begin : gen_generic
            // FIFO状态信号
            localparam PTR_WIDTH = (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH);

            reg  [  $clog2(FIFO_DEPTH):0] fifo_count;
            reg  [         PTR_WIDTH-1:0] wr_ptr;
            reg  [         PTR_WIDTH-1:0] rd_ptr;

            // FIFO满和空状态
            wire                          fifo_empty = (fifo_count == 0);
            wire                          fifo_full = (fifo_count == FIFO_DEPTH);

            // 推入和弹出条件
            wire                          push_en = inst_valid_i && (push_req_i || !fifo_empty);
            wire                          pop_en = !fifo_empty && !fifo_stall_i;
            // FIFO操作控制
            wire [                   1:0] fifo_op = {push_en && !fifo_full, pop_en};

            // 打包输入数据结构
            typedef struct packed {
                logic [`INST_DATA_WIDTH-1:0] inst;
                logic [`INST_ADDR_WIDTH-1:0] inst_addr;
`ifdef ALKAID_ENABLE_C
                logic                        inst_len_2;
`endif
                logic                        is_pred_branch;
	                logic                        is_pred_jalr;
		                logic [`INST_ADDR_WIDTH-1:0] pred_target;
		                logic [`ALKAID_BPU_GHR_BITS-1:0] pred_history;
		                logic [`ALKAID_BPU_CTR_BITS-1:0] pred_counter;
		                logic [`ALKAID_RAS_IDX_BITS-1:0] ras_sp;
	                logic [`ALKAID_RAS_COUNT_BITS-1:0] ras_count;
	            } fifo_data_t;

            // FIFO存储器
            localparam int FIFO_DATA_WIDTH = $bits(fifo_data_t);
            (* ram_style = "distributed" *) reg [FIFO_DATA_WIDTH-1:0] fifo_mem [0:FIFO_DEPTH-1];

            function automatic [PTR_WIDTH-1:0] ptr_inc;
                input [PTR_WIDTH-1:0] ptr;
                begin
                    if (FIFO_DEPTH <= 1) begin
                        ptr_inc = {PTR_WIDTH{1'b0}};
                    end else if ((FIFO_DEPTH & (FIFO_DEPTH - 1)) == 0) begin
                        ptr_inc = ptr + 1'd1;
                    end else begin
                        ptr_inc = (ptr == FIFO_DEPTH - 1) ? {PTR_WIDTH{1'b0}} : (ptr + 1'd1);
                    end
                end
            endfunction

            // 输入数据打包
            fifo_data_t input_data;
            assign input_data.inst           = inst_i;
            assign input_data.inst_addr      = inst_addr_i;
`ifdef ALKAID_ENABLE_C
            assign input_data.inst_len_2     = inst_len_2_i;
`endif
            assign input_data.is_pred_branch = is_pred_branch_i;
	            assign input_data.is_pred_jalr   = is_pred_jalr_i;
		            assign input_data.pred_target    = pred_target_i;
		            assign input_data.pred_history   = pred_history_i;
		            assign input_data.pred_counter   = pred_counter_i;
		            assign input_data.ras_sp         = ras_sp_i;
	            assign input_data.ras_count      = ras_count_i;

            // FIFO输出数据
            fifo_data_t output_data;

            // 输出逻辑：FIFO为空时直连输入，否则输出FIFO数据
            assign output_data      = fifo_empty ? input_data : fifo_data_t'(fifo_mem[rd_ptr]);

            // 解包输出数据
            assign inst_o           = output_data.inst;
            assign inst_addr_o      = output_data.inst_addr;
`ifdef ALKAID_ENABLE_C
            assign inst_len_2_o     = output_data.inst_len_2;
`else
            assign inst_len_2_o     = 1'b0;
`endif
            assign is_pred_branch_o = output_data.is_pred_branch;
	            assign is_pred_jalr_o   = output_data.is_pred_jalr;
		            assign pred_target_o    = output_data.pred_target;
		            assign pred_history_o   = output_data.pred_history;
		            assign pred_counter_o   = output_data.pred_counter;
		            assign ras_sp_o         = output_data.ras_sp;
	            assign ras_count_o      = output_data.ras_count;
	            assign inst_valid_o     = fifo_empty ? inst_valid_i : 1'b1;

            // FIFO满状态输出
            assign fifo_full_o      = fifo_full;

            always_ff @(posedge clk) begin
                if (fifo_op[1]) begin
                    fifo_mem[wr_ptr] <= input_data;
                end
            end

            // FIFO控制逻辑
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo_count <= 0;
                    wr_ptr     <= 0;
                    rd_ptr     <= 0;
                end else if (fifo_flush_i) begin
                    fifo_count <= 0;
                    wr_ptr     <= 0;
                    rd_ptr     <= 0;
                end else begin
                    // 处理FIFO推入和弹出
                    case (fifo_op)
                        2'b10: begin  // 只推入
                            wr_ptr           <= ptr_inc(wr_ptr);
                            fifo_count <= fifo_count + 1'd1;
                        end
                        2'b01: begin  // 只弹出
                            rd_ptr <= ptr_inc(rd_ptr);
                            fifo_count <= fifo_count - 1'd1;
                        end
                        2'b11: begin  // 同时推入和弹出
                            wr_ptr           <= ptr_inc(wr_ptr);
                            rd_ptr           <= ptr_inc(rd_ptr);
                            // fifo_count保持不变
                        end
                        default: begin  // 2'b00: 无操作
                            // 保持当前状态
                        end
                    endcase
                end
            end
        end
    endgenerate

endmodule
