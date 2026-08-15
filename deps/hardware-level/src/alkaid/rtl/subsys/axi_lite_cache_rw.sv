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

// 本模块保持 DCache 的原有接口，并把 AXI 控制交给独立的控制模块
module axi_lite_cache_rw #(
    parameter int CACHE_ENTRIES         = 64,
    parameter int C_AXI_DATA_WIDTH      = 32,
    parameter int C_AXI_ADDR_WIDTH      = 32,
    parameter int CACHE_ADDR_WIDTH      = 18,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0
) (
    input wire clk,
    input wire rst_n,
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
    axi_lite_cache_rw_ctrl #(
        .CACHE_ENTRIES(CACHE_ENTRIES),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
        .CACHE_ADDR_WIDTH(CACHE_ADDR_WIDTH),
        .CACHE_BASE_ADDR(CACHE_BASE_ADDR)
    ) u_ctrl (
        .clk,
        .rst_n,
        .invalidate_i,
        .S_AXI_AWADDR,
        .S_AXI_AWPROT,
        .S_AXI_AWVALID,
        .S_AXI_AWREADY,
        .S_AXI_WDATA,
        .S_AXI_WSTRB,
        .S_AXI_WVALID,
        .S_AXI_WREADY,
        .S_AXI_BRESP,
        .S_AXI_BVALID,
        .S_AXI_BREADY,
        .S_AXI_ARADDR,
        .S_AXI_ARPROT,
        .S_AXI_ARVALID,
        .S_AXI_ARREADY,
        .S_AXI_RDATA,
        .S_AXI_RRESP,
        .S_AXI_RVALID,
        .S_AXI_RREADY,
        .S_AXI_READ_HIT_O,
        .M_AXI_AWADDR,
        .M_AXI_AWPROT,
        .M_AXI_AWVALID,
        .M_AXI_AWREADY,
        .M_AXI_WDATA,
        .M_AXI_WSTRB,
        .M_AXI_WVALID,
        .M_AXI_WREADY,
        .M_AXI_BRESP,
        .M_AXI_BVALID,
        .M_AXI_BREADY,
        .M_AXI_ARADDR,
        .M_AXI_ARPROT,
        .M_AXI_ARVALID,
        .M_AXI_ARREADY,
        .M_AXI_RDATA,
        .M_AXI_RRESP,
        .M_AXI_RVALID,
        .M_AXI_RREADY
    );
endmodule
