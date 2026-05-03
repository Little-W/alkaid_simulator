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

// AXI Master多合一复用器（AXI-Lite）
module axi_master_mux #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32
) (
    input wire clk,
    input wire rst_n,

    // Master 0: read-only
    input  wire [C_AXI_ID_WIDTH-1:0]   M0_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M0_AXI_ARADDR,
    input  wire [2:0]                  M0_AXI_ARPROT,
    input  wire                        M0_AXI_ARVALID,
    output wire                        M0_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] M0_AXI_RDATA,
    output wire [C_AXI_ID_WIDTH-1:0]   M0_AXI_RID,
    output wire [1:0]                  M0_AXI_RRESP,
    output wire                        M0_AXI_RVALID,
    input  wire                        M0_AXI_RREADY,

    // Master 1: read/write
    input  wire [C_AXI_ID_WIDTH-1:0]   M1_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M1_AXI_AWADDR,
    input  wire [2:0]                  M1_AXI_AWPROT,
    input  wire                        M1_AXI_AWVALID,
    output wire                        M1_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] M1_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB,
    input  wire                        M1_AXI_WVALID,
    output wire                        M1_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0]   M1_AXI_BID,
    output wire [1:0]                  M1_AXI_BRESP,
    output wire                        M1_AXI_BVALID,
    input  wire                        M1_AXI_BREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]   M1_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M1_AXI_ARADDR,
    input  wire [2:0]                  M1_AXI_ARPROT,
    input  wire                        M1_AXI_ARVALID,
    output wire                        M1_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] M1_AXI_RDATA,
    output wire [C_AXI_ID_WIDTH-1:0]   M1_AXI_RID,
    output wire [1:0]                  M1_AXI_RRESP,
    output wire                        M1_AXI_RVALID,
    input  wire                        M1_AXI_RREADY,

    // Mux output: AXI-Lite
    output wire [C_AXI_ID_WIDTH-1:0]   S_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    output wire [2:0]                  S_AXI_AWPROT,
    output wire                        S_AXI_AWVALID,
    input  wire                        S_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    output wire                        S_AXI_WVALID,
    input  wire                        S_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]   S_AXI_BID,
    input  wire [1:0]                  S_AXI_BRESP,
    input  wire                        S_AXI_BVALID,
    output wire                        S_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]   S_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    output wire [2:0]                  S_AXI_ARPROT,
    output wire                        S_AXI_ARVALID,
    input  wire                        S_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]   S_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    input  wire [1:0]                  S_AXI_RRESP,
    input  wire                        S_AXI_RVALID,
    output wire                        S_AXI_RREADY
);

    wire [3:0] m0_r_outstanding_cnt;
    wire [3:0] m1_r_outstanding_cnt;
    wire [3:0] m1_w_outstanding_cnt;
    wire [3:0] m1_b_outstanding_cnt;

    wire m0_has_active_r;
    wire m1_has_active_r;
    wire m1_has_active_w;
    wire m1_has_active_b;

    wire m0_ar_grant;
    wire m1_ar_grant;
    wire m1_aw_grant;

    wire m0_select_r;
    wire m1_select_r;
    wire m1_select_w;
    wire m1_select_b;

    wire m0_ar_trans = M0_AXI_ARVALID && M0_AXI_ARREADY;
    wire m0_r_trans = M0_AXI_RVALID && M0_AXI_RREADY && m0_select_r;
    wire m1_ar_trans = M1_AXI_ARVALID && M1_AXI_ARREADY;
    wire m1_r_trans = M1_AXI_RVALID && M1_AXI_RREADY && m1_select_r;
    wire m1_aw_trans = M1_AXI_AWVALID && M1_AXI_AWREADY;
    wire m1_w_trans = M1_AXI_WVALID && M1_AXI_WREADY && m1_select_w;
    wire m1_b_trans = M1_AXI_BVALID && M1_AXI_BREADY && m1_select_b;

    bus_trans_cnt m0_r_counter (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .transaction_start        (m0_ar_trans),
        .transaction_end          (m0_r_trans),
        .outstanding_count        (m0_r_outstanding_cnt),
        .outstanding_count_nxt    (),
        .has_active_transaction   (m0_has_active_r),
        .has_active_transaction_nxt ()
    );

    bus_trans_cnt m1_r_counter (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .transaction_start        (m1_ar_trans),
        .transaction_end          (m1_r_trans),
        .outstanding_count        (m1_r_outstanding_cnt),
        .outstanding_count_nxt    (),
        .has_active_transaction   (m1_has_active_r),
        .has_active_transaction_nxt ()
    );

    bus_trans_cnt m1_w_counter (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .transaction_start        (m1_aw_trans),
        .transaction_end          (m1_w_trans),
        .outstanding_count        (m1_w_outstanding_cnt),
        .outstanding_count_nxt    (),
        .has_active_transaction   (m1_has_active_w),
        .has_active_transaction_nxt ()
    );

    bus_trans_cnt m1_b_counter (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .transaction_start        (m1_aw_trans),
        .transaction_end          (m1_b_trans),
        .outstanding_count        (m1_b_outstanding_cnt),
        .outstanding_count_nxt    (),
        .has_active_transaction   (m1_has_active_b),
        .has_active_transaction_nxt ()
    );

    wire m0_has_ar_req = M0_AXI_ARVALID;
    wire m1_has_ar_req = M1_AXI_ARVALID;
    wire m1_has_aw_req = M1_AXI_AWVALID;

    assign m0_ar_grant = m0_has_ar_req && !m1_has_ar_req;
    assign m1_ar_grant = m1_has_ar_req;
    assign m1_aw_grant = m1_has_aw_req;

    assign m0_select_r = !S_AXI_RID[C_AXI_ID_WIDTH-1];
    assign m1_select_r =  S_AXI_RID[C_AXI_ID_WIDTH-1];
    assign m1_select_w = 1'b1;
    assign m1_select_b = 1'b1;

    assign S_AXI_ARID    = m1_ar_grant ? M1_AXI_ARID    : (m0_ar_grant ? M0_AXI_ARID    : '0);
    assign S_AXI_ARADDR  = m1_ar_grant ? M1_AXI_ARADDR  : (m0_ar_grant ? M0_AXI_ARADDR  : '0);
    assign S_AXI_ARPROT  = m1_ar_grant ? M1_AXI_ARPROT  : (m0_ar_grant ? M0_AXI_ARPROT  : '0);
    assign S_AXI_ARVALID = m1_ar_grant ? M1_AXI_ARVALID : (m0_ar_grant ? M0_AXI_ARVALID : 1'b0);

    assign S_AXI_AWID    = M1_AXI_AWID;
    assign S_AXI_AWADDR  = M1_AXI_AWADDR;
    assign S_AXI_AWPROT  = M1_AXI_AWPROT;
    assign S_AXI_AWVALID = m1_aw_grant ? M1_AXI_AWVALID : 1'b0;

    assign S_AXI_WDATA  = M1_AXI_WDATA;
    assign S_AXI_WSTRB  = M1_AXI_WSTRB;
    assign S_AXI_WVALID = m1_select_w ? M1_AXI_WVALID : 1'b0;

    assign S_AXI_RREADY = (m0_select_r && M0_AXI_RREADY) || (m1_select_r && M1_AXI_RREADY);
    assign S_AXI_BREADY = m1_select_b ? M1_AXI_BREADY : 1'b0;

    assign M0_AXI_RID    = m0_select_r ? S_AXI_RID    : '0;
    assign M0_AXI_RDATA  = m0_select_r ? S_AXI_RDATA  : '0;
    assign M0_AXI_RRESP  = m0_select_r ? S_AXI_RRESP  : '0;
    assign M0_AXI_RVALID = m0_select_r ? S_AXI_RVALID : 1'b0;

    assign M1_AXI_RID    = m1_select_r ? S_AXI_RID    : '0;
    assign M1_AXI_RDATA  = m1_select_r ? S_AXI_RDATA  : '0;
    assign M1_AXI_RRESP  = m1_select_r ? S_AXI_RRESP  : '0;
    assign M1_AXI_RVALID = m1_select_r ? S_AXI_RVALID : 1'b0;

    assign M1_AXI_BID    = m1_select_b ? S_AXI_BID    : '0;
    assign M1_AXI_BRESP  = m1_select_b ? S_AXI_BRESP  : '0;
    assign M1_AXI_BVALID = m1_select_b ? S_AXI_BVALID : 1'b0;

    assign M0_AXI_ARREADY = m0_ar_grant ? S_AXI_ARREADY : 1'b0;
    assign M1_AXI_ARREADY = m1_ar_grant ? S_AXI_ARREADY : 1'b0;
    assign M1_AXI_AWREADY = m1_aw_grant ? S_AXI_AWREADY : 1'b0;
    assign M1_AXI_WREADY  = m1_select_w ? S_AXI_WREADY  : 1'b0;

endmodule
