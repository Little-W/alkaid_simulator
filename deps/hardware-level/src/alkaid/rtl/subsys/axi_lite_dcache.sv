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

// AXI-Lite 可选缓存的通用入口顶层 generate 在 elaboration 时选择直通、
// 只读缓存或读写直写缓存，使关闭功能的配置不展开缓存状态和存储阵列
module axi_lite_cache #(
    parameter bit ENABLE_CACHE              = 1'b0,
    parameter bit READ_ONLY                 = 1'b0,
    parameter bit ENABLE_READ_MISS_OVERLAP  = 1'b0,
    parameter int CACHE_WAYS                = 1,
    parameter int CACHE_ENTRIES             = 64,
    parameter int C_AXI_DATA_WIDTH          = 32,
    parameter int C_AXI_ADDR_WIDTH          = 32,
    parameter int CACHE_ADDR_WIDTH          = 18,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0
) (
    input wire clk,
    input wire rst_n,
    // 未命中等待期间的返回仍会交付，但 invalidate 阻止其重新写入缓存
    input wire invalidate_i,

    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [                 2:0]     S_AXI_AWPROT,
    input  wire                           S_AXI_AWVALID,
    output wire                           S_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                           S_AXI_WVALID,
    output wire                           S_AXI_WREADY,
    output wire [                 1:0]     S_AXI_BRESP,
    output wire                           S_AXI_BVALID,
    input  wire                           S_AXI_BREADY,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire [                 2:0]     S_AXI_ARPROT,
    input  wire                           S_AXI_ARVALID,
    output wire                           S_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [                 1:0]     S_AXI_RRESP,
    output wire                           S_AXI_RVALID,
    input  wire                           S_AXI_RREADY,
    // 上层只将该信号用于 DTCM 缓存命中的一拍读取提前完成
    output wire                           S_AXI_READ_HIT_O,

    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_AWADDR,
    output wire [                 2:0]     M_AXI_AWPROT,
    output wire                           M_AXI_AWVALID,
    input  wire                           M_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                           M_AXI_WVALID,
    input  wire                           M_AXI_WREADY,
    input  wire [                 1:0]     M_AXI_BRESP,
    input  wire                           M_AXI_BVALID,
    output wire                           M_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,
    output wire [                 2:0]     M_AXI_ARPROT,
    output wire                           M_AXI_ARVALID,
    input  wire                           M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_RDATA,
    input  wire [                 1:0]     M_AXI_RRESP,
    input  wire                           M_AXI_RVALID,
    output wire                           M_AXI_RREADY
);
    generate
        if (!ENABLE_CACHE) begin : gen_bypass
            assign M_AXI_AWADDR  = S_AXI_AWADDR;
            assign M_AXI_AWPROT  = S_AXI_AWPROT;
            assign M_AXI_AWVALID = S_AXI_AWVALID;
            assign S_AXI_AWREADY = M_AXI_AWREADY;
            assign M_AXI_WDATA   = S_AXI_WDATA;
            assign M_AXI_WSTRB   = S_AXI_WSTRB;
            assign M_AXI_WVALID  = S_AXI_WVALID;
            assign S_AXI_WREADY  = M_AXI_WREADY;
            assign S_AXI_BRESP   = M_AXI_BRESP;
            assign S_AXI_BVALID  = M_AXI_BVALID;
            assign M_AXI_BREADY  = S_AXI_BREADY;
            assign M_AXI_ARADDR  = S_AXI_ARADDR;
            assign M_AXI_ARPROT  = S_AXI_ARPROT;
            assign M_AXI_ARVALID = S_AXI_ARVALID;
            assign S_AXI_ARREADY = M_AXI_ARREADY;
            assign S_AXI_RDATA   = M_AXI_RDATA;
            assign S_AXI_RRESP   = M_AXI_RRESP;
            assign S_AXI_RVALID  = M_AXI_RVALID;
            assign M_AXI_RREADY  = S_AXI_RREADY;
            // 关闭 DCache 时，DTCM 读取沿原有直达路径在一个周期后返回
            assign S_AXI_READ_HIT_O = 1'b1;
        end else if (READ_ONLY) begin : gen_read_only_cache
            // 只读缓存不持有写侧状态，所有写通道完整直通
            assign M_AXI_AWADDR  = S_AXI_AWADDR;
            assign M_AXI_AWPROT  = S_AXI_AWPROT;
            assign M_AXI_AWVALID = S_AXI_AWVALID;
            assign S_AXI_AWREADY = M_AXI_AWREADY;
            assign M_AXI_WDATA   = S_AXI_WDATA;
            assign M_AXI_WSTRB   = S_AXI_WSTRB;
            assign M_AXI_WVALID  = S_AXI_WVALID;
            assign S_AXI_WREADY  = M_AXI_WREADY;
            assign S_AXI_BRESP   = M_AXI_BRESP;
            assign S_AXI_BVALID  = M_AXI_BVALID;
            assign M_AXI_BREADY  = S_AXI_BREADY;
            // 只读 ICache 不允许触发 LSU 的 DTCM 读取提前完成
            assign S_AXI_READ_HIT_O = 1'b0;

            axi_lite_read_cache #(
                .ENABLE_MISS_OVERLAP(ENABLE_READ_MISS_OVERLAP),
                .CACHE_WAYS         (CACHE_WAYS),
                .CACHE_ENTRIES       (CACHE_ENTRIES),
                .C_AXI_DATA_WIDTH    (C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH    (C_AXI_ADDR_WIDTH),
                .CACHE_ADDR_WIDTH    (CACHE_ADDR_WIDTH),
                .CACHE_BASE_ADDR     (CACHE_BASE_ADDR)
            ) u_read_cache (
                .clk          (clk),
                .rst_n        (rst_n),
                .invalidate_i (invalidate_i),
                .S_AXI_ARADDR (S_AXI_ARADDR),
                .S_AXI_ARPROT (S_AXI_ARPROT),
                .S_AXI_ARVALID(S_AXI_ARVALID),
                .S_AXI_ARREADY(S_AXI_ARREADY),
                .S_AXI_RDATA  (S_AXI_RDATA),
                .S_AXI_RRESP  (S_AXI_RRESP),
                .S_AXI_RVALID (S_AXI_RVALID),
                .S_AXI_RREADY (S_AXI_RREADY),
                .M_AXI_ARADDR (M_AXI_ARADDR),
                .M_AXI_ARPROT (M_AXI_ARPROT),
                .M_AXI_ARVALID(M_AXI_ARVALID),
                .M_AXI_ARREADY(M_AXI_ARREADY),
                .M_AXI_RDATA  (M_AXI_RDATA),
                .M_AXI_RRESP  (M_AXI_RRESP),
                .M_AXI_RVALID (M_AXI_RVALID),
                .M_AXI_RREADY (M_AXI_RREADY)
            );
        end else begin : gen_read_write_cache
            axi_lite_cache_rw #(
                .CACHE_ENTRIES    (CACHE_ENTRIES),
                .C_AXI_DATA_WIDTH (C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH (C_AXI_ADDR_WIDTH),
                .CACHE_ADDR_WIDTH (CACHE_ADDR_WIDTH),
                .CACHE_BASE_ADDR  (CACHE_BASE_ADDR)
            ) u_read_write_cache (
                .clk          (clk),
                .rst_n        (rst_n),
                .invalidate_i (invalidate_i),
                .S_AXI_AWADDR (S_AXI_AWADDR),
                .S_AXI_AWPROT (S_AXI_AWPROT),
                .S_AXI_AWVALID(S_AXI_AWVALID),
                .S_AXI_AWREADY(S_AXI_AWREADY),
                .S_AXI_WDATA  (S_AXI_WDATA),
                .S_AXI_WSTRB  (S_AXI_WSTRB),
                .S_AXI_WVALID (S_AXI_WVALID),
                .S_AXI_WREADY (S_AXI_WREADY),
                .S_AXI_BRESP  (S_AXI_BRESP),
                .S_AXI_BVALID (S_AXI_BVALID),
                .S_AXI_BREADY (S_AXI_BREADY),
                .S_AXI_ARADDR (S_AXI_ARADDR),
                .S_AXI_ARPROT (S_AXI_ARPROT),
                .S_AXI_ARVALID(S_AXI_ARVALID),
                .S_AXI_ARREADY(S_AXI_ARREADY),
                .S_AXI_RDATA  (S_AXI_RDATA),
                .S_AXI_RRESP  (S_AXI_RRESP),
                .S_AXI_RVALID (S_AXI_RVALID),
                .S_AXI_RREADY (S_AXI_RREADY),
                .S_AXI_READ_HIT_O(S_AXI_READ_HIT_O),
                .M_AXI_AWADDR (M_AXI_AWADDR),
                .M_AXI_AWPROT (M_AXI_AWPROT),
                .M_AXI_AWVALID(M_AXI_AWVALID),
                .M_AXI_AWREADY(M_AXI_AWREADY),
                .M_AXI_WDATA  (M_AXI_WDATA),
                .M_AXI_WSTRB  (M_AXI_WSTRB),
                .M_AXI_WVALID (M_AXI_WVALID),
                .M_AXI_WREADY (M_AXI_WREADY),
                .M_AXI_BRESP  (M_AXI_BRESP),
                .M_AXI_BVALID (M_AXI_BVALID),
                .M_AXI_BREADY (M_AXI_BREADY),
                .M_AXI_ARADDR (M_AXI_ARADDR),
                .M_AXI_ARPROT (M_AXI_ARPROT),
                .M_AXI_ARVALID(M_AXI_ARVALID),
                .M_AXI_ARREADY(M_AXI_ARREADY),
                .M_AXI_RDATA  (M_AXI_RDATA),
                .M_AXI_RRESP  (M_AXI_RRESP),
                .M_AXI_RVALID (M_AXI_RVALID),
                .M_AXI_RREADY (M_AXI_RREADY)
            );
        end
    endgenerate
endmodule
