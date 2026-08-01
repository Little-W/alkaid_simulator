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
            // The only multi-entry use is the two-entry ALU writeback queue.
            // Store the payload as one shallow memory instead of shifting a
            // 39-bit head register whenever an entry is popped.  The old
            // shift implementation needed a data mux in front of every head
            // bit; this ring representation folds that selection into the
            // memory read while retaining the same queue ordering.
            localparam int unsigned FIFO_DATA_WIDTH =
                `REG_DATA_WIDTH + `REG_ADDR_WIDTH + `COMMIT_ID_WIDTH;

            // Match the existing two-entry instruction-reserve FIFO coding
            // style so Vivado implements payload storage in LUTRAM rather
            // than rebuilding the old bank of individually muxed flops.
            (* ram_style = "distributed" *)
            reg [FIFO_DATA_WIDTH-1:0] fifo_mem [0:1];
            reg                        read_ptr_q;
            reg                        write_ptr_q;
            reg [1:0]                  count_q;

            wire accept_push = push && ((!pop && !full) || (pop && !empty));
            wire accept_pop  = pop && !empty;

            always_ff @(posedge clk) begin
                if (accept_push) begin
                    fifo_mem[write_ptr_q] <= {commit_id_i, waddr_i, wdata_i};
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    read_ptr_q  <= 1'b0;
                    write_ptr_q <= 1'b0;
                    count_q     <= 2'd0;
                end else begin
                    if (accept_pop) begin
                        read_ptr_q <= ~read_ptr_q;
                    end
                    if (accept_push) begin
                        write_ptr_q <= ~write_ptr_q;
                    end

                    case ({accept_push, accept_pop})
                        2'b10: count_q <= count_q + 2'd1;
                        2'b01: count_q <= count_q - 2'd1;
                        default: begin
                        end
                    endcase
                end
            end

            assign full  = (count_q == 2'd2);
            assign empty = (count_q == 2'd0);
            assign count = count_q;

            assign {commit_id_o, waddr_o, wdata_o} = fifo_mem[read_ptr_q];
        end
    endgenerate

endmodule

// Compact two-entry writeback queue for the P3 transport-tag profile.
//
// P3 records the destination register exactly once in HDU's tag map.  A
// queued ALU result therefore needs only its data and commit ID; retaining a
// second five-bit rd sidecar here would be redundant.  Keep this separate
// from reg_wb_fifo so every registered profile continues to elaborate the
// original FIFO and its existing timing/area mapping unchanged.
module reg_wb_ticket_fifo (
    input wire clk,
    input wire rst_n,

    input wire [`REG_DATA_WIDTH-1:0] wdata_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire push,
    input wire pop,

    output wire [`REG_DATA_WIDTH-1:0] wdata_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire full,
    output wire empty
);
    localparam int unsigned FIFO_DATA_WIDTH =
        `REG_DATA_WIDTH + `COMMIT_ID_WIDTH;

    // This intentionally matches reg_wb_fifo's two-entry ring protocol.  In
    // particular, a simultaneous pop/push replaces the freed entry on the
    // same edge, preserving one-result-per-cycle drain throughput.
    (* ram_style = "distributed" *)
    reg [FIFO_DATA_WIDTH-1:0] fifo_mem [0:1];
    reg read_ptr_q;
    reg write_ptr_q;
    reg [1:0] count_q;

    wire accept_push = push && ((!pop && !full) || (pop && !empty));
    wire accept_pop = pop && !empty;

    always_ff @(posedge clk) begin
        if (accept_push)
            fifo_mem[write_ptr_q] <= {commit_id_i, wdata_i};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_ptr_q <= 1'b0;
            write_ptr_q <= 1'b0;
            count_q <= 2'd0;
        end else begin
            if (accept_pop)
                read_ptr_q <= ~read_ptr_q;
            if (accept_push)
                write_ptr_q <= ~write_ptr_q;

            case ({accept_push, accept_pop})
                2'b10: count_q <= count_q + 2'd1;
                2'b01: count_q <= count_q - 2'd1;
                default: begin
                end
            endcase
        end
    end

    assign full = (count_q == 2'd2);
    assign empty = (count_q == 2'd0);
    assign {commit_id_o, wdata_o} = fifo_mem[read_ptr_q];

endmodule
