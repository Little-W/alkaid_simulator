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
    parameter ADDR_WIDTH = 16,  // 地址宽度参数
    parameter DATA_WIDTH = 32,  // 数据宽度参数

    // AXI接口参数
    parameter integer C_S_AXI_ID_WIDTH   = 4,   // AXI ID宽度
    parameter integer C_S_AXI_DATA_WIDTH = 32,  // AXI数据宽度
    parameter integer C_S_AXI_ADDR_WIDTH = 16   // AXI地址宽度
) (
    // 全局时钟和复位信号
    input wire S_AXI_ACLK,
    input wire S_AXI_ARESETN,

    // AXI写地址通道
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

    // AXI写数据通道
    input  wire [    C_S_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                              S_AXI_WLAST,
    input  wire                              S_AXI_WVALID,
    output wire                              S_AXI_WREADY,

    // AXI写响应通道
    output wire [C_S_AXI_ID_WIDTH-1:0] S_AXI_BID,
    output wire [                 1:0] S_AXI_BRESP,
    output wire                        S_AXI_BVALID,
    input  wire                        S_AXI_BREADY,

    // AXI读地址通道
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

    // AXI读数据通道
    output wire [  C_S_AXI_ID_WIDTH-1:0] S_AXI_RID,
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                   1:0] S_AXI_RRESP,
    output wire                          S_AXI_RLAST,
    output wire                          S_AXI_RVALID,
    input  wire                          S_AXI_RREADY,

    // RAM接口信号
    output wire [ADDR_WIDTH-1:0] ram_waddr,
    output wire [ADDR_WIDTH-1:0] ram_raddr,
    output wire [DATA_WIDTH-1:0] ram_wdata,
    output wire [           3:0] ram_we_mask,
    output wire                  ram_we,
    input  wire [DATA_WIDTH-1:0] ram_rdata
);

    // ADDR_LSB用于字节寻址转换为字寻址
    localparam integer ADDR_LSB = (C_S_AXI_DATA_WIDTH / 32) + 1;

    // 定义FIFO深度和指针位宽
    localparam integer FIFO_DEPTH = 4;
    localparam integer PTR_WIDTH = $clog2(FIFO_DEPTH);
    localparam integer BEAT_CNT_WIDTH = 9;

    function automatic [C_S_AXI_ADDR_WIDTH-1:0] axi_next_addr;
        input [C_S_AXI_ADDR_WIDTH-1:0] addr;
        input [1:0] burst;
        input [2:0] size;
        input [7:0] burst_len;
        reg [C_S_AXI_ADDR_WIDTH-1:0] beat_bytes;
        reg [C_S_AXI_ADDR_WIDTH-1:0] burst_bytes;
        reg [C_S_AXI_ADDR_WIDTH-1:0] wrap_mask;
        reg [C_S_AXI_ADDR_WIDTH-1:0] wrap_base;
        begin
            beat_bytes = {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1} << size;
            case (burst)
                2'b00: axi_next_addr = addr;
                2'b01: axi_next_addr = addr + beat_bytes;
                2'b10: begin
                    burst_bytes = beat_bytes * (burst_len + 8'd1);
                    wrap_mask = burst_bytes - {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1};
                    wrap_base = addr & ~wrap_mask;
                    axi_next_addr = wrap_base | ((addr + beat_bytes) & wrap_mask);
                end
                default: axi_next_addr = addr + beat_bytes;
            endcase
        end
    endfunction

    // 读请求等待队列（outstanding AR）
    reg [PTR_WIDTH-1:0] rfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] rfifo_wr_ptr;
    reg [PTR_WIDTH:0] rd_fifo_count;
    reg [C_S_AXI_ID_WIDTH-1:0] fifo_arid[0:FIFO_DEPTH-1];
    reg [C_S_AXI_ADDR_WIDTH-1:0] fifo_araddr[0:FIFO_DEPTH-1];
    reg [C_S_AXI_ADDR_WIDTH-1:0] fifo_arnext_addr[0:FIFO_DEPTH-1];
    reg [7:0] fifo_arlen[0:FIFO_DEPTH-1];
    reg [2:0] fifo_arsize[0:FIFO_DEPTH-1];
    reg [1:0] fifo_arburst[0:FIFO_DEPTH-1];
    reg [BEAT_CNT_WIDTH-1:0] fifo_arbeats_left[0:FIFO_DEPTH-1];
    wire rd_fifo_full = (rd_fifo_count == FIFO_DEPTH - 1);

    // 读活动事务
    reg rd_active;
    reg [C_S_AXI_ID_WIDTH-1:0] rd_active_id;
    reg [C_S_AXI_ADDR_WIDTH-1:0] rd_active_addr;
    reg [C_S_AXI_ADDR_WIDTH-1:0] rd_active_next_addr;
    reg [7:0] rd_active_len;
    reg [2:0] rd_active_size;
    reg [1:0] rd_active_burst;
    reg [BEAT_CNT_WIDTH-1:0] rd_active_beats_left;

    // RAM返回的1拍元数据
    reg rd_return_valid;
    reg [C_S_AXI_ID_WIDTH-1:0] rd_return_id;
    reg rd_return_last;

    // 读数据FIFO
    reg [PTR_WIDTH-1:0] rdata_fifo_rd_ptr;
    reg [PTR_WIDTH-1:0] rdata_fifo_wr_ptr;
    reg [PTR_WIDTH:0] rdata_fifo_count;
    reg [C_S_AXI_DATA_WIDTH-1:0] rdata_fifo[0:FIFO_DEPTH-1];
    reg [C_S_AXI_ID_WIDTH-1:0] rdata_fifo_rid[0:FIFO_DEPTH-1];
    reg rdata_fifo_last[0:FIFO_DEPTH-1];
    wire rdata_fifo_full = (rdata_fifo_count == FIFO_DEPTH - 1);

    // 写请求等待队列（outstanding AW）
    reg [PTR_WIDTH-1:0] wfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] wfifo_wr_ptr;
    reg [PTR_WIDTH:0] wr_fifo_count;
    reg [C_S_AXI_ID_WIDTH-1:0] wr_fifo_id[0:FIFO_DEPTH-1];
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_fifo_addr[0:FIFO_DEPTH-1];
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_fifo_next_addr[0:FIFO_DEPTH-1];
    reg [7:0] wr_fifo_len[0:FIFO_DEPTH-1];
    reg [2:0] wr_fifo_size[0:FIFO_DEPTH-1];
    reg [1:0] wr_fifo_burst[0:FIFO_DEPTH-1];
    reg [BEAT_CNT_WIDTH-1:0] wr_fifo_beats_left[0:FIFO_DEPTH-1];
    wire wfifo_full = (wr_fifo_count == FIFO_DEPTH - 1);

    // 写活动事务
    reg wr_active;
    reg [C_S_AXI_ID_WIDTH-1:0] wr_active_id;
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_active_addr;
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_active_next_addr;
    reg [7:0] wr_active_len;
    reg [2:0] wr_active_size;
    reg [1:0] wr_active_burst;
    reg [BEAT_CNT_WIDTH-1:0] wr_active_beats_left;

    // 写响应FIFO
    reg [PTR_WIDTH-1:0] bfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] bfifo_wr_ptr;
    reg [PTR_WIDTH:0] bfifo_count;
    reg [C_S_AXI_ID_WIDTH-1:0] bfifo_id[0:FIFO_DEPTH-1];
    reg [1:0] bfifo_resp[0:FIFO_DEPTH-1];
    reg bfifo_valid[0:FIFO_DEPTH-1];

    wire bfifo_full = (bfifo_count == FIFO_DEPTH - 1);

    wire ar_hsk;
    wire aw_hsk;
    wire w_hsk;

    wire ar_to_active;
    wire ar_to_queue;
    wire rd_issue_from_active;
    wire rd_issue_from_ar;
    wire rd_issue;

    wire [C_S_AXI_ID_WIDTH-1:0] rd_issue_id;
    wire [C_S_AXI_ADDR_WIDTH-1:0] rd_issue_addr;
    wire [C_S_AXI_ADDR_WIDTH-1:0] rd_issue_next_addr;
    wire [7:0] rd_issue_len;
    wire [2:0] rd_issue_size;
    wire [1:0] rd_issue_burst;
    wire [BEAT_CNT_WIDTH-1:0] rd_issue_beats_left;
    wire rd_issue_last;

    wire aw_to_active;
    wire aw_to_queue;
    wire wr_have_context;
    wire [C_S_AXI_ID_WIDTH-1:0] wr_issue_id;
    wire [C_S_AXI_ADDR_WIDTH-1:0] wr_issue_addr;
    wire [C_S_AXI_ADDR_WIDTH-1:0] wr_issue_next_addr;
    wire [7:0] wr_issue_len;
    wire [2:0] wr_issue_size;
    wire [1:0] wr_issue_burst;
    wire [BEAT_CNT_WIDTH-1:0] wr_issue_beats_left;
    wire wr_issue_last;

    wire rdata_fifo_push;
    wire rdata_fifo_pop;
    wire [1:0] rdata_fifo_op;

    wire [C_S_AXI_ID_WIDTH-1:0] bvalid_id;
    wire bvalid;
    wire [1:0] bvalid_resp;
    wire [1:0] bfifo_op;

    assign S_AXI_ARREADY = rd_active ? !rd_fifo_full : 1'b1;
    assign S_AXI_AWREADY = wr_active ? !wfifo_full : 1'b1;

    assign ar_hsk = S_AXI_ARVALID && S_AXI_ARREADY;
    assign aw_hsk = S_AXI_AWVALID && S_AXI_AWREADY;

    assign ar_to_active = ar_hsk && !rd_active;
    assign ar_to_queue = ar_hsk && rd_active;

    assign rd_issue_from_active = rd_active && !rdata_fifo_full;
    assign rd_issue_from_ar = ar_to_active && !rdata_fifo_full;
    assign rd_issue = rd_issue_from_active || rd_issue_from_ar;

    assign rd_issue_id = rd_issue_from_active ? rd_active_id : S_AXI_ARID;
    assign rd_issue_addr = rd_issue_from_active ? rd_active_addr : S_AXI_ARADDR;
    assign rd_issue_next_addr = rd_issue_from_active ? rd_active_next_addr :
                                axi_next_addr(S_AXI_ARADDR, S_AXI_ARBURST, S_AXI_ARSIZE, S_AXI_ARLEN);
    assign rd_issue_len = rd_issue_from_active ? rd_active_len : S_AXI_ARLEN;
    assign rd_issue_size = rd_issue_from_active ? rd_active_size : S_AXI_ARSIZE;
    assign rd_issue_burst = rd_issue_from_active ? rd_active_burst : S_AXI_ARBURST;
    assign rd_issue_beats_left = rd_issue_from_active ? rd_active_beats_left : ({1'b0, S_AXI_ARLEN} + 9'd1);
    assign rd_issue_last = (rd_issue_beats_left == 9'd1);

    assign aw_to_active = aw_hsk && !wr_active;
    assign aw_to_queue = aw_hsk && wr_active;
    assign wr_have_context = wr_active || aw_to_active;

    assign S_AXI_WREADY = wr_have_context;
    assign w_hsk = S_AXI_WVALID && S_AXI_WREADY;

    assign wr_issue_id = wr_active ? wr_active_id : S_AXI_AWID;
    assign wr_issue_addr = wr_active ? wr_active_addr : S_AXI_AWADDR;
    assign wr_issue_next_addr = wr_active ? wr_active_next_addr :
                                axi_next_addr(S_AXI_AWADDR, S_AXI_AWBURST, S_AXI_AWSIZE, S_AXI_AWLEN);
    assign wr_issue_len = wr_active ? wr_active_len : S_AXI_AWLEN;
    assign wr_issue_size = wr_active ? wr_active_size : S_AXI_AWSIZE;
    assign wr_issue_burst = wr_active ? wr_active_burst : S_AXI_AWBURST;
    assign wr_issue_beats_left = wr_active ? wr_active_beats_left : ({1'b0, S_AXI_AWLEN} + 9'd1);
    assign wr_issue_last = (wr_issue_beats_left == 9'd1);

    // 读数据FIFO操作控制: {push, pop}
    assign rdata_fifo_push = rd_return_valid && (!S_AXI_RREADY || (rdata_fifo_count > 0));
    assign rdata_fifo_pop = (rdata_fifo_count > 0) && S_AXI_RVALID && S_AXI_RREADY;
    assign rdata_fifo_op = {rdata_fifo_push, rdata_fifo_pop};

    // 写响应
    assign bvalid = w_hsk && wr_issue_last;
    assign bvalid_id = wr_issue_id;
    assign bvalid_resp = 2'b00;

    // 写响应FIFO操作控制: {push, pop}
    assign bfifo_op = {
        bvalid && (!S_AXI_BREADY || (bfifo_count > 0)),
        S_AXI_BREADY && S_AXI_BVALID
    };

    // AXI读数据通道：保留单拍旁路，burst=1不会增加延迟
    assign S_AXI_RVALID = (rdata_fifo_count > 0) || rd_return_valid;
    assign S_AXI_RID = (rdata_fifo_count > 0) ? rdata_fifo_rid[rdata_fifo_rd_ptr] : rd_return_id;
    assign S_AXI_RRESP = 2'b00;
    assign S_AXI_RLAST = (rdata_fifo_count > 0) ? rdata_fifo_last[rdata_fifo_rd_ptr] : rd_return_last;
    assign S_AXI_RDATA = (rdata_fifo_count > 0) ? rdata_fifo[rdata_fifo_rd_ptr] : ram_rdata;

    // 写响应输出选择：优先输出FIFO内容
    assign S_AXI_BVALID = (bfifo_count > 0) ? bfifo_valid[bfifo_rd_ptr] : bvalid;
    assign S_AXI_BID = (bfifo_count > 0) ? bfifo_id[bfifo_rd_ptr] : bvalid_id;
    assign S_AXI_BRESP = (bfifo_count > 0) ? bfifo_resp[bfifo_rd_ptr] : bvalid_resp;

    // RAM接口连接
    assign ram_raddr = rd_issue ? rd_issue_addr[ADDR_WIDTH-1:0] : {ADDR_WIDTH{1'b0}};
    assign ram_waddr = wr_have_context ? wr_issue_addr[ADDR_WIDTH-1:0] : {ADDR_WIDTH{1'b0}};
    assign ram_wdata = S_AXI_WDATA;
    assign ram_we_mask = S_AXI_WSTRB;
    assign ram_we = w_hsk;

    // 读地址/事务管理
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            rfifo_rd_ptr <= 0;
            rfifo_wr_ptr <= 0;
            rd_fifo_count <= 0;

            rd_active <= 1'b0;
            rd_active_id <= '0;
            rd_active_addr <= '0;
            rd_active_next_addr <= '0;
            rd_active_len <= '0;
            rd_active_size <= '0;
            rd_active_burst <= '0;
            rd_active_beats_left <= '0;

            rd_return_valid <= 1'b0;
            rd_return_id <= '0;
            rd_return_last <= 1'b0;
        end else begin
            rd_return_valid <= rd_issue;
            if (rd_issue) begin
                rd_return_id <= rd_issue_id;
                rd_return_last <= rd_issue_last;
            end

            if (ar_to_queue) begin
                fifo_arid[rfifo_wr_ptr] <= S_AXI_ARID;
                fifo_araddr[rfifo_wr_ptr] <= S_AXI_ARADDR;
                fifo_arnext_addr[rfifo_wr_ptr] <= axi_next_addr(
                    S_AXI_ARADDR,
                    S_AXI_ARBURST,
                    S_AXI_ARSIZE,
                    S_AXI_ARLEN
                );
                fifo_arlen[rfifo_wr_ptr] <= S_AXI_ARLEN;
                fifo_arsize[rfifo_wr_ptr] <= S_AXI_ARSIZE;
                fifo_arburst[rfifo_wr_ptr] <= S_AXI_ARBURST;
                fifo_arbeats_left[rfifo_wr_ptr] <= {1'b0, S_AXI_ARLEN} + 9'd1;
                rfifo_wr_ptr <= rfifo_wr_ptr + 1'd1;
                rd_fifo_count <= rd_fifo_count + 1'd1;
            end

            if (!rd_active && !ar_to_active && (rd_fifo_count > 0)) begin
                rd_active <= 1'b1;
                rd_active_id <= fifo_arid[rfifo_rd_ptr];
                rd_active_addr <= fifo_araddr[rfifo_rd_ptr];
                rd_active_next_addr <= fifo_arnext_addr[rfifo_rd_ptr];
                rd_active_len <= fifo_arlen[rfifo_rd_ptr];
                rd_active_size <= fifo_arsize[rfifo_rd_ptr];
                rd_active_burst <= fifo_arburst[rfifo_rd_ptr];
                rd_active_beats_left <= fifo_arbeats_left[rfifo_rd_ptr];
                rfifo_rd_ptr <= rfifo_rd_ptr + 1'd1;
                rd_fifo_count <= rd_fifo_count - 1'd1;
            end

            if (ar_to_active) begin
                if (rd_issue_from_ar) begin
                    if (rd_issue_last) begin
                        rd_active <= 1'b0;
                    end else begin
                        rd_active <= 1'b1;
                        rd_active_id <= S_AXI_ARID;
                        rd_active_addr <= rd_issue_next_addr;
                        rd_active_next_addr <= axi_next_addr(
                            rd_issue_next_addr,
                            S_AXI_ARBURST,
                            S_AXI_ARSIZE,
                            S_AXI_ARLEN
                        );
                        rd_active_len <= S_AXI_ARLEN;
                        rd_active_size <= S_AXI_ARSIZE;
                        rd_active_burst <= S_AXI_ARBURST;
                        rd_active_beats_left <= ({1'b0, S_AXI_ARLEN} + 9'd1) - 9'd1;
                    end
                end else begin
                    rd_active <= 1'b1;
                    rd_active_id <= S_AXI_ARID;
                    rd_active_addr <= S_AXI_ARADDR;
                    rd_active_next_addr <= axi_next_addr(
                        S_AXI_ARADDR,
                        S_AXI_ARBURST,
                        S_AXI_ARSIZE,
                        S_AXI_ARLEN
                    );
                    rd_active_len <= S_AXI_ARLEN;
                    rd_active_size <= S_AXI_ARSIZE;
                    rd_active_burst <= S_AXI_ARBURST;
                    rd_active_beats_left <= {1'b0, S_AXI_ARLEN} + 9'd1;
                end
            end

            if (rd_issue_from_active) begin
                if (rd_issue_last) begin
                    rd_active <= 1'b0;
                end else begin
                    rd_active_addr <= rd_issue_next_addr;
                    rd_active_next_addr <= axi_next_addr(
                        rd_issue_next_addr,
                        rd_issue_burst,
                        rd_issue_size,
                        rd_issue_len
                    );
                    rd_active_beats_left <= rd_issue_beats_left - 9'd1;
                end
            end
        end
    end

    // 读数据FIFO处理逻辑
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            rdata_fifo_rd_ptr <= 0;
            rdata_fifo_wr_ptr <= 0;
            rdata_fifo_count <= 0;
        end else begin
            case (rdata_fifo_op)
                2'b10: begin
                    rdata_fifo[rdata_fifo_wr_ptr] <= ram_rdata;
                    rdata_fifo_rid[rdata_fifo_wr_ptr] <= rd_return_id;
                    rdata_fifo_last[rdata_fifo_wr_ptr] <= rd_return_last;
                    rdata_fifo_wr_ptr <= rdata_fifo_wr_ptr + 1'd1;
                    rdata_fifo_count <= rdata_fifo_count + 1'd1;
                end
                2'b01: begin
                    rdata_fifo_rd_ptr <= rdata_fifo_rd_ptr + 1'd1;
                    rdata_fifo_count <= rdata_fifo_count - 1'd1;
                end
                2'b11: begin
                    rdata_fifo[rdata_fifo_wr_ptr] <= ram_rdata;
                    rdata_fifo_rid[rdata_fifo_wr_ptr] <= rd_return_id;
                    rdata_fifo_last[rdata_fifo_wr_ptr] <= rd_return_last;
                    rdata_fifo_wr_ptr <= rdata_fifo_wr_ptr + 1'd1;
                    rdata_fifo_rd_ptr <= rdata_fifo_rd_ptr + 1'd1;
                end
                default: begin
                end
            endcase
        end
    end

    // 写地址/事务管理
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            wfifo_rd_ptr <= 0;
            wfifo_wr_ptr <= 0;
            wr_fifo_count <= 0;

            wr_active <= 1'b0;
            wr_active_id <= '0;
            wr_active_addr <= '0;
            wr_active_next_addr <= '0;
            wr_active_len <= '0;
            wr_active_size <= '0;
            wr_active_burst <= '0;
            wr_active_beats_left <= '0;
        end else begin
            if (aw_to_queue) begin
                wr_fifo_id[wfifo_wr_ptr] <= S_AXI_AWID;
                wr_fifo_addr[wfifo_wr_ptr] <= S_AXI_AWADDR;
                wr_fifo_next_addr[wfifo_wr_ptr] <= axi_next_addr(
                    S_AXI_AWADDR,
                    S_AXI_AWBURST,
                    S_AXI_AWSIZE,
                    S_AXI_AWLEN
                );
                wr_fifo_len[wfifo_wr_ptr] <= S_AXI_AWLEN;
                wr_fifo_size[wfifo_wr_ptr] <= S_AXI_AWSIZE;
                wr_fifo_burst[wfifo_wr_ptr] <= S_AXI_AWBURST;
                wr_fifo_beats_left[wfifo_wr_ptr] <= {1'b0, S_AXI_AWLEN} + 9'd1;
                wfifo_wr_ptr <= wfifo_wr_ptr + 1'd1;
                wr_fifo_count <= wr_fifo_count + 1'd1;
            end

            if (!wr_active && !aw_to_active && (wr_fifo_count > 0)) begin
                wr_active <= 1'b1;
                wr_active_id <= wr_fifo_id[wfifo_rd_ptr];
                wr_active_addr <= wr_fifo_addr[wfifo_rd_ptr];
                wr_active_next_addr <= wr_fifo_next_addr[wfifo_rd_ptr];
                wr_active_len <= wr_fifo_len[wfifo_rd_ptr];
                wr_active_size <= wr_fifo_size[wfifo_rd_ptr];
                wr_active_burst <= wr_fifo_burst[wfifo_rd_ptr];
                wr_active_beats_left <= wr_fifo_beats_left[wfifo_rd_ptr];
                wfifo_rd_ptr <= wfifo_rd_ptr + 1'd1;
                wr_fifo_count <= wr_fifo_count - 1'd1;
            end

            if (aw_to_active) begin
                if (w_hsk) begin
                    if (wr_issue_last) begin
                        wr_active <= 1'b0;
                    end else begin
                        wr_active <= 1'b1;
                        wr_active_id <= S_AXI_AWID;
                        wr_active_addr <= wr_issue_next_addr;
                        wr_active_next_addr <= axi_next_addr(
                            wr_issue_next_addr,
                            S_AXI_AWBURST,
                            S_AXI_AWSIZE,
                            S_AXI_AWLEN
                        );
                        wr_active_len <= S_AXI_AWLEN;
                        wr_active_size <= S_AXI_AWSIZE;
                        wr_active_burst <= S_AXI_AWBURST;
                        wr_active_beats_left <= ({1'b0, S_AXI_AWLEN} + 9'd1) - 9'd1;
                    end
                end else begin
                    wr_active <= 1'b1;
                    wr_active_id <= S_AXI_AWID;
                    wr_active_addr <= S_AXI_AWADDR;
                    wr_active_next_addr <= axi_next_addr(
                        S_AXI_AWADDR,
                        S_AXI_AWBURST,
                        S_AXI_AWSIZE,
                        S_AXI_AWLEN
                    );
                    wr_active_len <= S_AXI_AWLEN;
                    wr_active_size <= S_AXI_AWSIZE;
                    wr_active_burst <= S_AXI_AWBURST;
                    wr_active_beats_left <= {1'b0, S_AXI_AWLEN} + 9'd1;
                end
            end

            if (wr_active && w_hsk) begin
                if (wr_issue_last) begin
                    wr_active <= 1'b0;
                end else begin
                    wr_active_addr <= wr_issue_next_addr;
                    wr_active_next_addr <= axi_next_addr(
                        wr_issue_next_addr,
                        wr_issue_burst,
                        wr_issue_size,
                        wr_issue_len
                    );
                    wr_active_beats_left <= wr_issue_beats_left - 9'd1;
                end
            end
        end
    end

    // 写响应FIFO推入/弹出逻辑
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            bfifo_rd_ptr <= 0;
            bfifo_wr_ptr <= 0;
            bfifo_count <= 0;
        end else begin
            case (bfifo_op)
                2'b10: begin
                    bfifo_id[bfifo_wr_ptr] <= bvalid_id;
                    bfifo_resp[bfifo_wr_ptr] <= bvalid_resp;
                    bfifo_valid[bfifo_wr_ptr] <= 1'b1;
                    bfifo_wr_ptr <= bfifo_wr_ptr + 1'd1;
                    bfifo_count <= bfifo_count + 1'd1;
                end
                2'b01: begin
                    bfifo_valid[bfifo_rd_ptr] <= 1'b0;
                    bfifo_rd_ptr <= bfifo_rd_ptr + 1'd1;
                    bfifo_count <= bfifo_count - 1'd1;
                end
                2'b11: begin
                    bfifo_id[bfifo_wr_ptr] <= bvalid_id;
                    bfifo_resp[bfifo_wr_ptr] <= bvalid_resp;
                    bfifo_valid[bfifo_wr_ptr] <= 1'b1;
                    bfifo_wr_ptr <= bfifo_wr_ptr + 1'd1;
                    bfifo_valid[bfifo_rd_ptr] <= 1'b0;
                    bfifo_rd_ptr <= bfifo_rd_ptr + 1'd1;
                end
                default: begin
                end
            endcase
        end
    end

endmodule
