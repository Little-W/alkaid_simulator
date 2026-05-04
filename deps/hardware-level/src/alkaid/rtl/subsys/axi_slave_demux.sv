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

// AXI-Lite 1对多 Crossbar
module axi_slave_demux #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32
) (
    input wire clk,
    input wire rst_n,

    // Single AXI-Lite master input
    input  wire [C_AXI_ID_WIDTH-1:0]   S_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [2:0]                  S_AXI_AWPROT,
    input  wire                        S_AXI_AWVALID,
    output wire                        S_AXI_AWREADY,

    input  wire [C_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                        S_AXI_WVALID,
    output wire                        S_AXI_WREADY,

    output wire [C_AXI_ID_WIDTH-1:0]   S_AXI_BID,
    output wire [1:0]                  S_AXI_BRESP,
    output wire                        S_AXI_BVALID,
    input  wire                        S_AXI_BREADY,

    input  wire [C_AXI_ID_WIDTH-1:0]   S_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [2:0]                  S_AXI_ARPROT,
    input  wire                        S_AXI_ARVALID,
    output wire                        S_AXI_ARREADY,

    output wire [C_AXI_ID_WIDTH-1:0]   S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [1:0]                  S_AXI_RRESP,
    output wire                        S_AXI_RVALID,
    input  wire                        S_AXI_RREADY,

    // APB AXI-lite interface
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

    // CLINT AXI-lite interface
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

    // PLIC AXI-lite interface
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

    // Simulator MMIO AXI-lite interface
    output wire                                OM3_AXI_ACLK,
    output wire                                OM3_AXI_ARESETN,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM3_AXI_AWADDR,
    output wire [                   2 : 0] OM3_AXI_AWPROT,
    output wire                                OM3_AXI_AWVALID,
    input  wire                                OM3_AXI_AWREADY,
    output wire [  C_AXI_DATA_WIDTH-1 : 0] OM3_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0] OM3_AXI_WSTRB,
    output wire                                OM3_AXI_WVALID,
    input  wire                                OM3_AXI_WREADY,
    input  wire [                   1 : 0] OM3_AXI_BRESP,
    input  wire                                OM3_AXI_BVALID,
    output wire                                OM3_AXI_BREADY,
    output wire [  C_AXI_ADDR_WIDTH-1 : 0] OM3_AXI_ARADDR,
    output wire [                   2 : 0] OM3_AXI_ARPROT,
    output wire                                OM3_AXI_ARVALID,
    input  wire                                OM3_AXI_ARREADY,
    input  wire [  C_AXI_DATA_WIDTH-1 : 0] OM3_AXI_RDATA,
    input  wire [                   1 : 0] OM3_AXI_RRESP,
    input  wire                                OM3_AXI_RVALID,
    output wire                                OM3_AXI_RREADY,

    // IMEM AXI-Lite interface
    output wire [C_AXI_ADDR_WIDTH-1:0] IMEM_AXI_AWADDR,
    output wire [2:0]                  IMEM_AXI_AWPROT,
    output wire                        IMEM_AXI_AWVALID,
    input  wire                        IMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] IMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] IMEM_AXI_WSTRB,
    output wire                        IMEM_AXI_WVALID,
    input  wire                        IMEM_AXI_WREADY,
    input  wire [1:0]                  IMEM_AXI_BRESP,
    input  wire                        IMEM_AXI_BVALID,
    output wire                        IMEM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0] IMEM_AXI_ARADDR,
    output wire [2:0]                  IMEM_AXI_ARPROT,
    output wire                        IMEM_AXI_ARVALID,
    input  wire                        IMEM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] IMEM_AXI_RDATA,
    input  wire [1:0]                  IMEM_AXI_RRESP,
    input  wire                        IMEM_AXI_RVALID,
    output wire                        IMEM_AXI_RREADY,

    // DMEM AXI-Lite interface
    output wire [C_AXI_ADDR_WIDTH-1:0] DMEM_AXI_AWADDR,
    output wire [2:0]                  DMEM_AXI_AWPROT,
    output wire                        DMEM_AXI_AWVALID,
    input  wire                        DMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] DMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DMEM_AXI_WSTRB,
    output wire                        DMEM_AXI_WVALID,
    input  wire                        DMEM_AXI_WREADY,
    input  wire [1:0]                  DMEM_AXI_BRESP,
    input  wire                        DMEM_AXI_BVALID,
    output wire                        DMEM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0] DMEM_AXI_ARADDR,
    output wire [2:0]                  DMEM_AXI_ARPROT,
    output wire                        DMEM_AXI_ARVALID,
    input  wire                        DMEM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] DMEM_AXI_RDATA,
    input  wire [1:0]                  DMEM_AXI_RRESP,
    input  wire                        DMEM_AXI_RVALID,
    output wire                        DMEM_AXI_RREADY,

    // DM AXI-Lite interface
    output wire [C_AXI_ADDR_WIDTH-1:0] DM_AXI_AWADDR,
    output wire [2:0]                  DM_AXI_AWPROT,
    output wire                        DM_AXI_AWVALID,
    input  wire                        DM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] DM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DM_AXI_WSTRB,
    output wire                        DM_AXI_WVALID,
    input  wire                        DM_AXI_WREADY,
    input  wire [1:0]                  DM_AXI_BRESP,
    input  wire                        DM_AXI_BVALID,
    output wire                        DM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0] DM_AXI_ARADDR,
    output wire [2:0]                  DM_AXI_ARPROT,
    output wire                        DM_AXI_ARVALID,
    input  wire                        DM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] DM_AXI_RDATA,
    input  wire [1:0]                  DM_AXI_RRESP,
    input  wire                        DM_AXI_RVALID,
    output wire                        DM_AXI_RREADY
);

    localparam int NumSlaves = 7;

    localparam int ItcmIdx = 0;
    localparam int DtcmIdx = 1;
    localparam int ApbIdx = 2;
    localparam int ClintIdx = 3;
    localparam int PlicIdx = 4;
    localparam int DmIdx = 5;
    localparam int SimIdx = 6;
    localparam int IdFifoDepth = 4;
    localparam int IdFifoPtrWidth = $clog2(IdFifoDepth);
    localparam int IdFifoCntWidth = $clog2(IdFifoDepth + 1);

    reg [C_AXI_ID_WIDTH-1:0] r_id_fifo [0:NumSlaves-1][0:IdFifoDepth-1];
    reg [C_AXI_ID_WIDTH-1:0] b_id_fifo [0:NumSlaves-1][0:IdFifoDepth-1];
    reg [NumSlaves-1:0] w_route_fifo [0:IdFifoDepth-1];
    reg [IdFifoPtrWidth-1:0] r_id_wr_ptr [0:NumSlaves-1];
    reg [IdFifoPtrWidth-1:0] r_id_rd_ptr [0:NumSlaves-1];
    reg [IdFifoPtrWidth-1:0] b_id_wr_ptr [0:NumSlaves-1];
    reg [IdFifoPtrWidth-1:0] b_id_rd_ptr [0:NumSlaves-1];
    reg [IdFifoPtrWidth-1:0] w_route_wr_ptr;
    reg [IdFifoPtrWidth-1:0] w_route_rd_ptr;
    reg [IdFifoCntWidth-1:0] r_id_count [0:NumSlaves-1];
    reg [IdFifoCntWidth-1:0] b_id_count [0:NumSlaves-1];
    reg [IdFifoCntWidth-1:0] w_route_count;

    wire [NumSlaves-1:0] r_id_full;
    wire [NumSlaves-1:0] b_id_full;
    wire [NumSlaves-1:0] r_resp_valid;
    wire [NumSlaves-1:0] b_resp_valid;
    wire w_route_empty;
    wire w_route_full;
    wire w_route_bypass;
    wire w_route_push;
    wire w_route_pop;
    wire [NumSlaves-1:0] w_route_sel;

    wire [NumSlaves-1:0] addr_decode_r;
    assign addr_decode_r[ItcmIdx]  = ((S_AXI_ARADDR >> `ITCM_ADDR_WIDTH) ==
                                      (`ITCM_BASE_ADDR >> `ITCM_ADDR_WIDTH));
    assign addr_decode_r[DtcmIdx]  = ((S_AXI_ARADDR >> `DTCM_ADDR_WIDTH) ==
                                      (`DTCM_BASE_ADDR >> `DTCM_ADDR_WIDTH));
    assign addr_decode_r[ApbIdx]   = ((S_AXI_ARADDR >> `APB_ADDR_WIDTH) ==
                                      (`APB_BASE_ADDR >> `APB_ADDR_WIDTH));
    assign addr_decode_r[ClintIdx] = ((S_AXI_ARADDR >> `CLINT_AXI_ADDR_WIDTH) ==
                                      (`CLINT_BASE_ADDR >> `CLINT_AXI_ADDR_WIDTH));
    assign addr_decode_r[PlicIdx]  = ((S_AXI_ARADDR >> `PLIC_AXI_ADDR_WIDTH) ==
                                      (`PLIC_BASE_ADDR >> `PLIC_AXI_ADDR_WIDTH));
    assign addr_decode_r[DmIdx]    = ((S_AXI_ARADDR >> `DM_ADDR_WIDTH) ==
                                      (`DM_BASE_ADDR >> `DM_ADDR_WIDTH));
    assign addr_decode_r[SimIdx]   = ((S_AXI_ARADDR >> `SIM_MMIO_ADDR_WIDTH) ==
                                      (`SIM_MMIO_BASE_ADDR >> `SIM_MMIO_ADDR_WIDTH));

    wire [NumSlaves-1:0] addr_decode_w;
    assign addr_decode_w[ItcmIdx]  = ((S_AXI_AWADDR >> `ITCM_ADDR_WIDTH) ==
                                      (`ITCM_BASE_ADDR >> `ITCM_ADDR_WIDTH));
    assign addr_decode_w[DtcmIdx]  = ((S_AXI_AWADDR >> `DTCM_ADDR_WIDTH) ==
                                      (`DTCM_BASE_ADDR >> `DTCM_ADDR_WIDTH));
    assign addr_decode_w[ApbIdx]   = ((S_AXI_AWADDR >> `APB_ADDR_WIDTH) ==
                                      (`APB_BASE_ADDR >> `APB_ADDR_WIDTH));
    assign addr_decode_w[ClintIdx] = ((S_AXI_AWADDR >> `CLINT_AXI_ADDR_WIDTH) ==
                                      (`CLINT_BASE_ADDR >> `CLINT_AXI_ADDR_WIDTH));
    assign addr_decode_w[PlicIdx]  = ((S_AXI_AWADDR >> `PLIC_AXI_ADDR_WIDTH) ==
                                      (`PLIC_BASE_ADDR >> `PLIC_AXI_ADDR_WIDTH));
    assign addr_decode_w[DmIdx]    = ((S_AXI_AWADDR >> `DM_ADDR_WIDTH) ==
                                      (`DM_BASE_ADDR >> `DM_ADDR_WIDTH));
    assign addr_decode_w[SimIdx]   = ((S_AXI_AWADDR >> `SIM_MMIO_ADDR_WIDTH) ==
                                      (`SIM_MMIO_BASE_ADDR >> `SIM_MMIO_ADDR_WIDTH));

    wire [NumSlaves-1:0] ar_grant;
    wire [NumSlaves-1:0] aw_grant;
    wire [NumSlaves-1:0] select_r;
    wire [NumSlaves-1:0] select_w;
    wire [NumSlaves-1:0] select_b;

    wire [3:0] r_outstanding_cnt[NumSlaves];
    wire [3:0] w_outstanding_cnt[NumSlaves];
    wire [3:0] b_outstanding_cnt[NumSlaves];

    wire [NumSlaves-1:0] has_active_r;
    wire [NumSlaves-1:0] has_active_w;
    wire [NumSlaves-1:0] has_active_b;
    wire [NumSlaves-1:0] has_active_r_nxt;
    wire [NumSlaves-1:0] has_active_w_nxt;
    wire [NumSlaves-1:0] has_active_b_nxt;

    wire [NumSlaves-1:0] ar_trans;
    wire [NumSlaves-1:0] r_trans;
    wire [NumSlaves-1:0] aw_trans;
    wire [NumSlaves-1:0] w_trans;
    wire [NumSlaves-1:0] b_trans;

    assign ar_trans[ItcmIdx]  = S_AXI_ARVALID && S_AXI_ARREADY && addr_decode_r[ItcmIdx];
    assign ar_trans[DtcmIdx]  = S_AXI_ARVALID && S_AXI_ARREADY && addr_decode_r[DtcmIdx];
    assign ar_trans[ApbIdx]   = S_AXI_ARVALID && S_AXI_ARREADY && addr_decode_r[ApbIdx];
    assign ar_trans[ClintIdx] = S_AXI_ARVALID && S_AXI_ARREADY && addr_decode_r[ClintIdx];
    assign ar_trans[PlicIdx]  = S_AXI_ARVALID && S_AXI_ARREADY && addr_decode_r[PlicIdx];
    assign ar_trans[DmIdx]    = S_AXI_ARVALID && S_AXI_ARREADY && addr_decode_r[DmIdx];
    assign ar_trans[SimIdx]   = S_AXI_ARVALID && S_AXI_ARREADY && addr_decode_r[SimIdx];

    assign r_trans[ItcmIdx]  = S_AXI_RVALID && S_AXI_RREADY && select_r[ItcmIdx];
    assign r_trans[DtcmIdx]  = S_AXI_RVALID && S_AXI_RREADY && select_r[DtcmIdx];
    assign r_trans[ApbIdx]   = S_AXI_RVALID && S_AXI_RREADY && select_r[ApbIdx];
    assign r_trans[ClintIdx] = S_AXI_RVALID && S_AXI_RREADY && select_r[ClintIdx];
    assign r_trans[PlicIdx]  = S_AXI_RVALID && S_AXI_RREADY && select_r[PlicIdx];
    assign r_trans[DmIdx]    = S_AXI_RVALID && S_AXI_RREADY && select_r[DmIdx];
    assign r_trans[SimIdx]   = S_AXI_RVALID && S_AXI_RREADY && select_r[SimIdx];

    assign aw_trans[ItcmIdx]  = S_AXI_AWVALID && S_AXI_AWREADY && addr_decode_w[ItcmIdx];
    assign aw_trans[DtcmIdx]  = S_AXI_AWVALID && S_AXI_AWREADY && addr_decode_w[DtcmIdx];
    assign aw_trans[ApbIdx]   = S_AXI_AWVALID && S_AXI_AWREADY && addr_decode_w[ApbIdx];
    assign aw_trans[ClintIdx] = S_AXI_AWVALID && S_AXI_AWREADY && addr_decode_w[ClintIdx];
    assign aw_trans[PlicIdx]  = S_AXI_AWVALID && S_AXI_AWREADY && addr_decode_w[PlicIdx];
    assign aw_trans[DmIdx]    = S_AXI_AWVALID && S_AXI_AWREADY && addr_decode_w[DmIdx];
    assign aw_trans[SimIdx]   = S_AXI_AWVALID && S_AXI_AWREADY && addr_decode_w[SimIdx];

    assign w_trans[ItcmIdx]  = S_AXI_WVALID && IMEM_AXI_WREADY && select_w[ItcmIdx];
    assign w_trans[DtcmIdx]  = S_AXI_WVALID && DMEM_AXI_WREADY && select_w[DtcmIdx];
    assign w_trans[ApbIdx]   = S_AXI_WVALID && OM0_AXI_WREADY && select_w[ApbIdx];
    assign w_trans[ClintIdx] = S_AXI_WVALID && OM1_AXI_WREADY && select_w[ClintIdx];
    assign w_trans[PlicIdx]  = S_AXI_WVALID && OM2_AXI_WREADY && select_w[PlicIdx];
    assign w_trans[DmIdx]    = S_AXI_WVALID && DM_AXI_WREADY && select_w[DmIdx];
    assign w_trans[SimIdx]   = S_AXI_WVALID && OM3_AXI_WREADY && select_w[SimIdx];

    assign b_trans[ItcmIdx]  = IMEM_AXI_BVALID && S_AXI_BREADY && select_b[ItcmIdx];
    assign b_trans[DtcmIdx]  = DMEM_AXI_BVALID && S_AXI_BREADY && select_b[DtcmIdx];
    assign b_trans[ApbIdx]   = OM0_AXI_BVALID && S_AXI_BREADY && select_b[ApbIdx];
    assign b_trans[ClintIdx] = OM1_AXI_BVALID && S_AXI_BREADY && select_b[ClintIdx];
    assign b_trans[PlicIdx]  = OM2_AXI_BVALID && S_AXI_BREADY && select_b[PlicIdx];
    assign b_trans[DmIdx]    = DM_AXI_BVALID && S_AXI_BREADY && select_b[DmIdx];
    assign b_trans[SimIdx]   = OM3_AXI_BVALID && S_AXI_BREADY && select_b[SimIdx];

    reg [6:0] slave_sel_r;
    reg [6:0] slave_sel_w;
    reg [6:0] slave_sel_b;

    wire [6:0] active_r = has_active_r;
    wire [6:0] active_w = has_active_w;
    wire [6:0] active_b = has_active_b;

    wire [6:0] active_r_nxt = has_active_r_nxt;
    wire [6:0] active_w_nxt = has_active_w_nxt;
    wire [6:0] active_b_nxt = has_active_b_nxt;

    assign w_route_empty = (w_route_count == '0);
    assign w_route_full  = (w_route_count == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign w_route_bypass = w_route_empty && S_AXI_AWVALID && S_AXI_AWREADY;
    assign w_route_sel = w_route_empty ? (w_route_bypass ? addr_decode_w : '0) :
                         w_route_fifo[w_route_rd_ptr];
    assign w_route_push = S_AXI_AWVALID && S_AXI_AWREADY && !(w_route_bypass && S_AXI_WVALID && S_AXI_WREADY);
    assign w_route_pop  = S_AXI_WVALID && S_AXI_WREADY && !w_route_bypass;

    assign r_id_full[ItcmIdx]  = (r_id_count[ItcmIdx]  == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign r_id_full[DtcmIdx]  = (r_id_count[DtcmIdx]  == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign r_id_full[ApbIdx]   = (r_id_count[ApbIdx]   == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign r_id_full[ClintIdx] = (r_id_count[ClintIdx] == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign r_id_full[PlicIdx]  = (r_id_count[PlicIdx]  == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign r_id_full[DmIdx]    = (r_id_count[DmIdx]    == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign r_id_full[SimIdx]   = (r_id_count[SimIdx]   == IdFifoDepth[IdFifoCntWidth-1:0]);

    assign b_id_full[ItcmIdx]  = (b_id_count[ItcmIdx]  == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign b_id_full[DtcmIdx]  = (b_id_count[DtcmIdx]  == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign b_id_full[ApbIdx]   = (b_id_count[ApbIdx]   == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign b_id_full[ClintIdx] = (b_id_count[ClintIdx] == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign b_id_full[PlicIdx]  = (b_id_count[PlicIdx]  == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign b_id_full[DmIdx]    = (b_id_count[DmIdx]    == IdFifoDepth[IdFifoCntWidth-1:0]);
    assign b_id_full[SimIdx]   = (b_id_count[SimIdx]   == IdFifoDepth[IdFifoCntWidth-1:0]);

    assign r_resp_valid[ItcmIdx]  = IMEM_AXI_RVALID && (r_id_count[ItcmIdx]  != '0);
    assign r_resp_valid[DtcmIdx]  = DMEM_AXI_RVALID && (r_id_count[DtcmIdx]  != '0);
    assign r_resp_valid[ApbIdx]   = OM0_AXI_RVALID  && (r_id_count[ApbIdx]   != '0);
    assign r_resp_valid[ClintIdx] = OM1_AXI_RVALID  && (r_id_count[ClintIdx] != '0);
    assign r_resp_valid[PlicIdx]  = OM2_AXI_RVALID  && (r_id_count[PlicIdx]  != '0);
    assign r_resp_valid[DmIdx]    = DM_AXI_RVALID   && (r_id_count[DmIdx]    != '0);
    assign r_resp_valid[SimIdx]   = OM3_AXI_RVALID  && (r_id_count[SimIdx]   != '0);

    assign b_resp_valid[ItcmIdx]  = IMEM_AXI_BVALID && (b_id_count[ItcmIdx]  != '0);
    assign b_resp_valid[DtcmIdx]  = DMEM_AXI_BVALID && (b_id_count[DtcmIdx]  != '0);
    assign b_resp_valid[ApbIdx]   = OM0_AXI_BVALID  && (b_id_count[ApbIdx]   != '0);
    assign b_resp_valid[ClintIdx] = OM1_AXI_BVALID  && (b_id_count[ClintIdx] != '0);
    assign b_resp_valid[PlicIdx]  = OM2_AXI_BVALID  && (b_id_count[PlicIdx]  != '0);
    assign b_resp_valid[DmIdx]    = DM_AXI_BVALID   && (b_id_count[DmIdx]    != '0);
    assign b_resp_valid[SimIdx]   = OM3_AXI_BVALID  && (b_id_count[SimIdx]   != '0);

    always @(posedge clk) begin
        if (!rst_n) begin
            slave_sel_r <= 7'b0000001;
        end else begin
            case (active_r_nxt)
                7'b0000000: slave_sel_r <= 7'b0000000;
                7'b0000001: slave_sel_r <= 7'b0000001;
                7'b0000010: slave_sel_r <= 7'b0000010;
                7'b0000100: slave_sel_r <= 7'b0000100;
                7'b0001000: slave_sel_r <= 7'b0001000;
                7'b0010000: slave_sel_r <= 7'b0010000;
                7'b0100000: slave_sel_r <= 7'b0100000;
                7'b1000000: slave_sel_r <= 7'b1000000;
                default:   slave_sel_r <= slave_sel_r;
            endcase
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            slave_sel_b <= 7'b0000001;
        end else begin
            case (active_b_nxt)
                7'b0000000: slave_sel_b <= 7'b0000000;
                7'b0000001: slave_sel_b <= 7'b0000001;
                7'b0000010: slave_sel_b <= 7'b0000010;
                7'b0000100: slave_sel_b <= 7'b0000100;
                7'b0001000: slave_sel_b <= 7'b0001000;
                7'b0010000: slave_sel_b <= 7'b0010000;
                7'b0100000: slave_sel_b <= 7'b0100000;
                7'b1000000: slave_sel_b <= 7'b1000000;
                default:   slave_sel_b <= slave_sel_b;
            endcase
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            slave_sel_w <= 7'b0000001;
        end else begin
            case (active_w_nxt)
                7'b0000000: slave_sel_w <= 7'b0000000;
                7'b0000001: slave_sel_w <= 7'b0000001;
                7'b0000010: slave_sel_w <= 7'b0000010;
                7'b0000100: slave_sel_w <= 7'b0000100;
                7'b0001000: slave_sel_w <= 7'b0001000;
                7'b0010000: slave_sel_w <= 7'b0010000;
                7'b0100000: slave_sel_w <= 7'b0100000;
                7'b1000000: slave_sel_w <= 7'b1000000;
                default:   slave_sel_w <= slave_sel_w;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            w_route_wr_ptr <= '0;
            w_route_rd_ptr <= '0;
            w_route_count  <= '0;
            for (int j = 0; j < IdFifoDepth; j++) begin
                w_route_fifo[j] <= '0;
            end
            for (int s = 0; s < NumSlaves; s++) begin
                r_id_wr_ptr[s] <= '0;
                r_id_rd_ptr[s] <= '0;
                b_id_wr_ptr[s] <= '0;
                b_id_rd_ptr[s] <= '0;
                r_id_count[s]  <= '0;
                b_id_count[s]  <= '0;
                for (int j = 0; j < IdFifoDepth; j++) begin
                    r_id_fifo[s][j] <= '0;
                    b_id_fifo[s][j] <= '0;
                end
            end
        end else begin
            case ({w_route_push, w_route_pop})
                2'b10: begin
                    w_route_fifo[w_route_wr_ptr] <= addr_decode_w;
                    w_route_wr_ptr <= (w_route_wr_ptr + 1'b1) % IdFifoDepth;
                    w_route_count <= w_route_count + 1'b1;
                end
                2'b01: begin
                    w_route_rd_ptr <= (w_route_rd_ptr + 1'b1) % IdFifoDepth;
                    w_route_count <= w_route_count - 1'b1;
                end
                2'b11: begin
                    w_route_fifo[w_route_wr_ptr] <= addr_decode_w;
                    w_route_wr_ptr <= (w_route_wr_ptr + 1'b1) % IdFifoDepth;
                    w_route_rd_ptr <= (w_route_rd_ptr + 1'b1) % IdFifoDepth;
                end
                default: begin end
            endcase

            for (int s = 0; s < NumSlaves; s++) begin
                case ({ar_trans[s], r_trans[s]})
                    2'b10: begin
                        r_id_fifo[s][r_id_wr_ptr[s]] <= S_AXI_ARID;
                        r_id_wr_ptr[s] <= (r_id_wr_ptr[s] + 1'b1) % IdFifoDepth;
                        r_id_count[s] <= r_id_count[s] + 1'b1;
                    end
                    2'b01: begin
                        r_id_rd_ptr[s] <= (r_id_rd_ptr[s] + 1'b1) % IdFifoDepth;
                        r_id_count[s] <= r_id_count[s] - 1'b1;
                    end
                    2'b11: begin
                        r_id_fifo[s][r_id_wr_ptr[s]] <= S_AXI_ARID;
                        r_id_wr_ptr[s] <= (r_id_wr_ptr[s] + 1'b1) % IdFifoDepth;
                        r_id_rd_ptr[s] <= (r_id_rd_ptr[s] + 1'b1) % IdFifoDepth;
                    end
                    default: begin end
                endcase

                case ({aw_trans[s], b_trans[s]})
                    2'b10: begin
                        b_id_fifo[s][b_id_wr_ptr[s]] <= S_AXI_AWID;
                        b_id_wr_ptr[s] <= (b_id_wr_ptr[s] + 1'b1) % IdFifoDepth;
                        b_id_count[s] <= b_id_count[s] + 1'b1;
                    end
                    2'b01: begin
                        b_id_rd_ptr[s] <= (b_id_rd_ptr[s] + 1'b1) % IdFifoDepth;
                        b_id_count[s] <= b_id_count[s] - 1'b1;
                    end
                    2'b11: begin
                        b_id_fifo[s][b_id_wr_ptr[s]] <= S_AXI_AWID;
                        b_id_wr_ptr[s] <= (b_id_wr_ptr[s] + 1'b1) % IdFifoDepth;
                        b_id_rd_ptr[s] <= (b_id_rd_ptr[s] + 1'b1) % IdFifoDepth;
                    end
                    default: begin end
                endcase
            end
        end
    end

    genvar i;
    generate
        for (i = 0; i < NumSlaves; i = i + 1) begin : gen_r_counters
            bus_trans_cnt r_counter (
                .clk                       (clk),
                .rst_n                     (rst_n),
                .transaction_start         (ar_trans[i]),
                .transaction_end           (r_trans[i]),
                .outstanding_count         (r_outstanding_cnt[i]),
                .outstanding_count_nxt     (),
                .has_active_transaction    (has_active_r[i]),
                .has_active_transaction_nxt(has_active_r_nxt[i])
            );
        end
    endgenerate

    generate
        for (i = 0; i < NumSlaves; i = i + 1) begin : gen_w_counters
            bus_trans_cnt w_counter (
                .clk                       (clk),
                .rst_n                     (rst_n),
                .transaction_start         (aw_trans[i]),
                .transaction_end           (w_trans[i]),
                .outstanding_count         (w_outstanding_cnt[i]),
                .outstanding_count_nxt     (),
                .has_active_transaction    (has_active_w[i]),
                .has_active_transaction_nxt(has_active_w_nxt[i])
            );
        end
    endgenerate

    generate
        for (i = 0; i < NumSlaves; i = i + 1) begin : gen_b_counters
            bus_trans_cnt b_counter (
                .clk                       (clk),
                .rst_n                     (rst_n),
                .transaction_start         (aw_trans[i]),
                .transaction_end           (b_trans[i]),
                .outstanding_count         (b_outstanding_cnt[i]),
                .outstanding_count_nxt     (),
                .has_active_transaction    (has_active_b[i]),
                .has_active_transaction_nxt(has_active_b_nxt[i])
            );
        end
    endgenerate

    generate
        for (i = 0; i < NumSlaves; i = i + 1) begin : gen_ar_grant
            assign ar_grant[i] = S_AXI_ARVALID && addr_decode_r[i];
        end
    endgenerate

    generate
        for (i = 0; i < NumSlaves; i = i + 1) begin : gen_aw_grant
            assign aw_grant[i] = S_AXI_AWVALID && addr_decode_w[i];
        end
    endgenerate

    generate
        for (i = 0; i < NumSlaves; i = i + 1) begin : gen_channel_select
            assign select_w[i] = w_route_sel[i];
        end
    endgenerate

    assign select_r[ItcmIdx]  = r_resp_valid[ItcmIdx];
    assign select_r[DtcmIdx]  = !select_r[ItcmIdx]  && r_resp_valid[DtcmIdx];
    assign select_r[ApbIdx]   = !select_r[ItcmIdx]  && !select_r[DtcmIdx] &&
                                r_resp_valid[ApbIdx];
    assign select_r[ClintIdx] = !select_r[ItcmIdx]  && !select_r[DtcmIdx] &&
                                !select_r[ApbIdx] && r_resp_valid[ClintIdx];
    assign select_r[PlicIdx]  = !select_r[ItcmIdx]  && !select_r[DtcmIdx] &&
                                !select_r[ApbIdx] && !select_r[ClintIdx] &&
                                r_resp_valid[PlicIdx];
    assign select_r[DmIdx]    = !select_r[ItcmIdx]  && !select_r[DtcmIdx] &&
                                !select_r[ApbIdx] && !select_r[ClintIdx] &&
                                !select_r[PlicIdx] && r_resp_valid[DmIdx];
    assign select_r[SimIdx]   = !select_r[ItcmIdx]  && !select_r[DtcmIdx] &&
                                !select_r[ApbIdx] && !select_r[ClintIdx] &&
                                !select_r[PlicIdx] && !select_r[DmIdx] &&
                                r_resp_valid[SimIdx];

    assign select_b[ItcmIdx]  = b_resp_valid[ItcmIdx];
    assign select_b[DtcmIdx]  = !select_b[ItcmIdx]  && b_resp_valid[DtcmIdx];
    assign select_b[ApbIdx]   = !select_b[ItcmIdx]  && !select_b[DtcmIdx] &&
                                b_resp_valid[ApbIdx];
    assign select_b[ClintIdx] = !select_b[ItcmIdx]  && !select_b[DtcmIdx] &&
                                !select_b[ApbIdx] && b_resp_valid[ClintIdx];
    assign select_b[PlicIdx]  = !select_b[ItcmIdx]  && !select_b[DtcmIdx] &&
                                !select_b[ApbIdx] && !select_b[ClintIdx] &&
                                b_resp_valid[PlicIdx];
    assign select_b[DmIdx]    = !select_b[ItcmIdx]  && !select_b[DtcmIdx] &&
                                !select_b[ApbIdx] && !select_b[ClintIdx] &&
                                !select_b[PlicIdx] && b_resp_valid[DmIdx];
    assign select_b[SimIdx]   = !select_b[ItcmIdx]  && !select_b[DtcmIdx] &&
                                !select_b[ApbIdx] && !select_b[ClintIdx] &&
                                !select_b[PlicIdx] && !select_b[DmIdx] &&
                                b_resp_valid[SimIdx];

    // IMEM
    assign IMEM_AXI_ARADDR = S_AXI_ARADDR;
    assign IMEM_AXI_ARPROT = S_AXI_ARPROT;
    assign IMEM_AXI_ARVALID = ar_grant[ItcmIdx];
    assign IMEM_AXI_AWADDR = S_AXI_AWADDR;
    assign IMEM_AXI_AWPROT = S_AXI_AWPROT;
    assign IMEM_AXI_AWVALID = aw_grant[ItcmIdx];
    assign IMEM_AXI_WDATA = S_AXI_WDATA;
    assign IMEM_AXI_WSTRB = S_AXI_WSTRB;
    assign IMEM_AXI_WVALID = S_AXI_WVALID && select_w[ItcmIdx];
    assign IMEM_AXI_BREADY = S_AXI_BREADY && select_b[ItcmIdx];
    assign IMEM_AXI_RREADY = S_AXI_RREADY && select_r[ItcmIdx];

    // DMEM
    assign DMEM_AXI_ARADDR = S_AXI_ARADDR;
    assign DMEM_AXI_ARPROT = S_AXI_ARPROT;
    assign DMEM_AXI_ARVALID = ar_grant[DtcmIdx];
    assign DMEM_AXI_AWADDR = S_AXI_AWADDR;
    assign DMEM_AXI_AWPROT = S_AXI_AWPROT;
    assign DMEM_AXI_AWVALID = aw_grant[DtcmIdx];
    assign DMEM_AXI_WDATA = S_AXI_WDATA;
    assign DMEM_AXI_WSTRB = S_AXI_WSTRB;
    assign DMEM_AXI_WVALID = S_AXI_WVALID && select_w[DtcmIdx];
    assign DMEM_AXI_BREADY = S_AXI_BREADY && select_b[DtcmIdx];
    assign DMEM_AXI_RREADY = S_AXI_RREADY && select_r[DtcmIdx];

    // DM
    assign DM_AXI_ARADDR = S_AXI_ARADDR;
    assign DM_AXI_ARPROT = S_AXI_ARPROT;
    assign DM_AXI_ARVALID = ar_grant[DmIdx];
    assign DM_AXI_AWADDR = S_AXI_AWADDR;
    assign DM_AXI_AWPROT = S_AXI_AWPROT;
    assign DM_AXI_AWVALID = aw_grant[DmIdx];
    assign DM_AXI_WDATA = S_AXI_WDATA;
    assign DM_AXI_WSTRB = S_AXI_WSTRB;
    assign DM_AXI_WVALID = S_AXI_WVALID && select_w[DmIdx];
    assign DM_AXI_BREADY = S_AXI_BREADY && select_b[DmIdx];
    assign DM_AXI_RREADY = S_AXI_RREADY && select_r[DmIdx];

    // APB/CLINT/PLIC
    assign OM0_AXI_ACLK = clk;
    assign OM0_AXI_ARESETN = rst_n;
    assign OM1_AXI_ACLK = clk;
    assign OM1_AXI_ARESETN = rst_n;
    assign OM2_AXI_ACLK = clk;
    assign OM2_AXI_ARESETN = rst_n;
    assign OM3_AXI_ACLK = clk;
    assign OM3_AXI_ARESETN = rst_n;

    assign OM0_AXI_ARADDR = S_AXI_ARADDR;
    assign OM0_AXI_ARPROT = S_AXI_ARPROT;
    assign OM0_AXI_ARVALID = ar_grant[ApbIdx];
    assign OM1_AXI_ARADDR = S_AXI_ARADDR;
    assign OM1_AXI_ARPROT = S_AXI_ARPROT;
    assign OM1_AXI_ARVALID = ar_grant[ClintIdx];
    assign OM2_AXI_ARADDR = S_AXI_ARADDR;
    assign OM2_AXI_ARPROT = S_AXI_ARPROT;
    assign OM2_AXI_ARVALID = ar_grant[PlicIdx];
    assign OM3_AXI_ARADDR = S_AXI_ARADDR;
    assign OM3_AXI_ARPROT = S_AXI_ARPROT;
    assign OM3_AXI_ARVALID = ar_grant[SimIdx];

    assign OM0_AXI_AWADDR = S_AXI_AWADDR;
    assign OM0_AXI_AWPROT = S_AXI_AWPROT;
    assign OM0_AXI_AWVALID = aw_grant[ApbIdx];
    assign OM1_AXI_AWADDR = S_AXI_AWADDR;
    assign OM1_AXI_AWPROT = S_AXI_AWPROT;
    assign OM1_AXI_AWVALID = aw_grant[ClintIdx];
    assign OM2_AXI_AWADDR = S_AXI_AWADDR;
    assign OM2_AXI_AWPROT = S_AXI_AWPROT;
    assign OM2_AXI_AWVALID = aw_grant[PlicIdx];
    assign OM3_AXI_AWADDR = S_AXI_AWADDR;
    assign OM3_AXI_AWPROT = S_AXI_AWPROT;
    assign OM3_AXI_AWVALID = aw_grant[SimIdx];

    assign OM0_AXI_WDATA = S_AXI_WDATA;
    assign OM0_AXI_WSTRB = S_AXI_WSTRB;
    assign OM0_AXI_WVALID = S_AXI_WVALID && select_w[ApbIdx];
    assign OM1_AXI_WDATA = S_AXI_WDATA;
    assign OM1_AXI_WSTRB = S_AXI_WSTRB;
    assign OM1_AXI_WVALID = S_AXI_WVALID && select_w[ClintIdx];
    assign OM2_AXI_WDATA = S_AXI_WDATA;
    assign OM2_AXI_WSTRB = S_AXI_WSTRB;
    assign OM2_AXI_WVALID = S_AXI_WVALID && select_w[PlicIdx];
    assign OM3_AXI_WDATA = S_AXI_WDATA;
    assign OM3_AXI_WSTRB = S_AXI_WSTRB;
    assign OM3_AXI_WVALID = S_AXI_WVALID && select_w[SimIdx];

    assign OM0_AXI_BREADY = S_AXI_BREADY && select_b[ApbIdx];
    assign OM1_AXI_BREADY = S_AXI_BREADY && select_b[ClintIdx];
    assign OM2_AXI_BREADY = S_AXI_BREADY && select_b[PlicIdx];
    assign OM3_AXI_BREADY = S_AXI_BREADY && select_b[SimIdx];
    assign OM0_AXI_RREADY = S_AXI_RREADY && select_r[ApbIdx];
    assign OM1_AXI_RREADY = S_AXI_RREADY && select_r[ClintIdx];
    assign OM2_AXI_RREADY = S_AXI_RREADY && select_r[PlicIdx];
    assign OM3_AXI_RREADY = S_AXI_RREADY && select_r[SimIdx];

    assign S_AXI_ARREADY = (addr_decode_r[ItcmIdx] && !r_id_full[ItcmIdx] && IMEM_AXI_ARREADY) ||
                           (addr_decode_r[DtcmIdx] && !r_id_full[DtcmIdx] && DMEM_AXI_ARREADY) ||
                           (addr_decode_r[ApbIdx] && !r_id_full[ApbIdx] && OM0_AXI_ARREADY) ||
                           (addr_decode_r[ClintIdx] && !r_id_full[ClintIdx] && OM1_AXI_ARREADY) ||
                           (addr_decode_r[PlicIdx] && !r_id_full[PlicIdx] && OM2_AXI_ARREADY) ||
                           (addr_decode_r[DmIdx] && !r_id_full[DmIdx] && DM_AXI_ARREADY) ||
                           (addr_decode_r[SimIdx] && !r_id_full[SimIdx] && OM3_AXI_ARREADY);

    assign S_AXI_AWREADY = !w_route_full &&
                           ((addr_decode_w[ItcmIdx] && !b_id_full[ItcmIdx] && IMEM_AXI_AWREADY) ||
                            (addr_decode_w[DtcmIdx] && !b_id_full[DtcmIdx] && DMEM_AXI_AWREADY) ||
                            (addr_decode_w[ApbIdx] && !b_id_full[ApbIdx] && OM0_AXI_AWREADY) ||
                            (addr_decode_w[ClintIdx] && !b_id_full[ClintIdx] && OM1_AXI_AWREADY) ||
                            (addr_decode_w[PlicIdx] && !b_id_full[PlicIdx] && OM2_AXI_AWREADY) ||
                            (addr_decode_w[DmIdx] && !b_id_full[DmIdx] && DM_AXI_AWREADY) ||
                            (addr_decode_w[SimIdx] && !b_id_full[SimIdx] && OM3_AXI_AWREADY));

    assign S_AXI_WREADY = (select_w[ItcmIdx] && IMEM_AXI_WREADY) ||
                          (select_w[DtcmIdx] && DMEM_AXI_WREADY) ||
                          (select_w[ApbIdx] && OM0_AXI_WREADY) ||
                          (select_w[ClintIdx] && OM1_AXI_WREADY) ||
                          (select_w[PlicIdx] && OM2_AXI_WREADY) ||
                          (select_w[DmIdx] && DM_AXI_WREADY) ||
                          (select_w[SimIdx] && OM3_AXI_WREADY);

    assign S_AXI_RID = select_r[ItcmIdx] ? r_id_fifo[ItcmIdx][r_id_rd_ptr[ItcmIdx]] :
                       select_r[DtcmIdx] ? r_id_fifo[DtcmIdx][r_id_rd_ptr[DtcmIdx]] :
                       select_r[ApbIdx]  ? r_id_fifo[ApbIdx][r_id_rd_ptr[ApbIdx]] :
                       select_r[ClintIdx]? r_id_fifo[ClintIdx][r_id_rd_ptr[ClintIdx]] :
                       select_r[PlicIdx] ? r_id_fifo[PlicIdx][r_id_rd_ptr[PlicIdx]] :
                       select_r[DmIdx]   ? r_id_fifo[DmIdx][r_id_rd_ptr[DmIdx]] :
                       select_r[SimIdx]  ? r_id_fifo[SimIdx][r_id_rd_ptr[SimIdx]] : '0;

    assign S_AXI_RDATA = select_r[ItcmIdx] ? IMEM_AXI_RDATA :
                         select_r[DtcmIdx] ? DMEM_AXI_RDATA :
                         select_r[ApbIdx]  ? OM0_AXI_RDATA :
                         select_r[ClintIdx]? OM1_AXI_RDATA :
                         select_r[PlicIdx] ? OM2_AXI_RDATA :
                         select_r[DmIdx]   ? DM_AXI_RDATA :
                         select_r[SimIdx]  ? OM3_AXI_RDATA : '0;

    assign S_AXI_RRESP = select_r[ItcmIdx] ? IMEM_AXI_RRESP :
                         select_r[DtcmIdx] ? DMEM_AXI_RRESP :
                         select_r[ApbIdx]  ? OM0_AXI_RRESP :
                         select_r[ClintIdx]? OM1_AXI_RRESP :
                         select_r[PlicIdx] ? OM2_AXI_RRESP :
                         select_r[DmIdx]   ? DM_AXI_RRESP :
                         select_r[SimIdx]  ? OM3_AXI_RRESP : '0;

    assign S_AXI_RVALID = (select_r[ItcmIdx] && IMEM_AXI_RVALID) ||
                          (select_r[DtcmIdx] && DMEM_AXI_RVALID) ||
                          (select_r[ApbIdx] && OM0_AXI_RVALID) ||
                          (select_r[ClintIdx] && OM1_AXI_RVALID) ||
                          (select_r[PlicIdx] && OM2_AXI_RVALID) ||
                          (select_r[DmIdx] && DM_AXI_RVALID) ||
                          (select_r[SimIdx] && OM3_AXI_RVALID);

    assign S_AXI_BID = select_b[ItcmIdx] ? b_id_fifo[ItcmIdx][b_id_rd_ptr[ItcmIdx]] :
                       select_b[DtcmIdx] ? b_id_fifo[DtcmIdx][b_id_rd_ptr[DtcmIdx]] :
                       select_b[ApbIdx]  ? b_id_fifo[ApbIdx][b_id_rd_ptr[ApbIdx]] :
                       select_b[ClintIdx]? b_id_fifo[ClintIdx][b_id_rd_ptr[ClintIdx]] :
                       select_b[PlicIdx] ? b_id_fifo[PlicIdx][b_id_rd_ptr[PlicIdx]] :
                       select_b[DmIdx]   ? b_id_fifo[DmIdx][b_id_rd_ptr[DmIdx]] :
                       select_b[SimIdx]  ? b_id_fifo[SimIdx][b_id_rd_ptr[SimIdx]] : '0;

    assign S_AXI_BRESP = select_b[ItcmIdx] ? IMEM_AXI_BRESP :
                         select_b[DtcmIdx] ? DMEM_AXI_BRESP :
                         select_b[ApbIdx]  ? OM0_AXI_BRESP :
                         select_b[ClintIdx]? OM1_AXI_BRESP :
                         select_b[PlicIdx] ? OM2_AXI_BRESP :
                         select_b[DmIdx]   ? DM_AXI_BRESP :
                         select_b[SimIdx]  ? OM3_AXI_BRESP : '0;

    assign S_AXI_BVALID = (select_b[ItcmIdx] && IMEM_AXI_BVALID) ||
                          (select_b[DtcmIdx] && DMEM_AXI_BVALID) ||
                          (select_b[ApbIdx] && OM0_AXI_BVALID) ||
                          (select_b[ClintIdx] && OM1_AXI_BVALID) ||
                          (select_b[PlicIdx] && OM2_AXI_BVALID) ||
                          (select_b[DmIdx] && DM_AXI_BVALID) ||
                          (select_b[SimIdx] && OM3_AXI_BVALID);

endmodule
