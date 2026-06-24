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

// 寄存器写回FIFO模块 - 用于缓冲写回数据
module reg_wb_fifo #(
    parameter int unsigned FIFO_DEPTH = 2,
    parameter int unsigned FIFO_PTR_WIDTH = $clog2(FIFO_DEPTH)
) (
    input wire clk,
    input wire rst_n,

    // 输入端口
    input wire [`REG_DATA_WIDTH-1:0] wdata_i,
    input wire [`REG_ADDR_WIDTH-1:0] waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 控制信号
    input wire push,  // 推入使能
    input wire pop,   // 弹出使能

    // 输出端口
    output wire [`REG_DATA_WIDTH-1:0] wdata_o,
    output wire [`REG_ADDR_WIDTH-1:0] waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,

    // 状态信号
    output wire full,
    output wire empty,
    output wire [FIFO_PTR_WIDTH:0] count
);

    generate
        if (FIFO_DEPTH == 1) begin : gen_depth1
            reg [`REG_DATA_WIDTH-1:0] fifo0_wdata;
            reg [`REG_ADDR_WIDTH-1:0] fifo0_waddr;
            reg [`COMMIT_ID_WIDTH-1:0] fifo0_commit_id;
            reg fifo0_valid;

            always_ff @(posedge clk) begin
                case ({push, pop})
                    2'b10: begin
                        if (!full) begin
                            fifo0_wdata <= wdata_i;
                            fifo0_waddr <= waddr_i;
                            fifo0_commit_id <= commit_id_i;
                        end
                    end
                    2'b11: begin
                        if (!empty) begin
                            fifo0_wdata <= wdata_i;
                            fifo0_waddr <= waddr_i;
                            fifo0_commit_id <= commit_id_i;
                        end
                    end
                    default: begin
                    end
                endcase
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo0_valid <= 1'b0;
                end else begin
                    case ({push, pop})
                        2'b10: begin
                            if (!full) begin
                                fifo0_valid <= 1'b1;
                            end
                        end
                        2'b01: begin
                            if (!empty) begin
                                fifo0_valid <= 1'b0;
                            end
                        end
                        2'b11: begin
                            if (!empty) begin
                                fifo0_valid <= 1'b1;
                            end
                        end
                        default: begin
                        end
                    endcase
                end
            end

            assign full = fifo0_valid;
            assign empty = !fifo0_valid;
            assign count = fifo0_valid;

            assign wdata_o = fifo0_wdata;
            assign waddr_o = fifo0_waddr;
            assign commit_id_o = fifo0_commit_id;
        end else begin : gen_depth2
            reg [`REG_DATA_WIDTH-1:0] fifo0_wdata;
            reg [`REG_DATA_WIDTH-1:0] fifo1_wdata;
            reg [`REG_ADDR_WIDTH-1:0] fifo0_waddr;
            reg [`REG_ADDR_WIDTH-1:0] fifo1_waddr;
            reg [`COMMIT_ID_WIDTH-1:0] fifo0_commit_id;
            reg [`COMMIT_ID_WIDTH-1:0] fifo1_commit_id;
            reg fifo0_valid;
            reg fifo1_valid;

            wire [1:0] fifo_op = {push, pop};

            always_ff @(posedge clk) begin
                case (fifo_op)
                    2'b10: begin
                        if (!full) begin
                            if (fifo0_valid) begin
                                fifo1_wdata <= wdata_i;
                                fifo1_waddr <= waddr_i;
                                fifo1_commit_id <= commit_id_i;
                            end else begin
                                fifo0_wdata <= wdata_i;
                                fifo0_waddr <= waddr_i;
                                fifo0_commit_id <= commit_id_i;
                            end
                        end
                    end
                    2'b01: begin
                        if (!empty && fifo1_valid) begin
                            fifo0_wdata <= fifo1_wdata;
                            fifo0_waddr <= fifo1_waddr;
                            fifo0_commit_id <= fifo1_commit_id;
                        end
                    end
                    2'b11: begin
                        if (!empty) begin
                            if (fifo1_valid) begin
                                fifo0_wdata <= fifo1_wdata;
                                fifo0_waddr <= fifo1_waddr;
                                fifo0_commit_id <= fifo1_commit_id;
                                fifo1_wdata <= wdata_i;
                                fifo1_waddr <= waddr_i;
                                fifo1_commit_id <= commit_id_i;
                            end else begin
                                fifo0_wdata <= wdata_i;
                                fifo0_waddr <= waddr_i;
                                fifo0_commit_id <= commit_id_i;
                            end
                        end
                    end
                    default: begin
                    end
                endcase
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo0_valid <= 1'b0;
                    fifo1_valid <= 1'b0;
                end else begin
                    case (fifo_op)
                        2'b10: begin  // 只推入
                            if (!full) begin
                                if (fifo0_valid) begin
                                    fifo1_valid <= 1'b1;
                                end else begin
                                    fifo0_valid <= 1'b1;
                                end
                            end
                        end
                        2'b01: begin  // 只弹出
                            if (!empty) begin
                                if (fifo1_valid) begin
                                    fifo1_valid <= 1'b0;
                                end else begin
                                    fifo0_valid <= 1'b0;
                                end
                            end
                        end
                        2'b11: begin  // 同时推入和弹出
                            if (!empty) begin
                            end
                        end
                        default: begin  // 2'b00: 无操作
                        end
                    endcase
                end
            end

            assign full = fifo0_valid && fifo1_valid;
            assign empty = !fifo0_valid;
            assign count = {fifo1_valid, fifo0_valid & !fifo1_valid};

            assign wdata_o = fifo0_wdata;
            assign waddr_o = fifo0_waddr;
            assign commit_id_o = fifo0_commit_id;
        end
    endgenerate

endmodule
