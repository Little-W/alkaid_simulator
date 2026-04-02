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

// AXI Master多合一复用器
// 将多个AXI Master接口复用到一个输出接口
module axi_master_mux #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32
) (
    input wire clk,
    input wire rst_n,

    input  wire [  C_AXI_ID_WIDTH-1:0] M0_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M0_AXI_ARADDR,
    input  wire [                 7:0] M0_AXI_ARLEN,
    input  wire [                 2:0] M0_AXI_ARSIZE,
    input  wire [                 1:0] M0_AXI_ARBURST,
    input  wire                        M0_AXI_ARLOCK,
    input  wire [                 3:0] M0_AXI_ARCACHE,
    input  wire [                 2:0] M0_AXI_ARPROT,
    input  wire [                 3:0] M0_AXI_ARQOS,
    input  wire [                 3:0] M0_AXI_ARUSER,
    input  wire                        M0_AXI_ARVALID,
    output wire                        M0_AXI_ARREADY,
    output wire [  C_AXI_ID_WIDTH-1:0] M0_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] M0_AXI_RDATA,
    output wire [                 1:0] M0_AXI_RRESP,
    output wire                        M0_AXI_RLAST,
    output wire [                 3:0] M0_AXI_RUSER,
    output wire                        M0_AXI_RVALID,
    input  wire                        M0_AXI_RREADY,

    input  wire [  C_AXI_ID_WIDTH-1:0] M1_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M1_AXI_AWADDR,
    input  wire [                 7:0] M1_AXI_AWLEN,
    input  wire [                 2:0] M1_AXI_AWSIZE,
    input  wire [                 1:0] M1_AXI_AWBURST,
    input  wire                        M1_AXI_AWLOCK,
    input  wire [                 3:0] M1_AXI_AWCACHE,
    input  wire [                 2:0] M1_AXI_AWPROT,
    input  wire [                 3:0] M1_AXI_AWQOS,
    input  wire [                 3:0] M1_AXI_AWUSER,
    input  wire                        M1_AXI_AWVALID,
    output wire                        M1_AXI_AWREADY,
    input  wire [    C_AXI_DATA_WIDTH-1:0] M1_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB,
    input  wire                            M1_AXI_WLAST,
    input  wire                            M1_AXI_WVALID,
    output wire                            M1_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0] M1_AXI_BID,
    output wire [               1:0] M1_AXI_BRESP,
    output wire                      M1_AXI_BVALID,
    input  wire                      M1_AXI_BREADY,
    input  wire [  C_AXI_ID_WIDTH-1:0] M1_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M1_AXI_ARADDR,
    input  wire [                 7:0] M1_AXI_ARLEN,
    input  wire [                 2:0] M1_AXI_ARSIZE,
    input  wire [                 1:0] M1_AXI_ARBURST,
    input  wire                        M1_AXI_ARLOCK,
    input  wire [                 3:0] M1_AXI_ARCACHE,
    input  wire [                 2:0] M1_AXI_ARPROT,
    input  wire [                 3:0] M1_AXI_ARQOS,
    input  wire [                 3:0] M1_AXI_ARUSER,
    input  wire                        M1_AXI_ARVALID,
    output wire                        M1_AXI_ARREADY,
    output wire [  C_AXI_ID_WIDTH-1:0] M1_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] M1_AXI_RDATA,
    output wire [                 1:0] M1_AXI_RRESP,
    output wire                        M1_AXI_RLAST,
    output wire [                 3:0] M1_AXI_RUSER,
    output wire                        M1_AXI_RVALID,
    input  wire                        M1_AXI_RREADY,

    output wire [  C_AXI_ID_WIDTH-1:0] S_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    output wire [                 7:0] S_AXI_AWLEN,
    output wire [                 2:0] S_AXI_AWSIZE,
    output wire [                 1:0] S_AXI_AWBURST,
    output wire                        S_AXI_AWLOCK,
    output wire [                 3:0] S_AXI_AWCACHE,
    output wire [                 2:0] S_AXI_AWPROT,
    output wire [                 3:0] S_AXI_AWQOS,
    output wire [                 3:0] S_AXI_AWUSER,
    output wire                        S_AXI_AWVALID,
    input  wire                        S_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    output wire                            S_AXI_WLAST,
    output wire                            S_AXI_WVALID,
    input  wire                            S_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0] S_AXI_BID,
    input  wire [               1:0] S_AXI_BRESP,
    input  wire                      S_AXI_BVALID,
    output wire                      S_AXI_BREADY,
    output wire [  C_AXI_ID_WIDTH-1:0] S_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    output wire [                 7:0] S_AXI_ARLEN,
    output wire [                 2:0] S_AXI_ARSIZE,
    output wire [                 1:0] S_AXI_ARBURST,
    output wire                        S_AXI_ARLOCK,
    output wire [                 3:0] S_AXI_ARCACHE,
    output wire [                 2:0] S_AXI_ARPROT,
    output wire [                 3:0] S_AXI_ARQOS,
    output wire [                 3:0] S_AXI_ARUSER,
    output wire                        S_AXI_ARVALID,
    input  wire                        S_AXI_ARREADY,
    input  wire [  C_AXI_ID_WIDTH-1:0] S_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    input  wire [                 1:0] S_AXI_RRESP,
    input  wire                        S_AXI_RLAST,
    input  wire [                 3:0] S_AXI_RUSER,
    input  wire                        S_AXI_RVALID,
    output wire                        S_AXI_RREADY
);

    localparam int R_ROUTE_DEPTH = 8;
    localparam int R_ROUTE_PTR_WIDTH = (R_ROUTE_DEPTH <= 1) ? 1 : $clog2(R_ROUTE_DEPTH);

    reg [0:0] r_route_fifo[0:R_ROUTE_DEPTH-1];
    reg [R_ROUTE_PTR_WIDTH-1:0] r_route_rd_ptr;
    reg [R_ROUTE_PTR_WIDTH-1:0] r_route_wr_ptr;
    reg [R_ROUTE_PTR_WIDTH:0] r_route_count;

    wire r_route_empty = (r_route_count == 0);
    wire r_route_full  = (r_route_count == R_ROUTE_DEPTH);

    wire ar_select_m1 = M1_AXI_ARVALID;
    wire ar_select_m0 = !M1_AXI_ARVALID && M0_AXI_ARVALID;
    wire ar_has_req   = ar_select_m0 || ar_select_m1;
    wire ar_push      = S_AXI_ARVALID && S_AXI_ARREADY;
    wire ar_src_m1    = ar_select_m1;

    wire r_owner_m1 = !r_route_empty && r_route_fifo[r_route_rd_ptr];
    wire r_owner_m0 = !r_route_empty && !r_route_fifo[r_route_rd_ptr];
    wire r_pop      = !r_route_empty && S_AXI_RVALID && S_AXI_RREADY && S_AXI_RLAST;

    always @(posedge clk) begin
        if (!rst_n) begin
            r_route_rd_ptr <= '0;
            r_route_wr_ptr <= '0;
            r_route_count  <= '0;
        end else begin
            case ({ar_push, r_pop})
                2'b10: begin
                    r_route_fifo[r_route_wr_ptr] <= ar_src_m1;
                    r_route_wr_ptr               <= r_route_wr_ptr + 1'b1;
                    r_route_count                <= r_route_count + 1'b1;
                end
                2'b01: begin
                    r_route_rd_ptr <= r_route_rd_ptr + 1'b1;
                    r_route_count  <= r_route_count - 1'b1;
                end
                2'b11: begin
                    r_route_fifo[r_route_wr_ptr] <= ar_src_m1;
                    r_route_wr_ptr               <= r_route_wr_ptr + 1'b1;
                    r_route_rd_ptr               <= r_route_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase
        end
    end

    assign S_AXI_ARID    = ar_select_m1 ? M1_AXI_ARID : M0_AXI_ARID;
    assign S_AXI_ARADDR  = ar_select_m1 ? M1_AXI_ARADDR : M0_AXI_ARADDR;
    assign S_AXI_ARLEN   = ar_select_m1 ? M1_AXI_ARLEN : M0_AXI_ARLEN;
    assign S_AXI_ARSIZE  = ar_select_m1 ? M1_AXI_ARSIZE : M0_AXI_ARSIZE;
    assign S_AXI_ARBURST = ar_select_m1 ? M1_AXI_ARBURST : M0_AXI_ARBURST;
    assign S_AXI_ARLOCK  = ar_select_m1 ? M1_AXI_ARLOCK : M0_AXI_ARLOCK;
    assign S_AXI_ARCACHE = ar_select_m1 ? M1_AXI_ARCACHE : M0_AXI_ARCACHE;
    assign S_AXI_ARPROT  = ar_select_m1 ? M1_AXI_ARPROT : M0_AXI_ARPROT;
    assign S_AXI_ARQOS   = ar_select_m1 ? M1_AXI_ARQOS : M0_AXI_ARQOS;
    assign S_AXI_ARUSER  = ar_select_m1 ? M1_AXI_ARUSER : M0_AXI_ARUSER;
    assign S_AXI_ARVALID = ar_has_req && !r_route_full;

    assign M0_AXI_ARREADY = ar_select_m0 && !r_route_full ? S_AXI_ARREADY : 1'b0;
    assign M1_AXI_ARREADY = ar_select_m1 && !r_route_full ? S_AXI_ARREADY : 1'b0;

    assign S_AXI_AWID    = M1_AXI_AWID;
    assign S_AXI_AWADDR  = M1_AXI_AWADDR;
    assign S_AXI_AWLEN   = M1_AXI_AWLEN;
    assign S_AXI_AWSIZE  = M1_AXI_AWSIZE;
    assign S_AXI_AWBURST = M1_AXI_AWBURST;
    assign S_AXI_AWLOCK  = M1_AXI_AWLOCK;
    assign S_AXI_AWCACHE = M1_AXI_AWCACHE;
    assign S_AXI_AWPROT  = M1_AXI_AWPROT;
    assign S_AXI_AWQOS   = M1_AXI_AWQOS;
    assign S_AXI_AWUSER  = M1_AXI_AWUSER;
    assign S_AXI_AWVALID = M1_AXI_AWVALID;
    assign M1_AXI_AWREADY = S_AXI_AWREADY;

    assign S_AXI_WDATA  = M1_AXI_WDATA;
    assign S_AXI_WSTRB  = M1_AXI_WSTRB;
    assign S_AXI_WLAST  = M1_AXI_WLAST;
    assign S_AXI_WVALID = M1_AXI_WVALID;
    assign M1_AXI_WREADY = S_AXI_WREADY;

    assign M1_AXI_BID    = S_AXI_BID;
    assign M1_AXI_BRESP  = S_AXI_BRESP;
    assign M1_AXI_BVALID = S_AXI_BVALID;
    assign S_AXI_BREADY  = M1_AXI_BREADY;

    assign S_AXI_RREADY = r_owner_m0 ? M0_AXI_RREADY :
                          r_owner_m1 ? M1_AXI_RREADY :
                          1'b0;

    assign M0_AXI_RID    = r_owner_m0 ? S_AXI_RID : '0;
    assign M0_AXI_RDATA  = r_owner_m0 ? S_AXI_RDATA : '0;
    assign M0_AXI_RRESP  = r_owner_m0 ? S_AXI_RRESP : '0;
    assign M0_AXI_RLAST  = r_owner_m0 ? S_AXI_RLAST : 1'b0;
    assign M0_AXI_RUSER  = r_owner_m0 ? S_AXI_RUSER : '0;
    assign M0_AXI_RVALID = r_owner_m0 ? S_AXI_RVALID : 1'b0;

    assign M1_AXI_RID    = r_owner_m1 ? S_AXI_RID : '0;
    assign M1_AXI_RDATA  = r_owner_m1 ? S_AXI_RDATA : '0;
    assign M1_AXI_RRESP  = r_owner_m1 ? S_AXI_RRESP : '0;
    assign M1_AXI_RLAST  = r_owner_m1 ? S_AXI_RLAST : 1'b0;
    assign M1_AXI_RUSER  = r_owner_m1 ? S_AXI_RUSER : '0;
    assign M1_AXI_RVALID = r_owner_m1 ? S_AXI_RVALID : 1'b0;

endmodule
