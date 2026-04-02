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

// AXI接口控制器模块
module pdram_axi_controller #(
    parameter ADDR_WIDTH = 16,
    parameter DATA_WIDTH = 32,
    parameter integer C_S_AXI_ID_WIDTH   = 4,
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 16
) (
    input wire S_AXI_ACLK,
    input wire S_AXI_ARESETN,

    input  wire [  C_S_AXI_ID_WIDTH-1:0] S_AXI_AWID,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [                   7:0] S_AXI_AWLEN,
    input  wire [                   2:0] S_AXI_AWSIZE,
    input  wire [                   1:0] S_AXI_AWBURST,
    input  wire                          S_AXI_AWLOCK,
    input  wire [                   3:0] S_AXI_AWCACHE,
    input  wire [                   2:0] S_AXI_AWPROT,
    input  wire                          S_AXI_AWVALID,
    output wire                          S_AXI_AWREADY,

    input  wire [    C_S_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                              S_AXI_WLAST,
    input  wire                              S_AXI_WVALID,
    output wire                              S_AXI_WREADY,

    output wire [C_S_AXI_ID_WIDTH-1:0] S_AXI_BID,
    output wire [                 1:0] S_AXI_BRESP,
    output wire                        S_AXI_BVALID,
    input  wire                        S_AXI_BREADY,

    input  wire [  C_S_AXI_ID_WIDTH-1:0] S_AXI_ARID,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                   7:0] S_AXI_ARLEN,
    input  wire [                   2:0] S_AXI_ARSIZE,
    input  wire [                   1:0] S_AXI_ARBURST,
    input  wire                          S_AXI_ARLOCK,
    input  wire [                   3:0] S_AXI_ARCACHE,
    input  wire [                   2:0] S_AXI_ARPROT,
    input  wire                          S_AXI_ARVALID,
    output wire                          S_AXI_ARREADY,

    output wire [  C_S_AXI_ID_WIDTH-1:0] S_AXI_RID,
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                   1:0] S_AXI_RRESP,
    output wire                          S_AXI_RLAST,
    output wire                          S_AXI_RVALID,
    input  wire                          S_AXI_RREADY,

    output wire [ADDR_WIDTH-1:0] ram_waddr,
    output wire [ADDR_WIDTH-1:0] ram_raddr,
    output wire [DATA_WIDTH-1:0] ram_wdata,
    output wire [           3:0] ram_we_mask,
    output wire                  ram_we,
    input  wire [DATA_WIDTH-1:0] ram_rdata
);

    localparam int ReqDepth = 8;
    localparam int ReqPtrWidth = (ReqDepth <= 1) ? 1 : $clog2(ReqDepth);
    localparam int RespDepth = 8;
    localparam int RespPtrWidth = (RespDepth <= 1) ? 1 : $clog2(RespDepth);

    function automatic [C_S_AXI_ADDR_WIDTH-1:0] axi_next_addr;
        input [C_S_AXI_ADDR_WIDTH-1:0] curr_addr;
        input [1:0] burst;
        input [2:0] size;
        input [7:0] len;
        reg [C_S_AXI_ADDR_WIDTH:0] step_bytes;
        reg [C_S_AXI_ADDR_WIDTH:0] wrap_bytes;
        reg [C_S_AXI_ADDR_WIDTH-1:0] next_addr;
        reg [C_S_AXI_ADDR_WIDTH-1:0] wrap_mask;
        begin
            step_bytes = {{C_S_AXI_ADDR_WIDTH{1'b0}}, 1'b1} << size;
            next_addr  = curr_addr + step_bytes[C_S_AXI_ADDR_WIDTH-1:0];
            wrap_bytes = ({1'b0, len} + 1'b1) * step_bytes;
            wrap_mask  = wrap_bytes[C_S_AXI_ADDR_WIDTH-1:0] - 1'b1;

            case (burst)
                2'b00: axi_next_addr = curr_addr;
                2'b01: axi_next_addr = next_addr;
                2'b10: begin
                    if (wrap_bytes != 0) begin
                        axi_next_addr = (curr_addr & ~wrap_mask) | (next_addr & wrap_mask);
                    end else begin
                        axi_next_addr = next_addr;
                    end
                end
                default: axi_next_addr = next_addr;
            endcase
        end
    endfunction

    reg [C_S_AXI_ID_WIDTH-1:0] rd_req_id[0:ReqDepth-1];
    reg [C_S_AXI_ADDR_WIDTH-1:0] rd_req_addr[0:ReqDepth-1];
    reg [7:0] rd_req_len[0:ReqDepth-1];
    reg [2:0] rd_req_size[0:ReqDepth-1];
    reg [1:0] rd_req_burst[0:ReqDepth-1];
    reg [ReqPtrWidth-1:0] rd_req_rd_ptr;
    reg [ReqPtrWidth-1:0] rd_req_wr_ptr;
    reg [ReqPtrWidth:0] rd_req_count;

    reg [C_S_AXI_ID_WIDTH-1:0] wr_req_id[0:ReqDepth-1];
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_req_addr[0:ReqDepth-1];
    reg [7:0] wr_req_len[0:ReqDepth-1];
    reg [2:0] wr_req_size[0:ReqDepth-1];
    reg [1:0] wr_req_burst[0:ReqDepth-1];
    reg [ReqPtrWidth-1:0] wr_req_rd_ptr;
    reg [ReqPtrWidth-1:0] wr_req_wr_ptr;
    reg [ReqPtrWidth:0] wr_req_count;

    reg [C_S_AXI_DATA_WIDTH-1:0] r_resp_data[0:RespDepth-1];
    reg [C_S_AXI_ID_WIDTH-1:0] r_resp_id[0:RespDepth-1];
    reg r_resp_last[0:RespDepth-1];
    reg [RespPtrWidth-1:0] r_resp_rd_ptr;
    reg [RespPtrWidth-1:0] r_resp_wr_ptr;
    reg [RespPtrWidth:0] r_resp_count;

    reg [C_S_AXI_ID_WIDTH-1:0] b_resp_id[0:RespDepth-1];
    reg [RespPtrWidth-1:0] b_resp_rd_ptr;
    reg [RespPtrWidth-1:0] b_resp_wr_ptr;
    reg [RespPtrWidth:0] b_resp_count;

    // Ping-pong descriptors: active槽处理当前burst，prefetch槽缓存下一笔事务。
    reg rd_active_valid;
    reg [C_S_AXI_ID_WIDTH-1:0] rd_active_id;
    reg [C_S_AXI_ADDR_WIDTH-1:0] rd_active_addr;
    reg [7:0] rd_active_len;
    reg [2:0] rd_active_size;
    reg [1:0] rd_active_burst;
    reg [8:0] rd_beats_left;
    reg rd_prefetch_valid;
    reg [C_S_AXI_ID_WIDTH-1:0] rd_prefetch_id;
    reg [C_S_AXI_ADDR_WIDTH-1:0] rd_prefetch_addr;
    reg [7:0] rd_prefetch_len;
    reg [2:0] rd_prefetch_size;
    reg [1:0] rd_prefetch_burst;

    reg wr_active_valid;
    reg [C_S_AXI_ID_WIDTH-1:0] wr_active_id;
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_active_addr;
    reg [7:0] wr_active_len;
    reg [2:0] wr_active_size;
    reg [1:0] wr_active_burst;
    reg [8:0] wr_beats_left;
    reg wr_prefetch_valid;
    reg [C_S_AXI_ID_WIDTH-1:0] wr_prefetch_id;
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_prefetch_addr;
    reg [7:0] wr_prefetch_len;
    reg [2:0] wr_prefetch_size;
    reg [1:0] wr_prefetch_burst;

    reg rd_pipe_valid;
    reg [C_S_AXI_ID_WIDTH-1:0] rd_pipe_id;
    reg rd_pipe_last;

    wire rd_req_full  = (rd_req_count == ReqDepth);
    wire rd_req_empty = (rd_req_count == 0);
    wire wr_req_full  = (wr_req_count == ReqDepth);
    wire wr_req_empty = (wr_req_count == 0);
    wire r_resp_empty = (r_resp_count == 0);
    wire b_resp_full  = (b_resp_count == RespDepth);
    wire b_resp_empty = (b_resp_count == 0);

    wire ar_push = S_AXI_ARVALID && S_AXI_ARREADY;
    wire aw_push = S_AXI_AWVALID && S_AXI_AWREADY;
    wire r_pop   = S_AXI_RVALID && S_AXI_RREADY;
    wire b_pop   = S_AXI_BVALID && S_AXI_BREADY;

    wire rd_direct_to_active   = ar_push && !rd_active_valid && !rd_prefetch_valid && rd_req_empty;
    wire rd_direct_to_prefetch = ar_push &&  rd_active_valid && !rd_prefetch_valid && rd_req_empty;
    wire rd_fifo_push          = ar_push && !rd_direct_to_active && !rd_direct_to_prefetch;
    wire rd_fifo_pop           = !rd_prefetch_valid && !rd_req_empty;
    wire rd_fifo_pop_to_active = rd_fifo_pop && !rd_active_valid;
    wire rd_fifo_pop_to_prefetch = rd_fifo_pop && rd_active_valid;

    wire wr_direct_to_active   = aw_push && !wr_active_valid && !wr_prefetch_valid && wr_req_empty;
    wire wr_direct_to_prefetch = aw_push &&  wr_active_valid && !wr_prefetch_valid && wr_req_empty;
    wire wr_fifo_push          = aw_push && !wr_direct_to_active && !wr_direct_to_prefetch;
    wire wr_fifo_pop           = !wr_prefetch_valid && !wr_req_empty;
    wire wr_fifo_pop_to_active = wr_fifo_pop && !wr_active_valid;
    wire wr_fifo_pop_to_prefetch = wr_fifo_pop && wr_active_valid;

    wire rd_issue = rd_active_valid && ((r_resp_count + rd_pipe_valid) < RespDepth);
    wire rd_issue_last = rd_issue && (rd_beats_left == 9'd1);
    wire wr_last_beat = (wr_beats_left == 9'd1);
    wire wr_fire  = wr_active_valid && S_AXI_WVALID && S_AXI_WREADY;
    wire wr_fire_last = wr_fire && wr_last_beat;
    wire b_push   = wr_fire_last;

    assign S_AXI_ARREADY = !rd_req_full;
    assign S_AXI_AWREADY = !wr_req_full && !b_resp_full;
    assign S_AXI_WREADY  = wr_active_valid && !(wr_last_beat && b_resp_full);

    assign S_AXI_RVALID = !r_resp_empty;
    assign S_AXI_RID    = r_resp_id[r_resp_rd_ptr];
    assign S_AXI_RDATA  = r_resp_data[r_resp_rd_ptr];
    assign S_AXI_RRESP  = 2'b00;
    assign S_AXI_RLAST  = r_resp_last[r_resp_rd_ptr];

    assign S_AXI_BVALID = !b_resp_empty;
    assign S_AXI_BID    = b_resp_id[b_resp_rd_ptr];
    assign S_AXI_BRESP  = 2'b00;

    assign ram_waddr   = wr_active_addr[ADDR_WIDTH-1:0];
    assign ram_wdata   = S_AXI_WDATA;
    assign ram_we_mask = S_AXI_WSTRB;
    assign ram_we      = wr_fire;
    assign ram_raddr   = rd_active_addr[ADDR_WIDTH-1:0];

    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            rd_req_rd_ptr     <= '0;
            rd_req_wr_ptr     <= '0;
            rd_req_count      <= '0;
            wr_req_rd_ptr     <= '0;
            wr_req_wr_ptr     <= '0;
            wr_req_count      <= '0;
            r_resp_rd_ptr     <= '0;
            r_resp_wr_ptr     <= '0;
            r_resp_count      <= '0;
            b_resp_rd_ptr     <= '0;
            b_resp_wr_ptr     <= '0;
            b_resp_count      <= '0;

            rd_active_valid   <= 1'b0;
            rd_active_id      <= '0;
            rd_active_addr    <= '0;
            rd_active_len     <= '0;
            rd_active_size    <= '0;
            rd_active_burst   <= '0;
            rd_beats_left     <= '0;
            rd_prefetch_valid <= 1'b0;
            rd_prefetch_id    <= '0;
            rd_prefetch_addr  <= '0;
            rd_prefetch_len   <= '0;
            rd_prefetch_size  <= '0;
            rd_prefetch_burst <= '0;

            wr_active_valid   <= 1'b0;
            wr_active_id      <= '0;
            wr_active_addr    <= '0;
            wr_active_len     <= '0;
            wr_active_size    <= '0;
            wr_active_burst   <= '0;
            wr_beats_left     <= '0;
            wr_prefetch_valid <= 1'b0;
            wr_prefetch_id    <= '0;
            wr_prefetch_addr  <= '0;
            wr_prefetch_len   <= '0;
            wr_prefetch_size  <= '0;
            wr_prefetch_burst <= '0;

            rd_pipe_valid     <= 1'b0;
            rd_pipe_id        <= '0;
            rd_pipe_last      <= 1'b0;
        end else begin
            case ({rd_fifo_push, rd_fifo_pop})
                2'b10: begin
                    rd_req_id[rd_req_wr_ptr]    <= S_AXI_ARID;
                    rd_req_addr[rd_req_wr_ptr]  <= S_AXI_ARADDR;
                    rd_req_len[rd_req_wr_ptr]   <= S_AXI_ARLEN;
                    rd_req_size[rd_req_wr_ptr]  <= S_AXI_ARSIZE;
                    rd_req_burst[rd_req_wr_ptr] <= S_AXI_ARBURST;
                    rd_req_wr_ptr               <= rd_req_wr_ptr + 1'b1;
                    rd_req_count                <= rd_req_count + 1'b1;
                end
                2'b01: begin
                    rd_req_rd_ptr <= rd_req_rd_ptr + 1'b1;
                    rd_req_count  <= rd_req_count - 1'b1;
                end
                2'b11: begin
                    rd_req_id[rd_req_wr_ptr]    <= S_AXI_ARID;
                    rd_req_addr[rd_req_wr_ptr]  <= S_AXI_ARADDR;
                    rd_req_len[rd_req_wr_ptr]   <= S_AXI_ARLEN;
                    rd_req_size[rd_req_wr_ptr]  <= S_AXI_ARSIZE;
                    rd_req_burst[rd_req_wr_ptr] <= S_AXI_ARBURST;
                    rd_req_wr_ptr               <= rd_req_wr_ptr + 1'b1;
                    rd_req_rd_ptr               <= rd_req_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase

            case ({wr_fifo_push, wr_fifo_pop})
                2'b10: begin
                    wr_req_id[wr_req_wr_ptr]    <= S_AXI_AWID;
                    wr_req_addr[wr_req_wr_ptr]  <= S_AXI_AWADDR;
                    wr_req_len[wr_req_wr_ptr]   <= S_AXI_AWLEN;
                    wr_req_size[wr_req_wr_ptr]  <= S_AXI_AWSIZE;
                    wr_req_burst[wr_req_wr_ptr] <= S_AXI_AWBURST;
                    wr_req_wr_ptr               <= wr_req_wr_ptr + 1'b1;
                    wr_req_count                <= wr_req_count + 1'b1;
                end
                2'b01: begin
                    wr_req_rd_ptr <= wr_req_rd_ptr + 1'b1;
                    wr_req_count  <= wr_req_count - 1'b1;
                end
                2'b11: begin
                    wr_req_id[wr_req_wr_ptr]    <= S_AXI_AWID;
                    wr_req_addr[wr_req_wr_ptr]  <= S_AXI_AWADDR;
                    wr_req_len[wr_req_wr_ptr]   <= S_AXI_AWLEN;
                    wr_req_size[wr_req_wr_ptr]  <= S_AXI_AWSIZE;
                    wr_req_burst[wr_req_wr_ptr] <= S_AXI_AWBURST;
                    wr_req_wr_ptr               <= wr_req_wr_ptr + 1'b1;
                    wr_req_rd_ptr               <= wr_req_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase

            case ({rd_pipe_valid, r_pop})
                2'b10: begin
                    r_resp_data[r_resp_wr_ptr] <= ram_rdata;
                    r_resp_id[r_resp_wr_ptr]   <= rd_pipe_id;
                    r_resp_last[r_resp_wr_ptr] <= rd_pipe_last;
                    r_resp_wr_ptr              <= r_resp_wr_ptr + 1'b1;
                    r_resp_count               <= r_resp_count + 1'b1;
                end
                2'b01: begin
                    r_resp_rd_ptr <= r_resp_rd_ptr + 1'b1;
                    r_resp_count  <= r_resp_count - 1'b1;
                end
                2'b11: begin
                    r_resp_data[r_resp_wr_ptr] <= ram_rdata;
                    r_resp_id[r_resp_wr_ptr]   <= rd_pipe_id;
                    r_resp_last[r_resp_wr_ptr] <= rd_pipe_last;
                    r_resp_wr_ptr              <= r_resp_wr_ptr + 1'b1;
                    r_resp_rd_ptr              <= r_resp_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase

            case ({b_push, b_pop})
                2'b10: begin
                    b_resp_id[b_resp_wr_ptr] <= wr_active_id;
                    b_resp_wr_ptr            <= b_resp_wr_ptr + 1'b1;
                    b_resp_count             <= b_resp_count + 1'b1;
                end
                2'b01: begin
                    b_resp_rd_ptr <= b_resp_rd_ptr + 1'b1;
                    b_resp_count  <= b_resp_count - 1'b1;
                end
                2'b11: begin
                    b_resp_id[b_resp_wr_ptr] <= wr_active_id;
                    b_resp_wr_ptr            <= b_resp_wr_ptr + 1'b1;
                    b_resp_rd_ptr            <= b_resp_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase

            rd_pipe_valid <= rd_issue;
            rd_pipe_id    <= rd_active_id;
            rd_pipe_last  <= (rd_beats_left == 9'd1);

            if (rd_direct_to_active) begin
                rd_active_valid <= 1'b1;
                rd_active_id    <= S_AXI_ARID;
                rd_active_addr  <= S_AXI_ARADDR;
                rd_active_len   <= S_AXI_ARLEN;
                rd_active_size  <= S_AXI_ARSIZE;
                rd_active_burst <= S_AXI_ARBURST;
                rd_beats_left   <= {1'b0, S_AXI_ARLEN} + 1'b1;
            end else if (rd_fifo_pop_to_active) begin
                rd_active_valid <= 1'b1;
                rd_active_id    <= rd_req_id[rd_req_rd_ptr];
                rd_active_addr  <= rd_req_addr[rd_req_rd_ptr];
                rd_active_len   <= rd_req_len[rd_req_rd_ptr];
                rd_active_size  <= rd_req_size[rd_req_rd_ptr];
                rd_active_burst <= rd_req_burst[rd_req_rd_ptr];
                rd_beats_left   <= {1'b0, rd_req_len[rd_req_rd_ptr]} + 1'b1;
            end

            if (!rd_issue_last) begin
                if (rd_direct_to_prefetch) begin
                    rd_prefetch_valid <= 1'b1;
                    rd_prefetch_id    <= S_AXI_ARID;
                    rd_prefetch_addr  <= S_AXI_ARADDR;
                    rd_prefetch_len   <= S_AXI_ARLEN;
                    rd_prefetch_size  <= S_AXI_ARSIZE;
                    rd_prefetch_burst <= S_AXI_ARBURST;
                end else if (rd_fifo_pop_to_prefetch) begin
                    rd_prefetch_valid <= 1'b1;
                    rd_prefetch_id    <= rd_req_id[rd_req_rd_ptr];
                    rd_prefetch_addr  <= rd_req_addr[rd_req_rd_ptr];
                    rd_prefetch_len   <= rd_req_len[rd_req_rd_ptr];
                    rd_prefetch_size  <= rd_req_size[rd_req_rd_ptr];
                    rd_prefetch_burst <= rd_req_burst[rd_req_rd_ptr];
                end
            end

            if (wr_direct_to_active) begin
                wr_active_valid <= 1'b1;
                wr_active_id    <= S_AXI_AWID;
                wr_active_addr  <= S_AXI_AWADDR;
                wr_active_len   <= S_AXI_AWLEN;
                wr_active_size  <= S_AXI_AWSIZE;
                wr_active_burst <= S_AXI_AWBURST;
                wr_beats_left   <= {1'b0, S_AXI_AWLEN} + 1'b1;
            end else if (wr_fifo_pop_to_active) begin
                wr_active_valid <= 1'b1;
                wr_active_id    <= wr_req_id[wr_req_rd_ptr];
                wr_active_addr  <= wr_req_addr[wr_req_rd_ptr];
                wr_active_len   <= wr_req_len[wr_req_rd_ptr];
                wr_active_size  <= wr_req_size[wr_req_rd_ptr];
                wr_active_burst <= wr_req_burst[wr_req_rd_ptr];
                wr_beats_left   <= {1'b0, wr_req_len[wr_req_rd_ptr]} + 1'b1;
            end

            if (!wr_fire_last) begin
                if (wr_direct_to_prefetch) begin
                    wr_prefetch_valid <= 1'b1;
                    wr_prefetch_id    <= S_AXI_AWID;
                    wr_prefetch_addr  <= S_AXI_AWADDR;
                    wr_prefetch_len   <= S_AXI_AWLEN;
                    wr_prefetch_size  <= S_AXI_AWSIZE;
                    wr_prefetch_burst <= S_AXI_AWBURST;
                end else if (wr_fifo_pop_to_prefetch) begin
                    wr_prefetch_valid <= 1'b1;
                    wr_prefetch_id    <= wr_req_id[wr_req_rd_ptr];
                    wr_prefetch_addr  <= wr_req_addr[wr_req_rd_ptr];
                    wr_prefetch_len   <= wr_req_len[wr_req_rd_ptr];
                    wr_prefetch_size  <= wr_req_size[wr_req_rd_ptr];
                    wr_prefetch_burst <= wr_req_burst[wr_req_rd_ptr];
                end
            end

            if (rd_issue) begin
                if (rd_issue_last) begin
                    if (rd_prefetch_valid) begin
                        rd_active_valid   <= 1'b1;
                        rd_active_id      <= rd_prefetch_id;
                        rd_active_addr    <= rd_prefetch_addr;
                        rd_active_len     <= rd_prefetch_len;
                        rd_active_size    <= rd_prefetch_size;
                        rd_active_burst   <= rd_prefetch_burst;
                        rd_beats_left     <= {1'b0, rd_prefetch_len} + 1'b1;
                        rd_prefetch_valid <= 1'b0;
                    end else if (rd_direct_to_prefetch) begin
                        rd_active_valid <= 1'b1;
                        rd_active_id    <= S_AXI_ARID;
                        rd_active_addr  <= S_AXI_ARADDR;
                        rd_active_len   <= S_AXI_ARLEN;
                        rd_active_size  <= S_AXI_ARSIZE;
                        rd_active_burst <= S_AXI_ARBURST;
                        rd_beats_left   <= {1'b0, S_AXI_ARLEN} + 1'b1;
                    end else if (rd_fifo_pop_to_prefetch) begin
                        rd_active_valid <= 1'b1;
                        rd_active_id    <= rd_req_id[rd_req_rd_ptr];
                        rd_active_addr  <= rd_req_addr[rd_req_rd_ptr];
                        rd_active_len   <= rd_req_len[rd_req_rd_ptr];
                        rd_active_size  <= rd_req_size[rd_req_rd_ptr];
                        rd_active_burst <= rd_req_burst[rd_req_rd_ptr];
                        rd_beats_left   <= {1'b0, rd_req_len[rd_req_rd_ptr]} + 1'b1;
                    end else begin
                        rd_active_valid <= 1'b0;
                        rd_beats_left   <= '0;
                    end
                end else begin
                    rd_active_addr <= axi_next_addr(rd_active_addr, rd_active_burst, rd_active_size, rd_active_len);
                    rd_beats_left  <= rd_beats_left - 1'b1;
                end
            end else if (!rd_active_valid && rd_prefetch_valid) begin
                rd_active_valid   <= 1'b1;
                rd_active_id      <= rd_prefetch_id;
                rd_active_addr    <= rd_prefetch_addr;
                rd_active_len     <= rd_prefetch_len;
                rd_active_size    <= rd_prefetch_size;
                rd_active_burst   <= rd_prefetch_burst;
                rd_beats_left     <= {1'b0, rd_prefetch_len} + 1'b1;
                rd_prefetch_valid <= 1'b0;
            end

            if (wr_fire) begin
                if (wr_fire_last) begin
                    if (wr_prefetch_valid) begin
                        wr_active_valid   <= 1'b1;
                        wr_active_id      <= wr_prefetch_id;
                        wr_active_addr    <= wr_prefetch_addr;
                        wr_active_len     <= wr_prefetch_len;
                        wr_active_size    <= wr_prefetch_size;
                        wr_active_burst   <= wr_prefetch_burst;
                        wr_beats_left     <= {1'b0, wr_prefetch_len} + 1'b1;
                        wr_prefetch_valid <= 1'b0;
                    end else if (wr_direct_to_prefetch) begin
                        wr_active_valid <= 1'b1;
                        wr_active_id    <= S_AXI_AWID;
                        wr_active_addr  <= S_AXI_AWADDR;
                        wr_active_len   <= S_AXI_AWLEN;
                        wr_active_size  <= S_AXI_AWSIZE;
                        wr_active_burst <= S_AXI_AWBURST;
                        wr_beats_left   <= {1'b0, S_AXI_AWLEN} + 1'b1;
                    end else if (wr_fifo_pop_to_prefetch) begin
                        wr_active_valid <= 1'b1;
                        wr_active_id    <= wr_req_id[wr_req_rd_ptr];
                        wr_active_addr  <= wr_req_addr[wr_req_rd_ptr];
                        wr_active_len   <= wr_req_len[wr_req_rd_ptr];
                        wr_active_size  <= wr_req_size[wr_req_rd_ptr];
                        wr_active_burst <= wr_req_burst[wr_req_rd_ptr];
                        wr_beats_left   <= {1'b0, wr_req_len[wr_req_rd_ptr]} + 1'b1;
                    end else begin
                        wr_active_valid <= 1'b0;
                        wr_beats_left   <= '0;
                    end
                end else begin
                    wr_active_addr <= axi_next_addr(wr_active_addr, wr_active_burst, wr_active_size, wr_active_len);
                    wr_beats_left  <= wr_beats_left - 1'b1;
                end
            end else if (!wr_active_valid && wr_prefetch_valid) begin
                wr_active_valid   <= 1'b1;
                wr_active_id      <= wr_prefetch_id;
                wr_active_addr    <= wr_prefetch_addr;
                wr_active_len     <= wr_prefetch_len;
                wr_active_size    <= wr_prefetch_size;
                wr_active_burst   <= wr_prefetch_burst;
                wr_beats_left     <= {1'b0, wr_prefetch_len} + 1'b1;
                wr_prefetch_valid <= 1'b0;
            end
        end
    end

endmodule
