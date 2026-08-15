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

// 只读缓存前端未命中并行度在 elaboration 时选择，两个实现不共享状态
module axi_lite_read_cache #(
    parameter bit ENABLE_MISS_OVERLAP = 1'b0,
    parameter int CACHE_WAYS            = 1,
    parameter int CACHE_ENTRIES         = 64,
    parameter int C_AXI_DATA_WIDTH      = 32,
    parameter int C_AXI_ADDR_WIDTH      = 32,
    parameter int CACHE_ADDR_WIDTH      = 18,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0
) (
    input wire clk,
    input wire rst_n,
    input wire invalidate_i,

    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                 2:0] S_AXI_ARPROT,
    input  wire                       S_AXI_ARVALID,
    output wire                       S_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                 1:0] S_AXI_RRESP,
    output wire                       S_AXI_RVALID,
    input  wire                       S_AXI_RREADY,

    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                 2:0] M_AXI_ARPROT,
    output wire                       M_AXI_ARVALID,
    input  wire                       M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                 1:0] M_AXI_RRESP,
    input  wire                       M_AXI_RVALID,
    output wire                       M_AXI_RREADY
);
    generate
        if (ENABLE_MISS_OVERLAP) begin : gen_miss_overlap
            axi_lite_read_cache_overlap #(
                .CACHE_WAYS       (CACHE_WAYS),
                .CACHE_ENTRIES    (CACHE_ENTRIES),
                .C_AXI_DATA_WIDTH (C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH (C_AXI_ADDR_WIDTH),
                .CACHE_ADDR_WIDTH (CACHE_ADDR_WIDTH),
                .CACHE_BASE_ADDR  (CACHE_BASE_ADDR)
            ) u_overlap (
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
        end else begin : gen_single_miss
            axi_lite_read_cache_single #(
                .CACHE_WAYS       (CACHE_WAYS),
                .CACHE_ENTRIES    (CACHE_ENTRIES),
                .C_AXI_DATA_WIDTH (C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH (C_AXI_ADDR_WIDTH),
                .CACHE_ADDR_WIDTH (CACHE_ADDR_WIDTH),
                .CACHE_BASE_ADDR  (CACHE_BASE_ADDR)
            ) u_single (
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
        end
    endgenerate
endmodule
