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

// AXI 1对多 Crossbar
module axi_slave_demux #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32
) (
    input wire clk,
    input wire rst_n,

    input  wire [  C_AXI_ID_WIDTH-1:0] S_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [                 7:0] S_AXI_AWLEN,
    input  wire [                 2:0] S_AXI_AWSIZE,
    input  wire [                 1:0] S_AXI_AWBURST,
    input  wire                        S_AXI_AWLOCK,
    input  wire [                 3:0] S_AXI_AWCACHE,
    input  wire [                 2:0] S_AXI_AWPROT,
    input  wire [                 3:0] S_AXI_AWQOS,
    input  wire [                 3:0] S_AXI_AWUSER,
    input  wire                        S_AXI_AWVALID,
    output wire                        S_AXI_AWREADY,
    input  wire [    C_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                            S_AXI_WLAST,
    input  wire                            S_AXI_WVALID,
    output wire                            S_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0] S_AXI_BID,
    output wire [               1:0] S_AXI_BRESP,
    output wire                      S_AXI_BVALID,
    input  wire                      S_AXI_BREADY,
    input  wire [  C_AXI_ID_WIDTH-1:0] S_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                 7:0] S_AXI_ARLEN,
    input  wire [                 2:0] S_AXI_ARSIZE,
    input  wire [                 1:0] S_AXI_ARBURST,
    input  wire                        S_AXI_ARLOCK,
    input  wire [                 3:0] S_AXI_ARCACHE,
    input  wire [                 2:0] S_AXI_ARPROT,
    input  wire [                 3:0] S_AXI_ARQOS,
    input  wire [                 3:0] S_AXI_ARUSER,
    input  wire                        S_AXI_ARVALID,
    output wire                        S_AXI_ARREADY,
    output wire [  C_AXI_ID_WIDTH-1:0] S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                 1:0] S_AXI_RRESP,
    output wire                        S_AXI_RLAST,
    output wire [                 3:0] S_AXI_RUSER,
    output wire                        S_AXI_RVALID,
    input  wire                        S_AXI_RREADY,

    output wire                                OM0_AXI_ACLK,
    output wire                                OM0_AXI_ARESETN,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM0_AXI_AWADDR,
    output wire [                   2 : 0] OM0_AXI_AWPROT,
    output wire                                OM0_AXI_AWVALID,
    input  wire                                OM0_AXI_AWREADY,
    output wire [  C_AXI_DATA_WIDTH-1 : 0] OM0_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM0_AXI_WSTRB,
    output wire                                OM0_AXI_WVALID,
    input  wire                                OM0_AXI_WREADY,
    input  wire [                   1 : 0] OM0_AXI_BRESP,
    input  wire                                OM0_AXI_BVALID,
    output wire                                OM0_AXI_BREADY,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM0_AXI_ARADDR,
    output wire [                   2 : 0] OM0_AXI_ARPROT,
    output wire                                OM0_AXI_ARVALID,
    input  wire                                OM0_AXI_ARREADY,
    input  wire [  C_AXI_DATA_WIDTH-1 : 0] OM0_AXI_RDATA,
    input  wire [                   1 : 0] OM0_AXI_RRESP,
    input  wire                                OM0_AXI_RVALID,
    output wire                                OM0_AXI_RREADY,
    output wire                                OM1_AXI_ACLK,
    output wire                                OM1_AXI_ARESETN,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM1_AXI_AWADDR,
    output wire [                   2 : 0] OM1_AXI_AWPROT,
    output wire                                OM1_AXI_AWVALID,
    input  wire                                OM1_AXI_AWREADY,
    output wire [  C_AXI_DATA_WIDTH-1 : 0] OM1_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM1_AXI_WSTRB,
    output wire                                OM1_AXI_WVALID,
    input  wire                                OM1_AXI_WREADY,
    input  wire [                   1 : 0] OM1_AXI_BRESP,
    input  wire                                OM1_AXI_BVALID,
    output wire                                OM1_AXI_BREADY,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM1_AXI_ARADDR,
    output wire [                   2 : 0] OM1_AXI_ARPROT,
    output wire                                OM1_AXI_ARVALID,
    input  wire                                OM1_AXI_ARREADY,
    input  wire [  C_AXI_DATA_WIDTH-1 : 0] OM1_AXI_RDATA,
    input  wire [                   1 : 0] OM1_AXI_RRESP,
    input  wire                                OM1_AXI_RVALID,
    output wire                                OM1_AXI_RREADY,
    output wire                                OM2_AXI_ACLK,
    output wire                                OM2_AXI_ARESETN,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM2_AXI_AWADDR,
    output wire [                   2 : 0] OM2_AXI_AWPROT,
    output wire                                OM2_AXI_AWVALID,
    input  wire                                OM2_AXI_AWREADY,
    output wire [  C_AXI_DATA_WIDTH-1 : 0] OM2_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM2_AXI_WSTRB,
    output wire                                OM2_AXI_WVALID,
    input  wire                                OM2_AXI_WREADY,
    input  wire [                   1 : 0] OM2_AXI_BRESP,
    input  wire                                OM2_AXI_BVALID,
    output wire                                OM2_AXI_BREADY,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM2_AXI_ARADDR,
    output wire [                   2 : 0] OM2_AXI_ARPROT,
    output wire                                OM2_AXI_ARVALID,
    input  wire                                OM2_AXI_ARREADY,
    input  wire [  C_AXI_DATA_WIDTH-1 : 0] OM2_AXI_RDATA,
    input  wire [                   1 : 0] OM2_AXI_RRESP,
    input  wire                                OM2_AXI_RVALID,
    output wire                                OM2_AXI_RREADY,

    output wire [  C_AXI_ID_WIDTH-1:0] IMEM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0] IMEM_AXI_AWADDR,
    output wire [                 7:0] IMEM_AXI_AWLEN,
    output wire [                 2:0] IMEM_AXI_AWSIZE,
    output wire [                 1:0] IMEM_AXI_AWBURST,
    output wire                        IMEM_AXI_AWLOCK,
    output wire [                 3:0] IMEM_AXI_AWCACHE,
    output wire [                 2:0] IMEM_AXI_AWPROT,
    output wire                        IMEM_AXI_AWVALID,
    input  wire                        IMEM_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1:0] IMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] IMEM_AXI_WSTRB,
    output wire                            IMEM_AXI_WLAST,
    output wire                            IMEM_AXI_WVALID,
    input  wire                            IMEM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0] IMEM_AXI_BID,
    input  wire [               1:0] IMEM_AXI_BRESP,
    input  wire                      IMEM_AXI_BVALID,
    output wire                      IMEM_AXI_BREADY,
    output wire [  C_AXI_ID_WIDTH-1:0] IMEM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] IMEM_AXI_ARADDR,
    output wire [                 7:0] IMEM_AXI_ARLEN,
    output wire [                 2:0] IMEM_AXI_ARSIZE,
    output wire [                 1:0] IMEM_AXI_ARBURST,
    output wire                        IMEM_AXI_ARLOCK,
    output wire [                 3:0] IMEM_AXI_ARCACHE,
    output wire [                 2:0] IMEM_AXI_ARPROT,
    output wire                        IMEM_AXI_ARVALID,
    input  wire                        IMEM_AXI_ARREADY,
    input  wire [  C_AXI_ID_WIDTH-1:0] IMEM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0] IMEM_AXI_RDATA,
    input  wire [                 1:0] IMEM_AXI_RRESP,
    input  wire                        IMEM_AXI_RLAST,
    input  wire                        IMEM_AXI_RVALID,
    output wire                        IMEM_AXI_RREADY,

    output wire [  C_AXI_ID_WIDTH-1:0] DMEM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0] DMEM_AXI_AWADDR,
    output wire [                 7:0] DMEM_AXI_AWLEN,
    output wire [                 2:0] DMEM_AXI_AWSIZE,
    output wire [                 1:0] DMEM_AXI_AWBURST,
    output wire                        DMEM_AXI_AWLOCK,
    output wire [                 3:0] DMEM_AXI_AWCACHE,
    output wire [                 2:0] DMEM_AXI_AWPROT,
    output wire                        DMEM_AXI_AWVALID,
    input  wire                        DMEM_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1:0] DMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DMEM_AXI_WSTRB,
    output wire                            DMEM_AXI_WLAST,
    output wire                            DMEM_AXI_WVALID,
    input  wire                            DMEM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0] DMEM_AXI_BID,
    input  wire [               1:0] DMEM_AXI_BRESP,
    input  wire                      DMEM_AXI_BVALID,
    output wire                      DMEM_AXI_BREADY,
    output wire [  C_AXI_ID_WIDTH-1:0] DMEM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] DMEM_AXI_ARADDR,
    output wire [                 7:0] DMEM_AXI_ARLEN,
    output wire [                 2:0] DMEM_AXI_ARSIZE,
    output wire [                 1:0] DMEM_AXI_ARBURST,
    output wire                        DMEM_AXI_ARLOCK,
    output wire [                 3:0] DMEM_AXI_ARCACHE,
    output wire [                 2:0] DMEM_AXI_ARPROT,
    output wire                        DMEM_AXI_ARVALID,
    input  wire                        DMEM_AXI_ARREADY,
    input  wire [  C_AXI_ID_WIDTH-1:0] DMEM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0] DMEM_AXI_RDATA,
    input  wire [                 1:0] DMEM_AXI_RRESP,
    input  wire                        DMEM_AXI_RLAST,
    input  wire                        DMEM_AXI_RVALID,
    output wire                        DMEM_AXI_RREADY,

    output wire [  C_AXI_ID_WIDTH-1:0] DM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0] DM_AXI_AWADDR,
    output wire [                 7:0] DM_AXI_AWLEN,
    output wire [                 2:0] DM_AXI_AWSIZE,
    output wire [                 1:0] DM_AXI_AWBURST,
    output wire                        DM_AXI_AWLOCK,
    output wire [                 3:0] DM_AXI_AWCACHE,
    output wire [                 2:0] DM_AXI_AWPROT,
    output wire                        DM_AXI_AWVALID,
    input  wire                        DM_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1:0] DM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DM_AXI_WSTRB,
    output wire                            DM_AXI_WLAST,
    output wire                            DM_AXI_WVALID,
    input  wire                            DM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0] DM_AXI_BID,
    input  wire [               1:0] DM_AXI_BRESP,
    input  wire                      DM_AXI_BVALID,
    output wire                      DM_AXI_BREADY,
    output wire [  C_AXI_ID_WIDTH-1:0] DM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] DM_AXI_ARADDR,
    output wire [                 7:0] DM_AXI_ARLEN,
    output wire [                 2:0] DM_AXI_ARSIZE,
    output wire [                 1:0] DM_AXI_ARBURST,
    output wire                        DM_AXI_ARLOCK,
    output wire [                 3:0] DM_AXI_ARCACHE,
    output wire [                 2:0] DM_AXI_ARPROT,
    output wire                        DM_AXI_ARVALID,
    input  wire                        DM_AXI_ARREADY,
    input  wire [  C_AXI_ID_WIDTH-1:0] DM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0] DM_AXI_RDATA,
    input  wire [                 1:0] DM_AXI_RRESP,
    input  wire                        DM_AXI_RLAST,
    input  wire                        DM_AXI_RVALID,
    output wire                        DM_AXI_RREADY
);

    localparam int NumSlaves = 6;
    localparam int SlaveIdxWidth = (NumSlaves <= 1) ? 1 : $clog2(NumSlaves);
    localparam int RouteDepth = 8;
    localparam int RoutePtrWidth = (RouteDepth <= 1) ? 1 : $clog2(RouteDepth);

    localparam logic [SlaveIdxWidth-1:0] ItcmIdx  = 0;
    localparam logic [SlaveIdxWidth-1:0] DtcmIdx  = 1;
    localparam logic [SlaveIdxWidth-1:0] ApbIdx   = 2;
    localparam logic [SlaveIdxWidth-1:0] ClintIdx = 3;
    localparam logic [SlaveIdxWidth-1:0] PlicIdx  = 4;
    localparam logic [SlaveIdxWidth-1:0] DmIdx    = 5;

    reg                         ar_target_valid;
    reg [SlaveIdxWidth-1:0]     ar_target;
    reg                         aw_target_valid;
    reg [SlaveIdxWidth-1:0]     aw_target;

    reg [SlaveIdxWidth-1:0] r_route_fifo[0:RouteDepth-1];
    reg [RoutePtrWidth-1:0] r_route_rd_ptr;
    reg [RoutePtrWidth-1:0] r_route_wr_ptr;
    reg [RoutePtrWidth:0]   r_route_count;

    reg [SlaveIdxWidth-1:0] w_route_fifo[0:RouteDepth-1];
    reg [RoutePtrWidth-1:0] w_route_rd_ptr;
    reg [RoutePtrWidth-1:0] w_route_wr_ptr;
    reg [RoutePtrWidth:0]   w_route_count;

    reg [SlaveIdxWidth-1:0] b_route_fifo[0:RouteDepth-1];
    reg [RoutePtrWidth-1:0] b_route_rd_ptr;
    reg [RoutePtrWidth-1:0] b_route_wr_ptr;
    reg [RoutePtrWidth:0]   b_route_count;

    wire r_route_empty = (r_route_count == 0);
    wire r_route_full  = (r_route_count == RouteDepth);
    wire w_route_empty = (w_route_count == 0);
    wire w_route_full  = (w_route_count == RouteDepth);
    wire b_route_empty = (b_route_count == 0);
    wire b_route_full  = (b_route_count == RouteDepth);

    wire [SlaveIdxWidth-1:0] r_owner = r_route_fifo[r_route_rd_ptr];
    wire [SlaveIdxWidth-1:0] w_owner = w_route_fifo[w_route_rd_ptr];
    wire [SlaveIdxWidth-1:0] b_owner = b_route_fifo[b_route_rd_ptr];

    wire ar_target_ready = (ar_target == ItcmIdx)  ? IMEM_AXI_ARREADY :
                           (ar_target == DtcmIdx)  ? DMEM_AXI_ARREADY :
                           (ar_target == ApbIdx)   ? OM0_AXI_ARREADY :
                           (ar_target == ClintIdx) ? OM1_AXI_ARREADY :
                           (ar_target == PlicIdx)  ? OM2_AXI_ARREADY :
                           (ar_target == DmIdx)    ? DM_AXI_ARREADY :
                           1'b0;

    wire aw_target_ready = (aw_target == ItcmIdx)  ? IMEM_AXI_AWREADY :
                           (aw_target == DtcmIdx)  ? DMEM_AXI_AWREADY :
                           (aw_target == ApbIdx)   ? OM0_AXI_AWREADY :
                           (aw_target == ClintIdx) ? OM1_AXI_AWREADY :
                           (aw_target == PlicIdx)  ? OM2_AXI_AWREADY :
                           (aw_target == DmIdx)    ? DM_AXI_AWREADY :
                           1'b0;

    wire current_w_ready = (w_owner == ItcmIdx)  ? IMEM_AXI_WREADY :
                           (w_owner == DtcmIdx)  ? DMEM_AXI_WREADY :
                           (w_owner == ApbIdx)   ? OM0_AXI_WREADY :
                           (w_owner == ClintIdx) ? OM1_AXI_WREADY :
                           (w_owner == PlicIdx)  ? OM2_AXI_WREADY :
                           (w_owner == DmIdx)    ? DM_AXI_WREADY :
                           1'b0;

    wire current_r_valid = (r_owner == ItcmIdx)  ? IMEM_AXI_RVALID :
                           (r_owner == DtcmIdx)  ? DMEM_AXI_RVALID :
                           (r_owner == ApbIdx)   ? OM0_AXI_RVALID :
                           (r_owner == ClintIdx) ? OM1_AXI_RVALID :
                           (r_owner == PlicIdx)  ? OM2_AXI_RVALID :
                           (r_owner == DmIdx)    ? DM_AXI_RVALID :
                           1'b0;

    wire current_r_last = (r_owner == ItcmIdx)  ? IMEM_AXI_RLAST :
                          (r_owner == DtcmIdx)  ? DMEM_AXI_RLAST :
                          (r_owner == DmIdx)    ? DM_AXI_RLAST :
                          1'b1;

    wire current_b_valid = (b_owner == ItcmIdx)  ? IMEM_AXI_BVALID :
                           (b_owner == DtcmIdx)  ? DMEM_AXI_BVALID :
                           (b_owner == ApbIdx)   ? OM0_AXI_BVALID :
                           (b_owner == ClintIdx) ? OM1_AXI_BVALID :
                           (b_owner == PlicIdx)  ? OM2_AXI_BVALID :
                           (b_owner == DmIdx)    ? DM_AXI_BVALID :
                           1'b0;

    wire ar_push = S_AXI_ARVALID && S_AXI_ARREADY;
    wire aw_push = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_pop   = !w_route_empty && S_AXI_WVALID && S_AXI_WREADY && S_AXI_WLAST;
    wire r_pop   = !r_route_empty && S_AXI_RVALID && S_AXI_RREADY && S_AXI_RLAST;
    wire b_pop   = !b_route_empty && S_AXI_BVALID && S_AXI_BREADY;

    always @(*) begin
        ar_target_valid = 1'b0;
        ar_target       = ItcmIdx;
        if ((S_AXI_ARADDR >> `ITCM_ADDR_WIDTH) == (`ITCM_BASE_ADDR >> `ITCM_ADDR_WIDTH)) begin
            ar_target_valid = 1'b1;
            ar_target       = ItcmIdx;
        end else if ((S_AXI_ARADDR >> `DTCM_ADDR_WIDTH) == (`DTCM_BASE_ADDR >> `DTCM_ADDR_WIDTH)) begin
            ar_target_valid = 1'b1;
            ar_target       = DtcmIdx;
        end else if ((S_AXI_ARADDR >> `APB_ADDR_WIDTH) == (`APB_BASE_ADDR >> `APB_ADDR_WIDTH)) begin
            ar_target_valid = 1'b1;
            ar_target       = ApbIdx;
        end else if ((S_AXI_ARADDR >> `CLINT_AXI_ADDR_WIDTH) == (`CLINT_BASE_ADDR >> `CLINT_AXI_ADDR_WIDTH)) begin
            ar_target_valid = 1'b1;
            ar_target       = ClintIdx;
        end else if ((S_AXI_ARADDR >> `PLIC_AXI_ADDR_WIDTH) == (`PLIC_BASE_ADDR >> `PLIC_AXI_ADDR_WIDTH)) begin
            ar_target_valid = 1'b1;
            ar_target       = PlicIdx;
        end else if ((S_AXI_ARADDR >> `DM_ADDR_WIDTH) == (`DM_BASE_ADDR >> `DM_ADDR_WIDTH)) begin
            ar_target_valid = 1'b1;
            ar_target       = DmIdx;
        end
    end

    always @(*) begin
        aw_target_valid = 1'b0;
        aw_target       = ItcmIdx;
        if ((S_AXI_AWADDR >> `ITCM_ADDR_WIDTH) == (`ITCM_BASE_ADDR >> `ITCM_ADDR_WIDTH)) begin
            aw_target_valid = 1'b1;
            aw_target       = ItcmIdx;
        end else if ((S_AXI_AWADDR >> `DTCM_ADDR_WIDTH) == (`DTCM_BASE_ADDR >> `DTCM_ADDR_WIDTH)) begin
            aw_target_valid = 1'b1;
            aw_target       = DtcmIdx;
        end else if ((S_AXI_AWADDR >> `APB_ADDR_WIDTH) == (`APB_BASE_ADDR >> `APB_ADDR_WIDTH)) begin
            aw_target_valid = 1'b1;
            aw_target       = ApbIdx;
        end else if ((S_AXI_AWADDR >> `CLINT_AXI_ADDR_WIDTH) == (`CLINT_BASE_ADDR >> `CLINT_AXI_ADDR_WIDTH)) begin
            aw_target_valid = 1'b1;
            aw_target       = ClintIdx;
        end else if ((S_AXI_AWADDR >> `PLIC_AXI_ADDR_WIDTH) == (`PLIC_BASE_ADDR >> `PLIC_AXI_ADDR_WIDTH)) begin
            aw_target_valid = 1'b1;
            aw_target       = PlicIdx;
        end else if ((S_AXI_AWADDR >> `DM_ADDR_WIDTH) == (`DM_BASE_ADDR >> `DM_ADDR_WIDTH)) begin
            aw_target_valid = 1'b1;
            aw_target       = DmIdx;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            r_route_rd_ptr <= '0;
            r_route_wr_ptr <= '0;
            r_route_count  <= '0;
            w_route_rd_ptr <= '0;
            w_route_wr_ptr <= '0;
            w_route_count  <= '0;
            b_route_rd_ptr <= '0;
            b_route_wr_ptr <= '0;
            b_route_count  <= '0;
        end else begin
            case ({ar_push, r_pop})
                2'b10: begin
                    r_route_fifo[r_route_wr_ptr] <= ar_target;
                    r_route_wr_ptr               <= r_route_wr_ptr + 1'b1;
                    r_route_count                <= r_route_count + 1'b1;
                end
                2'b01: begin
                    r_route_rd_ptr <= r_route_rd_ptr + 1'b1;
                    r_route_count  <= r_route_count - 1'b1;
                end
                2'b11: begin
                    r_route_fifo[r_route_wr_ptr] <= ar_target;
                    r_route_wr_ptr               <= r_route_wr_ptr + 1'b1;
                    r_route_rd_ptr               <= r_route_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase

            case ({aw_push, w_pop})
                2'b10: begin
                    w_route_fifo[w_route_wr_ptr] <= aw_target;
                    w_route_wr_ptr               <= w_route_wr_ptr + 1'b1;
                    w_route_count                <= w_route_count + 1'b1;
                end
                2'b01: begin
                    w_route_rd_ptr <= w_route_rd_ptr + 1'b1;
                    w_route_count  <= w_route_count - 1'b1;
                end
                2'b11: begin
                    w_route_fifo[w_route_wr_ptr] <= aw_target;
                    w_route_wr_ptr               <= w_route_wr_ptr + 1'b1;
                    w_route_rd_ptr               <= w_route_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase

            case ({aw_push, b_pop})
                2'b10: begin
                    b_route_fifo[b_route_wr_ptr] <= aw_target;
                    b_route_wr_ptr               <= b_route_wr_ptr + 1'b1;
                    b_route_count                <= b_route_count + 1'b1;
                end
                2'b01: begin
                    b_route_rd_ptr <= b_route_rd_ptr + 1'b1;
                    b_route_count  <= b_route_count - 1'b1;
                end
                2'b11: begin
                    b_route_fifo[b_route_wr_ptr] <= aw_target;
                    b_route_wr_ptr               <= b_route_wr_ptr + 1'b1;
                    b_route_rd_ptr               <= b_route_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase
        end
    end

    assign S_AXI_ARREADY = ar_target_valid && !r_route_full && ar_target_ready;
    assign S_AXI_AWREADY = aw_target_valid && !w_route_full && !b_route_full && aw_target_ready;
    assign S_AXI_WREADY  = !w_route_empty && current_w_ready;

    assign IMEM_AXI_ARID    = S_AXI_ARID;
    assign IMEM_AXI_ARADDR  = S_AXI_ARADDR;
    assign IMEM_AXI_ARLEN   = S_AXI_ARLEN;
    assign IMEM_AXI_ARSIZE  = S_AXI_ARSIZE;
    assign IMEM_AXI_ARBURST = S_AXI_ARBURST;
    assign IMEM_AXI_ARLOCK  = S_AXI_ARLOCK;
    assign IMEM_AXI_ARCACHE = S_AXI_ARCACHE;
    assign IMEM_AXI_ARPROT  = S_AXI_ARPROT;
    assign IMEM_AXI_ARVALID = S_AXI_ARVALID && ar_target_valid && (ar_target == ItcmIdx) && !r_route_full;
    assign IMEM_AXI_AWID    = S_AXI_AWID;
    assign IMEM_AXI_AWADDR  = S_AXI_AWADDR;
    assign IMEM_AXI_AWLEN   = S_AXI_AWLEN;
    assign IMEM_AXI_AWSIZE  = S_AXI_AWSIZE;
    assign IMEM_AXI_AWBURST = S_AXI_AWBURST;
    assign IMEM_AXI_AWLOCK  = S_AXI_AWLOCK;
    assign IMEM_AXI_AWCACHE = S_AXI_AWCACHE;
    assign IMEM_AXI_AWPROT  = S_AXI_AWPROT;
    assign IMEM_AXI_AWVALID = S_AXI_AWVALID && aw_target_valid && (aw_target == ItcmIdx) && !w_route_full && !b_route_full;
    assign IMEM_AXI_WDATA   = S_AXI_WDATA;
    assign IMEM_AXI_WSTRB   = S_AXI_WSTRB;
    assign IMEM_AXI_WLAST   = S_AXI_WLAST;
    assign IMEM_AXI_WVALID  = S_AXI_WVALID && !w_route_empty && (w_owner == ItcmIdx);
    assign IMEM_AXI_BREADY  = S_AXI_BREADY && !b_route_empty && (b_owner == ItcmIdx);
    assign IMEM_AXI_RREADY  = S_AXI_RREADY && !r_route_empty && (r_owner == ItcmIdx);

    assign DMEM_AXI_ARID    = S_AXI_ARID;
    assign DMEM_AXI_ARADDR  = S_AXI_ARADDR;
    assign DMEM_AXI_ARLEN   = S_AXI_ARLEN;
    assign DMEM_AXI_ARSIZE  = S_AXI_ARSIZE;
    assign DMEM_AXI_ARBURST = S_AXI_ARBURST;
    assign DMEM_AXI_ARLOCK  = S_AXI_ARLOCK;
    assign DMEM_AXI_ARCACHE = S_AXI_ARCACHE;
    assign DMEM_AXI_ARPROT  = S_AXI_ARPROT;
    assign DMEM_AXI_ARVALID = S_AXI_ARVALID && ar_target_valid && (ar_target == DtcmIdx) && !r_route_full;
    assign DMEM_AXI_AWID    = S_AXI_AWID;
    assign DMEM_AXI_AWADDR  = S_AXI_AWADDR;
    assign DMEM_AXI_AWLEN   = S_AXI_AWLEN;
    assign DMEM_AXI_AWSIZE  = S_AXI_AWSIZE;
    assign DMEM_AXI_AWBURST = S_AXI_AWBURST;
    assign DMEM_AXI_AWLOCK  = S_AXI_AWLOCK;
    assign DMEM_AXI_AWCACHE = S_AXI_AWCACHE;
    assign DMEM_AXI_AWPROT  = S_AXI_AWPROT;
    assign DMEM_AXI_AWVALID = S_AXI_AWVALID && aw_target_valid && (aw_target == DtcmIdx) && !w_route_full && !b_route_full;
    assign DMEM_AXI_WDATA   = S_AXI_WDATA;
    assign DMEM_AXI_WSTRB   = S_AXI_WSTRB;
    assign DMEM_AXI_WLAST   = S_AXI_WLAST;
    assign DMEM_AXI_WVALID  = S_AXI_WVALID && !w_route_empty && (w_owner == DtcmIdx);
    assign DMEM_AXI_BREADY  = S_AXI_BREADY && !b_route_empty && (b_owner == DtcmIdx);
    assign DMEM_AXI_RREADY  = S_AXI_RREADY && !r_route_empty && (r_owner == DtcmIdx);

    assign DM_AXI_ARID    = S_AXI_ARID;
    assign DM_AXI_ARADDR  = S_AXI_ARADDR;
    assign DM_AXI_ARLEN   = S_AXI_ARLEN;
    assign DM_AXI_ARSIZE  = S_AXI_ARSIZE;
    assign DM_AXI_ARBURST = S_AXI_ARBURST;
    assign DM_AXI_ARLOCK  = S_AXI_ARLOCK;
    assign DM_AXI_ARCACHE = S_AXI_ARCACHE;
    assign DM_AXI_ARPROT  = S_AXI_ARPROT;
    assign DM_AXI_ARVALID = S_AXI_ARVALID && ar_target_valid && (ar_target == DmIdx) && !r_route_full;
    assign DM_AXI_AWID    = S_AXI_AWID;
    assign DM_AXI_AWADDR  = S_AXI_AWADDR;
    assign DM_AXI_AWLEN   = S_AXI_AWLEN;
    assign DM_AXI_AWSIZE  = S_AXI_AWSIZE;
    assign DM_AXI_AWBURST = S_AXI_AWBURST;
    assign DM_AXI_AWLOCK  = S_AXI_AWLOCK;
    assign DM_AXI_AWCACHE = S_AXI_AWCACHE;
    assign DM_AXI_AWPROT  = S_AXI_AWPROT;
    assign DM_AXI_AWVALID = S_AXI_AWVALID && aw_target_valid && (aw_target == DmIdx) && !w_route_full && !b_route_full;
    assign DM_AXI_WDATA   = S_AXI_WDATA;
    assign DM_AXI_WSTRB   = S_AXI_WSTRB;
    assign DM_AXI_WLAST   = S_AXI_WLAST;
    assign DM_AXI_WVALID  = S_AXI_WVALID && !w_route_empty && (w_owner == DmIdx);
    assign DM_AXI_BREADY  = S_AXI_BREADY && !b_route_empty && (b_owner == DmIdx);
    assign DM_AXI_RREADY  = S_AXI_RREADY && !r_route_empty && (r_owner == DmIdx);

    assign OM0_AXI_ACLK    = clk;
    assign OM0_AXI_ARESETN = rst_n;
    assign OM1_AXI_ACLK    = clk;
    assign OM1_AXI_ARESETN = rst_n;
    assign OM2_AXI_ACLK    = clk;
    assign OM2_AXI_ARESETN = rst_n;

    assign OM0_AXI_ARADDR  = S_AXI_ARADDR;
    assign OM0_AXI_ARPROT  = S_AXI_ARPROT;
    assign OM0_AXI_ARVALID = S_AXI_ARVALID && ar_target_valid && (ar_target == ApbIdx) && !r_route_full;
    assign OM1_AXI_ARADDR  = S_AXI_ARADDR;
    assign OM1_AXI_ARPROT  = S_AXI_ARPROT;
    assign OM1_AXI_ARVALID = S_AXI_ARVALID && ar_target_valid && (ar_target == ClintIdx) && !r_route_full;
    assign OM2_AXI_ARADDR  = S_AXI_ARADDR;
    assign OM2_AXI_ARPROT  = S_AXI_ARPROT;
    assign OM2_AXI_ARVALID = S_AXI_ARVALID && ar_target_valid && (ar_target == PlicIdx) && !r_route_full;

    assign OM0_AXI_AWADDR  = S_AXI_AWADDR;
    assign OM0_AXI_AWPROT  = S_AXI_AWPROT;
    assign OM0_AXI_AWVALID = S_AXI_AWVALID && aw_target_valid && (aw_target == ApbIdx) && !w_route_full && !b_route_full;
    assign OM1_AXI_AWADDR  = S_AXI_AWADDR;
    assign OM1_AXI_AWPROT  = S_AXI_AWPROT;
    assign OM1_AXI_AWVALID = S_AXI_AWVALID && aw_target_valid && (aw_target == ClintIdx) && !w_route_full && !b_route_full;
    assign OM2_AXI_AWADDR  = S_AXI_AWADDR;
    assign OM2_AXI_AWPROT  = S_AXI_AWPROT;
    assign OM2_AXI_AWVALID = S_AXI_AWVALID && aw_target_valid && (aw_target == PlicIdx) && !w_route_full && !b_route_full;

    assign OM0_AXI_WDATA  = S_AXI_WDATA;
    assign OM0_AXI_WSTRB  = S_AXI_WSTRB;
    assign OM0_AXI_WVALID = S_AXI_WVALID && !w_route_empty && (w_owner == ApbIdx);
    assign OM1_AXI_WDATA  = S_AXI_WDATA;
    assign OM1_AXI_WSTRB  = S_AXI_WSTRB;
    assign OM1_AXI_WVALID = S_AXI_WVALID && !w_route_empty && (w_owner == ClintIdx);
    assign OM2_AXI_WDATA  = S_AXI_WDATA;
    assign OM2_AXI_WSTRB  = S_AXI_WSTRB;
    assign OM2_AXI_WVALID = S_AXI_WVALID && !w_route_empty && (w_owner == PlicIdx);

    assign OM0_AXI_BREADY = S_AXI_BREADY && !b_route_empty && (b_owner == ApbIdx);
    assign OM1_AXI_BREADY = S_AXI_BREADY && !b_route_empty && (b_owner == ClintIdx);
    assign OM2_AXI_BREADY = S_AXI_BREADY && !b_route_empty && (b_owner == PlicIdx);
    assign OM0_AXI_RREADY = S_AXI_RREADY && !r_route_empty && (r_owner == ApbIdx);
    assign OM1_AXI_RREADY = S_AXI_RREADY && !r_route_empty && (r_owner == ClintIdx);
    assign OM2_AXI_RREADY = S_AXI_RREADY && !r_route_empty && (r_owner == PlicIdx);

    assign S_AXI_RID = (r_owner == ItcmIdx) ? IMEM_AXI_RID :
                       (r_owner == DtcmIdx) ? DMEM_AXI_RID :
                       (r_owner == DmIdx)   ? DM_AXI_RID :
                       '0;
    assign S_AXI_RDATA = (r_owner == ItcmIdx)  ? IMEM_AXI_RDATA :
                         (r_owner == DtcmIdx)  ? DMEM_AXI_RDATA :
                         (r_owner == ApbIdx)   ? OM0_AXI_RDATA :
                         (r_owner == ClintIdx) ? OM1_AXI_RDATA :
                         (r_owner == PlicIdx)  ? OM2_AXI_RDATA :
                         (r_owner == DmIdx)    ? DM_AXI_RDATA :
                         '0;
    assign S_AXI_RRESP = (r_owner == ItcmIdx)  ? IMEM_AXI_RRESP :
                         (r_owner == DtcmIdx)  ? DMEM_AXI_RRESP :
                         (r_owner == ApbIdx)   ? OM0_AXI_RRESP :
                         (r_owner == ClintIdx) ? OM1_AXI_RRESP :
                         (r_owner == PlicIdx)  ? OM2_AXI_RRESP :
                         (r_owner == DmIdx)    ? DM_AXI_RRESP :
                         '0;
    assign S_AXI_RLAST = !r_route_empty && current_r_last;
    assign S_AXI_RUSER = 4'b0;
    assign S_AXI_RVALID = !r_route_empty && current_r_valid;

    assign S_AXI_BID = (b_owner == ItcmIdx) ? IMEM_AXI_BID :
                       (b_owner == DtcmIdx) ? DMEM_AXI_BID :
                       (b_owner == DmIdx)   ? DM_AXI_BID :
                       '0;
    assign S_AXI_BRESP = (b_owner == ItcmIdx)  ? IMEM_AXI_BRESP :
                         (b_owner == DtcmIdx)  ? DMEM_AXI_BRESP :
                         (b_owner == ApbIdx)   ? OM0_AXI_BRESP :
                         (b_owner == ClintIdx) ? OM1_AXI_BRESP :
                         (b_owner == PlicIdx)  ? OM2_AXI_BRESP :
                         (b_owner == DmIdx)    ? DM_AXI_BRESP :
                         '0;
    assign S_AXI_BVALID = !b_route_empty && current_b_valid;

endmodule
