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

module axi_interconnect #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32
) (
    // 全局信号
    input wire clk,
    input wire rst_n,

    // Master 0 接口
    input  wire [C_AXI_ID_WIDTH-1:0]    M0_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]  M0_AXI_ARADDR,
    input  wire [2:0]                   M0_AXI_ARPROT,
    input  wire                         M0_AXI_ARVALID,
    output wire                         M0_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]    M0_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0]  M0_AXI_RDATA,
    output wire [1:0]                    M0_AXI_RRESP,
    output wire                          M0_AXI_RVALID,
    input  wire                          M0_AXI_RREADY,

    // Master 1 接口
    input  wire [C_AXI_ID_WIDTH-1:0]    M1_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]  M1_AXI_AWADDR,
    input  wire [2:0]                   M1_AXI_AWPROT,
    input  wire                         M1_AXI_AWVALID,
    output wire                         M1_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]  M1_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB,
    input  wire                         M1_AXI_WVALID,
    output wire                         M1_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0]     M1_AXI_BID,
    output wire [1:0]                    M1_AXI_BRESP,
    output wire                          M1_AXI_BVALID,
    input  wire                          M1_AXI_BREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]    M1_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]  M1_AXI_ARADDR,
    input  wire [2:0]                   M1_AXI_ARPROT,
    input  wire                         M1_AXI_ARVALID,
    output wire                         M1_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]    M1_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0]  M1_AXI_RDATA,
    output wire [1:0]                    M1_AXI_RRESP,
    output wire                          M1_AXI_RVALID,
    input  wire                          M1_AXI_RREADY,

    // Slave 接口...
    // APB AXI-lite 接口
    output wire                                  OM0_AXI_ACLK,
    output wire                                  OM0_AXI_ARESETN,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM0_AXI_AWADDR,
    output wire [                     2 : 0] OM0_AXI_AWPROT,
    output wire                                  OM0_AXI_AWVALID,
    input  wire                                  OM0_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0] OM0_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM0_AXI_WSTRB,
    output wire                                  OM0_AXI_WVALID,
    input  wire                                  OM0_AXI_WREADY,
    input  wire [                     1 : 0] OM0_AXI_BRESP,
    input  wire                                  OM0_AXI_BVALID,
    output wire                                  OM0_AXI_BREADY,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM0_AXI_ARADDR,
    output wire [                     2 : 0] OM0_AXI_ARPROT,
    output wire                                  OM0_AXI_ARVALID,
    input  wire                                  OM0_AXI_ARREADY,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0] OM0_AXI_RDATA,
    input  wire [                     1 : 0] OM0_AXI_RRESP,
    input  wire                                  OM0_AXI_RVALID,
    output wire                                  OM0_AXI_RREADY,
    // CLINT AXI-lite 接口
    output wire                                  OM1_AXI_ACLK,
    output wire                                  OM1_AXI_ARESETN,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM1_AXI_AWADDR,
    output wire [                     2 : 0] OM1_AXI_AWPROT,
    output wire                                  OM1_AXI_AWVALID,
    input  wire                                  OM1_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0] OM1_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM1_AXI_WSTRB,
    output wire                                  OM1_AXI_WVALID,
    input  wire                                  OM1_AXI_WREADY,
    input  wire [                     1 : 0] OM1_AXI_BRESP,
    input  wire                                  OM1_AXI_BVALID,
    output wire                                  OM1_AXI_BREADY,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM1_AXI_ARADDR,
    output wire [                     2 : 0] OM1_AXI_ARPROT,
    output wire                                  OM1_AXI_ARVALID,
    input  wire                                  OM1_AXI_ARREADY,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0] OM1_AXI_RDATA,
    input  wire [                     1 : 0] OM1_AXI_RRESP,
    input  wire                                  OM1_AXI_RVALID,
    output wire                                  OM1_AXI_RREADY,

    // PLIC AXI-lite 接口
    output wire                                  OM2_AXI_ACLK,
    output wire                                  OM2_AXI_ARESETN,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM2_AXI_AWADDR,
    output wire [                     2 : 0] OM2_AXI_AWPROT,
    output wire                                  OM2_AXI_AWVALID,
    input  wire                                  OM2_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0] OM2_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM2_AXI_WSTRB,
    output wire                                  OM2_AXI_WVALID,
    input  wire                                  OM2_AXI_WREADY,
    input  wire [                     1 : 0] OM2_AXI_BRESP,
    input  wire                                  OM2_AXI_BVALID,
    output wire                                  OM2_AXI_BREADY,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM2_AXI_ARADDR,
    output wire [                     2 : 0] OM2_AXI_ARPROT,
    output wire                                  OM2_AXI_ARVALID,
    input  wire                                  OM2_AXI_ARREADY,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0] OM2_AXI_RDATA,
    input  wire [                     1 : 0] OM2_AXI_RRESP,
    input  wire                                  OM2_AXI_RVALID,
    output wire                                  OM2_AXI_RREADY,

    // Simulator MMIO AXI-lite 接口
    output wire                                  OM3_AXI_ACLK,
    output wire                                  OM3_AXI_ARESETN,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM3_AXI_AWADDR,
    output wire [                     2 : 0] OM3_AXI_AWPROT,
    output wire                                  OM3_AXI_AWVALID,
    input  wire                                  OM3_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0] OM3_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM3_AXI_WSTRB,
    output wire                                  OM3_AXI_WVALID,
    input  wire                                  OM3_AXI_WREADY,
    input  wire [                     1 : 0] OM3_AXI_BRESP,
    input  wire                                  OM3_AXI_BVALID,
    output wire                                  OM3_AXI_BREADY,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0] OM3_AXI_ARADDR,
    output wire [                     2 : 0] OM3_AXI_ARPROT,
    output wire                                  OM3_AXI_ARVALID,
    input  wire                                  OM3_AXI_ARREADY,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0] OM3_AXI_RDATA,
    input  wire [                     1 : 0] OM3_AXI_RRESP,
    input  wire                                  OM3_AXI_RVALID,
    output wire                                  OM3_AXI_RREADY,

    output wire [C_AXI_ADDR_WIDTH-1:0] IMEM_AXI_AWADDR,
    output wire [                 2:0] IMEM_AXI_AWPROT,
    output wire                        IMEM_AXI_AWVALID,
    input  wire                        IMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] IMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] IMEM_AXI_WSTRB,
    output wire                        IMEM_AXI_WVALID,
    input  wire                        IMEM_AXI_WREADY,
    input  wire [                 1:0] IMEM_AXI_BRESP,
    input  wire                        IMEM_AXI_BVALID,
    output wire                        IMEM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0] IMEM_AXI_ARADDR,
    output wire [                 2:0] IMEM_AXI_ARPROT,
    output wire                        IMEM_AXI_ARVALID,
    input  wire                        IMEM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] IMEM_AXI_RDATA,
    input  wire [                 1:0] IMEM_AXI_RRESP,
    input  wire                        IMEM_AXI_RVALID,
    output wire                        IMEM_AXI_RREADY,

    output wire [C_AXI_ADDR_WIDTH-1:0] DMEM_AXI_AWADDR,
    output wire [                 2:0] DMEM_AXI_AWPROT,
    output wire                        DMEM_AXI_AWVALID,
    input  wire                        DMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] DMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DMEM_AXI_WSTRB,
    output wire                        DMEM_AXI_WVALID,
    input  wire                        DMEM_AXI_WREADY,
    input  wire [                 1:0] DMEM_AXI_BRESP,
    input  wire                        DMEM_AXI_BVALID,
    output wire                        DMEM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0] DMEM_AXI_ARADDR,
    output wire [                 2:0] DMEM_AXI_ARPROT,
    output wire                        DMEM_AXI_ARVALID,
    input  wire                        DMEM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] DMEM_AXI_RDATA,
    input  wire [                 1:0] DMEM_AXI_RRESP,
    input  wire                        DMEM_AXI_RVALID,
    output wire                        DMEM_AXI_RREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0] DM_AXI_AWADDR,
    output wire [                 2:0] DM_AXI_AWPROT,
    output wire                        DM_AXI_AWVALID,
    input  wire                        DM_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1:0] DM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DM_AXI_WSTRB,
    output wire                            DM_AXI_WVALID,
    input  wire                            DM_AXI_WREADY,
    input  wire [                 1:0] DM_AXI_BRESP,
    input  wire                        DM_AXI_BVALID,
    output wire                        DM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0] DM_AXI_ARADDR,
    output wire [                 2:0] DM_AXI_ARPROT,
    output wire                        DM_AXI_ARVALID,
    input  wire                        DM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] DM_AXI_RDATA,
    input  wire [                 1:0] DM_AXI_RRESP,
    input  wire                        DM_AXI_RVALID,
    output wire                        DM_AXI_RREADY
);

    // MUX、register slice和Demux之间的连线
    wire [C_AXI_ID_WIDTH-1:0]    mux_s_axi_awid;
    wire [C_AXI_ADDR_WIDTH-1:0]  mux_s_axi_awaddr;
    wire [2:0]                    mux_s_axi_awprot;
    wire                          mux_s_axi_awvalid;
    wire                          mux_s_axi_awready;
    wire [C_AXI_DATA_WIDTH-1:0]  mux_s_axi_wdata;
    wire [(C_AXI_DATA_WIDTH/8)-1:0] mux_s_axi_wstrb;
    wire                          mux_s_axi_wvalid;
    wire                          mux_s_axi_wready;
    wire [C_AXI_ID_WIDTH-1:0]     mux_s_axi_bid;
    wire [1:0]                    mux_s_axi_bresp;
    wire                          mux_s_axi_bvalid;
    wire                          mux_s_axi_bready;
    wire [C_AXI_ID_WIDTH-1:0]    mux_s_axi_arid;
    wire [C_AXI_ADDR_WIDTH-1:0]  mux_s_axi_araddr;
    wire [2:0]                    mux_s_axi_arprot;
    wire                          mux_s_axi_arvalid;
    wire                          mux_s_axi_arready;
    wire [C_AXI_ID_WIDTH-1:0]    mux_s_axi_rid;
    wire [C_AXI_DATA_WIDTH-1:0]  mux_s_axi_rdata;
    wire [1:0]                    mux_s_axi_rresp;
    wire                          mux_s_axi_rvalid;
    wire                          mux_s_axi_rready;

    wire [C_AXI_ID_WIDTH-1:0]    cut_m_axi_awid;
    wire [C_AXI_ADDR_WIDTH-1:0]  cut_m_axi_awaddr;
    wire [2:0]                    cut_m_axi_awprot;
    wire                          cut_m_axi_awvalid;
    wire                          cut_m_axi_awready;
    wire [C_AXI_DATA_WIDTH-1:0]  cut_m_axi_wdata;
    wire [(C_AXI_DATA_WIDTH/8)-1:0] cut_m_axi_wstrb;
    wire                          cut_m_axi_wvalid;
    wire                          cut_m_axi_wready;
    wire [C_AXI_ID_WIDTH-1:0]     cut_m_axi_bid;
    wire [1:0]                    cut_m_axi_bresp;
    wire                          cut_m_axi_bvalid;
    wire                          cut_m_axi_bready;
    wire [C_AXI_ID_WIDTH-1:0]    cut_m_axi_arid;
    wire [C_AXI_ADDR_WIDTH-1:0]  cut_m_axi_araddr;
    wire [2:0]                    cut_m_axi_arprot;
    wire                          cut_m_axi_arvalid;
    wire                          cut_m_axi_arready;
    wire [C_AXI_ID_WIDTH-1:0]    cut_m_axi_rid;
    wire [C_AXI_DATA_WIDTH-1:0]  cut_m_axi_rdata;
    wire [1:0]                    cut_m_axi_rresp;
    wire                          cut_m_axi_rvalid;
    wire                          cut_m_axi_rready;

    axi_master_mux #(
        .C_AXI_ID_WIDTH(C_AXI_ID_WIDTH),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH)
    ) i_axi_master_mux (
        .clk(clk),
        .rst_n(rst_n),

        .M0_AXI_ARID(M0_AXI_ARID),
        .M0_AXI_ARADDR(M0_AXI_ARADDR),
        .M0_AXI_ARPROT(M0_AXI_ARPROT),
        .M0_AXI_ARVALID(M0_AXI_ARVALID),
        .M0_AXI_ARREADY(M0_AXI_ARREADY),
        .M0_AXI_RID(M0_AXI_RID),
        .M0_AXI_RDATA(M0_AXI_RDATA),
        .M0_AXI_RRESP(M0_AXI_RRESP),
        .M0_AXI_RVALID(M0_AXI_RVALID),
        .M0_AXI_RREADY(M0_AXI_RREADY),

        .M1_AXI_AWID(M1_AXI_AWID),
        .M1_AXI_AWADDR(M1_AXI_AWADDR),
        .M1_AXI_AWPROT(M1_AXI_AWPROT),
        .M1_AXI_AWVALID(M1_AXI_AWVALID),
        .M1_AXI_AWREADY(M1_AXI_AWREADY),
        .M1_AXI_WDATA(M1_AXI_WDATA),
        .M1_AXI_WSTRB(M1_AXI_WSTRB),
        .M1_AXI_WVALID(M1_AXI_WVALID),
        .M1_AXI_WREADY(M1_AXI_WREADY),
        .M1_AXI_BID(M1_AXI_BID),
        .M1_AXI_BRESP(M1_AXI_BRESP),
        .M1_AXI_BVALID(M1_AXI_BVALID),
        .M1_AXI_BREADY(M1_AXI_BREADY),
        .M1_AXI_ARID(M1_AXI_ARID),
        .M1_AXI_ARADDR(M1_AXI_ARADDR),
        .M1_AXI_ARPROT(M1_AXI_ARPROT),
        .M1_AXI_ARVALID(M1_AXI_ARVALID),
        .M1_AXI_ARREADY(M1_AXI_ARREADY),
        .M1_AXI_RID(M1_AXI_RID),
        .M1_AXI_RDATA(M1_AXI_RDATA),
        .M1_AXI_RRESP(M1_AXI_RRESP),
        .M1_AXI_RVALID(M1_AXI_RVALID),
        .M1_AXI_RREADY(M1_AXI_RREADY),

        .S_AXI_AWID(mux_s_axi_awid),
        .S_AXI_AWADDR(mux_s_axi_awaddr),
        .S_AXI_AWPROT(mux_s_axi_awprot),
        .S_AXI_AWVALID(mux_s_axi_awvalid),
        .S_AXI_AWREADY(mux_s_axi_awready),
        .S_AXI_WDATA(mux_s_axi_wdata),
        .S_AXI_WSTRB(mux_s_axi_wstrb),
        .S_AXI_WVALID(mux_s_axi_wvalid),
        .S_AXI_WREADY(mux_s_axi_wready),
        .S_AXI_BID(mux_s_axi_bid),
        .S_AXI_BRESP(mux_s_axi_bresp),
        .S_AXI_BVALID(mux_s_axi_bvalid),
        .S_AXI_BREADY(mux_s_axi_bready),
        .S_AXI_ARID(mux_s_axi_arid),
        .S_AXI_ARADDR(mux_s_axi_araddr),
        .S_AXI_ARPROT(mux_s_axi_arprot),
        .S_AXI_ARVALID(mux_s_axi_arvalid),
        .S_AXI_ARREADY(mux_s_axi_arready),
        .S_AXI_RID(mux_s_axi_rid),
        .S_AXI_RDATA(mux_s_axi_rdata),
        .S_AXI_RRESP(mux_s_axi_rresp),
        .S_AXI_RVALID(mux_s_axi_rvalid),
        .S_AXI_RREADY(mux_s_axi_rready)
    );

    axi_lite_register_slice #(
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
        .C_AXI_ID_WIDTH(C_AXI_ID_WIDTH)
    ) i_axi_lite_register_slice (
        .clk(clk),
        .rst_n(rst_n),

        .S_AXI_AWID(mux_s_axi_awid),
        .S_AXI_AWADDR(mux_s_axi_awaddr),
        .S_AXI_AWPROT(mux_s_axi_awprot),
        .S_AXI_AWVALID(mux_s_axi_awvalid),
        .S_AXI_AWREADY(mux_s_axi_awready),
        .S_AXI_WDATA(mux_s_axi_wdata),
        .S_AXI_WSTRB(mux_s_axi_wstrb),
        .S_AXI_WVALID(mux_s_axi_wvalid),
        .S_AXI_WREADY(mux_s_axi_wready),
        .S_AXI_BID(mux_s_axi_bid),
        .S_AXI_BRESP(mux_s_axi_bresp),
        .S_AXI_BVALID(mux_s_axi_bvalid),
        .S_AXI_BREADY(mux_s_axi_bready),
        .S_AXI_ARID(mux_s_axi_arid),
        .S_AXI_ARADDR(mux_s_axi_araddr),
        .S_AXI_ARPROT(mux_s_axi_arprot),
        .S_AXI_ARVALID(mux_s_axi_arvalid),
        .S_AXI_ARREADY(mux_s_axi_arready),
        .S_AXI_RID(mux_s_axi_rid),
        .S_AXI_RDATA(mux_s_axi_rdata),
        .S_AXI_RRESP(mux_s_axi_rresp),
        .S_AXI_RVALID(mux_s_axi_rvalid),
        .S_AXI_RREADY(mux_s_axi_rready),

        .M_AXI_AWID(cut_m_axi_awid),
        .M_AXI_AWADDR(cut_m_axi_awaddr),
        .M_AXI_AWPROT(cut_m_axi_awprot),
        .M_AXI_AWVALID(cut_m_axi_awvalid),
        .M_AXI_AWREADY(cut_m_axi_awready),
        .M_AXI_WDATA(cut_m_axi_wdata),
        .M_AXI_WSTRB(cut_m_axi_wstrb),
        .M_AXI_WVALID(cut_m_axi_wvalid),
        .M_AXI_WREADY(cut_m_axi_wready),
        .M_AXI_BID(cut_m_axi_bid),
        .M_AXI_BRESP(cut_m_axi_bresp),
        .M_AXI_BVALID(cut_m_axi_bvalid),
        .M_AXI_BREADY(cut_m_axi_bready),
        .M_AXI_ARID(cut_m_axi_arid),
        .M_AXI_ARADDR(cut_m_axi_araddr),
        .M_AXI_ARPROT(cut_m_axi_arprot),
        .M_AXI_ARVALID(cut_m_axi_arvalid),
        .M_AXI_ARREADY(cut_m_axi_arready),
        .M_AXI_RID(cut_m_axi_rid),
        .M_AXI_RDATA(cut_m_axi_rdata),
        .M_AXI_RRESP(cut_m_axi_rresp),
        .M_AXI_RVALID(cut_m_axi_rvalid),
        .M_AXI_RREADY(cut_m_axi_rready)
    );

    axi_slave_demux #(
        .C_AXI_ID_WIDTH(C_AXI_ID_WIDTH),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH)
    ) i_axi_slave_demux (
        .clk(clk),
        .rst_n(rst_n),

        .S_AXI_AWID(cut_m_axi_awid),
        .S_AXI_AWADDR(cut_m_axi_awaddr),
        .S_AXI_AWPROT(cut_m_axi_awprot),
        .S_AXI_AWVALID(cut_m_axi_awvalid),
        .S_AXI_AWREADY(cut_m_axi_awready),
        .S_AXI_WDATA(cut_m_axi_wdata),
        .S_AXI_WSTRB(cut_m_axi_wstrb),
        .S_AXI_WVALID(cut_m_axi_wvalid),
        .S_AXI_WREADY(cut_m_axi_wready),
        .S_AXI_BID(cut_m_axi_bid),
        .S_AXI_BRESP(cut_m_axi_bresp),
        .S_AXI_BVALID(cut_m_axi_bvalid),
        .S_AXI_BREADY(cut_m_axi_bready),
        .S_AXI_ARID(cut_m_axi_arid),
        .S_AXI_ARADDR(cut_m_axi_araddr),
        .S_AXI_ARPROT(cut_m_axi_arprot),
        .S_AXI_ARVALID(cut_m_axi_arvalid),
        .S_AXI_ARREADY(cut_m_axi_arready),
        .S_AXI_RID(cut_m_axi_rid),
        .S_AXI_RDATA(cut_m_axi_rdata),
        .S_AXI_RRESP(cut_m_axi_rresp),
        .S_AXI_RVALID(cut_m_axi_rvalid),
        .S_AXI_RREADY(cut_m_axi_rready),

        .OM0_AXI_ACLK(OM0_AXI_ACLK),
        .OM0_AXI_ARESETN(OM0_AXI_ARESETN),
        .OM0_AXI_AWADDR(OM0_AXI_AWADDR),
        .OM0_AXI_AWPROT(OM0_AXI_AWPROT),
        .OM0_AXI_AWVALID(OM0_AXI_AWVALID),
        .OM0_AXI_AWREADY(OM0_AXI_AWREADY),
        .OM0_AXI_WDATA(OM0_AXI_WDATA),
        .OM0_AXI_WSTRB(OM0_AXI_WSTRB),
        .OM0_AXI_WVALID(OM0_AXI_WVALID),
        .OM0_AXI_WREADY(OM0_AXI_WREADY),
        .OM0_AXI_BRESP(OM0_AXI_BRESP),
        .OM0_AXI_BVALID(OM0_AXI_BVALID),
        .OM0_AXI_BREADY(OM0_AXI_BREADY),
        .OM0_AXI_ARADDR(OM0_AXI_ARADDR),
        .OM0_AXI_ARPROT(OM0_AXI_ARPROT),
        .OM0_AXI_ARVALID(OM0_AXI_ARVALID),
        .OM0_AXI_ARREADY(OM0_AXI_ARREADY),
        .OM0_AXI_RDATA(OM0_AXI_RDATA),
        .OM0_AXI_RRESP(OM0_AXI_RRESP),
        .OM0_AXI_RVALID(OM0_AXI_RVALID),
        .OM0_AXI_RREADY(OM0_AXI_RREADY),
        .OM1_AXI_ACLK(OM1_AXI_ACLK),
        .OM1_AXI_ARESETN(OM1_AXI_ARESETN),
        .OM1_AXI_AWADDR(OM1_AXI_AWADDR),
        .OM1_AXI_AWPROT(OM1_AXI_AWPROT),
        .OM1_AXI_AWVALID(OM1_AXI_AWVALID),
        .OM1_AXI_AWREADY(OM1_AXI_AWREADY),
        .OM1_AXI_WDATA(OM1_AXI_WDATA),
        .OM1_AXI_WSTRB(OM1_AXI_WSTRB),
        .OM1_AXI_WVALID(OM1_AXI_WVALID),
        .OM1_AXI_WREADY(OM1_AXI_WREADY),
        .OM1_AXI_BRESP(OM1_AXI_BRESP),
        .OM1_AXI_BVALID(OM1_AXI_BVALID),
        .OM1_AXI_BREADY(OM1_AXI_BREADY),
        .OM1_AXI_ARADDR(OM1_AXI_ARADDR),
        .OM1_AXI_ARPROT(OM1_AXI_ARPROT),
        .OM1_AXI_ARVALID(OM1_AXI_ARVALID),
        .OM1_AXI_ARREADY(OM1_AXI_ARREADY),
        .OM1_AXI_RDATA(OM1_AXI_RDATA),
        .OM1_AXI_RRESP(OM1_AXI_RRESP),
        .OM1_AXI_RVALID(OM1_AXI_RVALID),
        .OM1_AXI_RREADY(OM1_AXI_RREADY),
        .OM2_AXI_ACLK(OM2_AXI_ACLK),
        .OM2_AXI_ARESETN(OM2_AXI_ARESETN),
        .OM2_AXI_AWADDR(OM2_AXI_AWADDR),
        .OM2_AXI_AWPROT(OM2_AXI_AWPROT),
        .OM2_AXI_AWVALID(OM2_AXI_AWVALID),
        .OM2_AXI_AWREADY(OM2_AXI_AWREADY),
        .OM2_AXI_WDATA(OM2_AXI_WDATA),
        .OM2_AXI_WSTRB(OM2_AXI_WSTRB),
        .OM2_AXI_WVALID(OM2_AXI_WVALID),
        .OM2_AXI_WREADY(OM2_AXI_WREADY),
        .OM2_AXI_BRESP(OM2_AXI_BRESP),
        .OM2_AXI_BVALID(OM2_AXI_BVALID),
        .OM2_AXI_BREADY(OM2_AXI_BREADY),
        .OM2_AXI_ARADDR(OM2_AXI_ARADDR),
        .OM2_AXI_ARPROT(OM2_AXI_ARPROT),
        .OM2_AXI_ARVALID(OM2_AXI_ARVALID),
        .OM2_AXI_ARREADY(OM2_AXI_ARREADY),
        .OM2_AXI_RDATA(OM2_AXI_RDATA),
        .OM2_AXI_RRESP(OM2_AXI_RRESP),
        .OM2_AXI_RVALID(OM2_AXI_RVALID),
        .OM2_AXI_RREADY(OM2_AXI_RREADY),
        .OM3_AXI_ACLK(OM3_AXI_ACLK),
        .OM3_AXI_ARESETN(OM3_AXI_ARESETN),
        .OM3_AXI_AWADDR(OM3_AXI_AWADDR),
        .OM3_AXI_AWPROT(OM3_AXI_AWPROT),
        .OM3_AXI_AWVALID(OM3_AXI_AWVALID),
        .OM3_AXI_AWREADY(OM3_AXI_AWREADY),
        .OM3_AXI_WDATA(OM3_AXI_WDATA),
        .OM3_AXI_WSTRB(OM3_AXI_WSTRB),
        .OM3_AXI_WVALID(OM3_AXI_WVALID),
        .OM3_AXI_WREADY(OM3_AXI_WREADY),
        .OM3_AXI_BRESP(OM3_AXI_BRESP),
        .OM3_AXI_BVALID(OM3_AXI_BVALID),
        .OM3_AXI_BREADY(OM3_AXI_BREADY),
        .OM3_AXI_ARADDR(OM3_AXI_ARADDR),
        .OM3_AXI_ARPROT(OM3_AXI_ARPROT),
        .OM3_AXI_ARVALID(OM3_AXI_ARVALID),
        .OM3_AXI_ARREADY(OM3_AXI_ARREADY),
        .OM3_AXI_RDATA(OM3_AXI_RDATA),
        .OM3_AXI_RRESP(OM3_AXI_RRESP),
        .OM3_AXI_RVALID(OM3_AXI_RVALID),
        .OM3_AXI_RREADY(OM3_AXI_RREADY),

        .IMEM_AXI_AWADDR(IMEM_AXI_AWADDR),
        .IMEM_AXI_AWPROT(IMEM_AXI_AWPROT),
        .IMEM_AXI_AWVALID(IMEM_AXI_AWVALID),
        .IMEM_AXI_AWREADY(IMEM_AXI_AWREADY),
        .IMEM_AXI_WDATA(IMEM_AXI_WDATA),
        .IMEM_AXI_WSTRB(IMEM_AXI_WSTRB),
        .IMEM_AXI_WVALID(IMEM_AXI_WVALID),
        .IMEM_AXI_WREADY(IMEM_AXI_WREADY),
        .IMEM_AXI_BRESP(IMEM_AXI_BRESP),
        .IMEM_AXI_BVALID(IMEM_AXI_BVALID),
        .IMEM_AXI_BREADY(IMEM_AXI_BREADY),
        .IMEM_AXI_ARADDR(IMEM_AXI_ARADDR),
        .IMEM_AXI_ARPROT(IMEM_AXI_ARPROT),
        .IMEM_AXI_ARVALID(IMEM_AXI_ARVALID),
        .IMEM_AXI_ARREADY(IMEM_AXI_ARREADY),
        .IMEM_AXI_RDATA(IMEM_AXI_RDATA),
        .IMEM_AXI_RRESP(IMEM_AXI_RRESP),
        .IMEM_AXI_RVALID(IMEM_AXI_RVALID),
        .IMEM_AXI_RREADY(IMEM_AXI_RREADY),

        .DMEM_AXI_AWADDR(DMEM_AXI_AWADDR),
        .DMEM_AXI_AWPROT(DMEM_AXI_AWPROT),
        .DMEM_AXI_AWVALID(DMEM_AXI_AWVALID),
        .DMEM_AXI_AWREADY(DMEM_AXI_AWREADY),
        .DMEM_AXI_WDATA(DMEM_AXI_WDATA),
        .DMEM_AXI_WSTRB(DMEM_AXI_WSTRB),
        .DMEM_AXI_WVALID(DMEM_AXI_WVALID),
        .DMEM_AXI_WREADY(DMEM_AXI_WREADY),
        .DMEM_AXI_BRESP(DMEM_AXI_BRESP),
        .DMEM_AXI_BVALID(DMEM_AXI_BVALID),
        .DMEM_AXI_BREADY(DMEM_AXI_BREADY),
        .DMEM_AXI_ARADDR(DMEM_AXI_ARADDR),
        .DMEM_AXI_ARPROT(DMEM_AXI_ARPROT),
        .DMEM_AXI_ARVALID(DMEM_AXI_ARVALID),
        .DMEM_AXI_ARREADY(DMEM_AXI_ARREADY),
        .DMEM_AXI_RDATA(DMEM_AXI_RDATA),
        .DMEM_AXI_RRESP(DMEM_AXI_RRESP),
        .DMEM_AXI_RVALID(DMEM_AXI_RVALID),
        .DMEM_AXI_RREADY(DMEM_AXI_RREADY),

        .DM_AXI_AWADDR(DM_AXI_AWADDR),
        .DM_AXI_AWPROT(DM_AXI_AWPROT),
        .DM_AXI_AWVALID(DM_AXI_AWVALID),
        .DM_AXI_AWREADY(DM_AXI_AWREADY),
        .DM_AXI_WDATA(DM_AXI_WDATA),
        .DM_AXI_WSTRB(DM_AXI_WSTRB),
        .DM_AXI_WVALID(DM_AXI_WVALID),
        .DM_AXI_WREADY(DM_AXI_WREADY),
        .DM_AXI_BRESP(DM_AXI_BRESP),
        .DM_AXI_BVALID(DM_AXI_BVALID),
        .DM_AXI_BREADY(DM_AXI_BREADY),
        .DM_AXI_ARADDR(DM_AXI_ARADDR),
        .DM_AXI_ARPROT(DM_AXI_ARPROT),
        .DM_AXI_ARVALID(DM_AXI_ARVALID),
        .DM_AXI_ARREADY(DM_AXI_ARREADY),
        .DM_AXI_RDATA(DM_AXI_RDATA),
        .DM_AXI_RRESP(DM_AXI_RRESP),
        .DM_AXI_RVALID(DM_AXI_RVALID),
        .DM_AXI_RREADY(DM_AXI_RREADY)
    );

endmodule
