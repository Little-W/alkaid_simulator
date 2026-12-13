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

// ============================================================================
// 模块名称: axi_m1_dbg_mux
// 功能描述: 轻量级 2:1 AXI4-Full 仲裁多路器，将处理器核 M1（S0）与 JTAG DM
//           System Bus Access 主端（S1）合路接入 u_axi_interconnect M1。
//           常规运行期间 S1 空闲时默认零周期直通 S0，仅在 S0 无在途事务时切给 S1，
//           保证 AXI4 事务顺序安全且不影响核心访存吞吐。
// ============================================================================
module axi_m1_dbg_mux #(
    parameter int ID_WIDTH   = `BUS_ID_WIDTH,
    parameter int ADDR_WIDTH = `BUS_ADDR_WIDTH,
    parameter int DATA_WIDTH = `BUS_DATA_WIDTH
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // S0：处理器核 M1 接口（高优先级常规路径）
    input  wire [ID_WIDTH-1:0]         S0_AXI_AWID,
    input  wire [ADDR_WIDTH-1:0]       S0_AXI_AWADDR,
    input  wire [7:0]                  S0_AXI_AWLEN,
    input  wire [2:0]                  S0_AXI_AWSIZE,
    input  wire [1:0]                  S0_AXI_AWBURST,
    input  wire                        S0_AXI_AWLOCK,
    input  wire [3:0]                  S0_AXI_AWCACHE,
    input  wire [2:0]                  S0_AXI_AWPROT,
    input  wire [3:0]                  S0_AXI_AWQOS,
    input  wire                        S0_AXI_AWVALID,
    output wire                        S0_AXI_AWREADY,
    input  wire [DATA_WIDTH-1:0]       S0_AXI_WDATA,
    input  wire [(DATA_WIDTH/8)-1:0]   S0_AXI_WSTRB,
    input  wire                        S0_AXI_WLAST,
    input  wire                        S0_AXI_WVALID,
    output wire                        S0_AXI_WREADY,
    output wire [ID_WIDTH-1:0]         S0_AXI_BID,
    output wire [1:0]                  S0_AXI_BRESP,
    output wire                        S0_AXI_BVALID,
    input  wire                        S0_AXI_BREADY,
    input  wire [ID_WIDTH-1:0]         S0_AXI_ARID,
    input  wire [ADDR_WIDTH-1:0]       S0_AXI_ARADDR,
    input  wire [7:0]                  S0_AXI_ARLEN,
    input  wire [2:0]                  S0_AXI_ARSIZE,
    input  wire [1:0]                  S0_AXI_ARBURST,
    input  wire                        S0_AXI_ARLOCK,
    input  wire [3:0]                  S0_AXI_ARCACHE,
    input  wire [2:0]                  S0_AXI_ARPROT,
    input  wire [3:0]                  S0_AXI_ARQOS,
    input  wire                        S0_AXI_ARVALID,
    output wire                        S0_AXI_ARREADY,
    output wire [ID_WIDTH-1:0]         S0_AXI_RID,
    output wire [DATA_WIDTH-1:0]       S0_AXI_RDATA,
    output wire [1:0]                  S0_AXI_RRESP,
    output wire                        S0_AXI_RLAST,
    output wire                        S0_AXI_RVALID,
    input  wire                        S0_AXI_RREADY,

    // S1：JTAG DM System Bus Access (SBA) 主端接口（单笔事务）
    input  wire [ID_WIDTH-1:0]         S1_AXI_AWID,
    input  wire [ADDR_WIDTH-1:0]       S1_AXI_AWADDR,
    input  wire [7:0]                  S1_AXI_AWLEN,
    input  wire [2:0]                  S1_AXI_AWSIZE,
    input  wire [1:0]                  S1_AXI_AWBURST,
    input  wire                        S1_AXI_AWLOCK,
    input  wire [3:0]                  S1_AXI_AWCACHE,
    input  wire [2:0]                  S1_AXI_AWPROT,
    input  wire [3:0]                  S1_AXI_AWQOS,
    input  wire                        S1_AXI_AWVALID,
    output wire                        S1_AXI_AWREADY,
    input  wire [DATA_WIDTH-1:0]       S1_AXI_WDATA,
    input  wire [(DATA_WIDTH/8)-1:0]   S1_AXI_WSTRB,
    input  wire                        S1_AXI_WLAST,
    input  wire                        S1_AXI_WVALID,
    output wire                        S1_AXI_WREADY,
    output wire [ID_WIDTH-1:0]         S1_AXI_BID,
    output wire [1:0]                  S1_AXI_BRESP,
    output wire                        S1_AXI_BVALID,
    input  wire                        S1_AXI_BREADY,
    input  wire [ID_WIDTH-1:0]         S1_AXI_ARID,
    input  wire [ADDR_WIDTH-1:0]       S1_AXI_ARADDR,
    input  wire [7:0]                  S1_AXI_ARLEN,
    input  wire [2:0]                  S1_AXI_ARSIZE,
    input  wire [1:0]                  S1_AXI_ARBURST,
    input  wire                        S1_AXI_ARLOCK,
    input  wire [3:0]                  S1_AXI_ARCACHE,
    input  wire [2:0]                  S1_AXI_ARPROT,
    input  wire [3:0]                  S1_AXI_ARQOS,
    input  wire                        S1_AXI_ARVALID,
    output wire                        S1_AXI_ARREADY,
    output wire [ID_WIDTH-1:0]         S1_AXI_RID,
    output wire [DATA_WIDTH-1:0]       S1_AXI_RDATA,
    output wire [1:0]                  S1_AXI_RRESP,
    output wire                        S1_AXI_RLAST,
    output wire                        S1_AXI_RVALID,
    input  wire                        S1_AXI_RREADY,

    // M：合路输出至 u_axi_interconnect M1
    output wire [ID_WIDTH-1:0]         M_AXI_AWID,
    output wire [ADDR_WIDTH-1:0]       M_AXI_AWADDR,
    output wire [7:0]                  M_AXI_AWLEN,
    output wire [2:0]                  M_AXI_AWSIZE,
    output wire [1:0]                  M_AXI_AWBURST,
    output wire                        M_AXI_AWLOCK,
    output wire [3:0]                  M_AXI_AWCACHE,
    output wire [2:0]                  M_AXI_AWPROT,
    output wire [3:0]                  M_AXI_AWQOS,
    output wire                        M_AXI_AWVALID,
    input  wire                        M_AXI_AWREADY,
    output wire [DATA_WIDTH-1:0]       M_AXI_WDATA,
    output wire [(DATA_WIDTH/8)-1:0]   M_AXI_WSTRB,
    output wire                        M_AXI_WLAST,
    output wire                        M_AXI_WVALID,
    input  wire                        M_AXI_WREADY,
    input  wire [ID_WIDTH-1:0]         M_AXI_BID,
    input  wire [1:0]                  M_AXI_BRESP,
    input  wire                        M_AXI_BVALID,
    output wire                        M_AXI_BREADY,
    output wire [ID_WIDTH-1:0]         M_AXI_ARID,
    output wire [ADDR_WIDTH-1:0]       M_AXI_ARADDR,
    output wire [7:0]                  M_AXI_ARLEN,
    output wire [2:0]                  M_AXI_ARSIZE,
    output wire [1:0]                  M_AXI_ARBURST,
    output wire                        M_AXI_ARLOCK,
    output wire [3:0]                  M_AXI_ARCACHE,
    output wire [2:0]                  M_AXI_ARPROT,
    output wire [3:0]                  M_AXI_ARQOS,
    output wire                        M_AXI_ARVALID,
    input  wire                        M_AXI_ARREADY,
    input  wire [ID_WIDTH-1:0]         M_AXI_RID,
    input  wire [DATA_WIDTH-1:0]       M_AXI_RDATA,
    input  wire [1:0]                  M_AXI_RRESP,
    input  wire                        M_AXI_RLAST,
    input  wire                        M_AXI_RVALID,
    output wire                        M_AXI_RREADY
);

    // 仲裁状态：
    //   ARB_S0      : 默认直通核 M1；若 S1 请求且 S0 无在途事务则切至 S1
    //   ARB_DRAIN_S0: 屏蔽 S0 新请求，等待 S0 在途读写完成再切给 S1
    //   ARB_S1_WR   : S1 单笔写事务独占，直至 B 通道握手完成
    //   ARB_S1_RD   : S1 单笔读事务独占，直至 RLAST 握手完成
    typedef enum logic [1:0] {
        ARB_S0       = 2'd0,
        ARB_DRAIN_S0 = 2'd1,
        ARB_S1_WR    = 2'd2,
        ARB_S1_RD    = 2'd3
    } arb_state_e;

    arb_state_e arb_state_q;
    logic [3:0] s0_wr_cnt_q;
    logic [3:0] s0_rd_cnt_q;

    logic s1_req_wr;
    logic s1_req_rd;
    logic s1_req_any;
    logic s0_idle;
    logic grant_s1;
    logic block_s0_new;

    assign s1_req_wr    = S1_AXI_AWVALID || S1_AXI_WVALID;
    assign s1_req_rd    = S1_AXI_ARVALID;
    assign s1_req_any   = s1_req_wr || s1_req_rd;
    assign s0_idle      = (s0_wr_cnt_q == 4'd0) && (s0_rd_cnt_q == 4'd0);
    assign grant_s1     = (arb_state_q == ARB_S1_WR) || (arb_state_q == ARB_S1_RD);
    assign block_s0_new = (arb_state_q == ARB_DRAIN_S0);

    // 统计 S0 在途读写事务计数
    wire s0_aw_fire = !grant_s1 && !block_s0_new && S0_AXI_AWVALID && M_AXI_AWREADY;
    wire s0_b_fire  = !grant_s1 && M_AXI_BVALID && S0_AXI_BREADY;
    wire s0_ar_fire = !grant_s1 && !block_s0_new && S0_AXI_ARVALID && M_AXI_ARREADY;
    wire s0_r_fire  = !grant_s1 && M_AXI_RVALID && S0_AXI_RREADY && M_AXI_RLAST;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            arb_state_q <= ARB_S0;
            s0_wr_cnt_q <= 4'd0;
            s0_rd_cnt_q <= 4'd0;
        end else begin
            // 更新 S0 在途计数
            case ({s0_aw_fire, s0_b_fire})
                2'b10:   s0_wr_cnt_q <= s0_wr_cnt_q + 4'd1;
                2'b01:   s0_wr_cnt_q <= (s0_wr_cnt_q != 4'd0) ? (s0_wr_cnt_q - 4'd1) : 4'd0;
                default: s0_wr_cnt_q <= s0_wr_cnt_q;
            endcase

            case ({s0_ar_fire, s0_r_fire})
                2'b10:   s0_rd_cnt_q <= s0_rd_cnt_q + 4'd1;
                2'b01:   s0_rd_cnt_q <= (s0_rd_cnt_q != 4'd0) ? (s0_rd_cnt_q - 4'd1) : 4'd0;
                default: s0_rd_cnt_q <= s0_rd_cnt_q;
            endcase

            // 仲裁状态转移
            case (arb_state_q)
                ARB_S0: begin
                    if (s1_req_any) begin
                        if (s0_idle && !s0_aw_fire && !s0_ar_fire) begin
                            arb_state_q <= s1_req_wr ? ARB_S1_WR : ARB_S1_RD;
                        end else begin
                            arb_state_q <= ARB_DRAIN_S0;
                        end
                    end
                end

                ARB_DRAIN_S0: begin
                    if (s0_idle) begin
                        if (s1_req_wr) begin
                            arb_state_q <= ARB_S1_WR;
                        end else if (s1_req_rd) begin
                            arb_state_q <= ARB_S1_RD;
                        end else begin
                            arb_state_q <= ARB_S0;
                        end
                    end
                end

                ARB_S1_WR: begin
                    if (M_AXI_BVALID && S1_AXI_BREADY) begin
                        arb_state_q <= ARB_S0;
                    end
                end

                ARB_S1_RD: begin
                    if (M_AXI_RVALID && S1_AXI_RREADY && M_AXI_RLAST) begin
                        arb_state_q <= ARB_S0;
                    end
                end

                default: arb_state_q <= ARB_S0;
            endcase
        end
    end

    // AW 通道合路
    assign M_AXI_AWID    = grant_s1 ? S1_AXI_AWID    : S0_AXI_AWID;
    assign M_AXI_AWADDR  = grant_s1 ? S1_AXI_AWADDR  : S0_AXI_AWADDR;
    assign M_AXI_AWLEN   = grant_s1 ? S1_AXI_AWLEN   : S0_AXI_AWLEN;
    assign M_AXI_AWSIZE  = grant_s1 ? S1_AXI_AWSIZE  : S0_AXI_AWSIZE;
    assign M_AXI_AWBURST = grant_s1 ? S1_AXI_AWBURST : S0_AXI_AWBURST;
    assign M_AXI_AWLOCK  = grant_s1 ? S1_AXI_AWLOCK  : S0_AXI_AWLOCK;
    assign M_AXI_AWCACHE = grant_s1 ? S1_AXI_AWCACHE : S0_AXI_AWCACHE;
    assign M_AXI_AWPROT  = grant_s1 ? S1_AXI_AWPROT  : S0_AXI_AWPROT;
    assign M_AXI_AWQOS   = grant_s1 ? S1_AXI_AWQOS   : S0_AXI_AWQOS;
    assign M_AXI_AWVALID = grant_s1 ? S1_AXI_AWVALID : (S0_AXI_AWVALID && !block_s0_new);
    assign S0_AXI_AWREADY = (!grant_s1 && !block_s0_new) ? M_AXI_AWREADY : 1'b0;
    assign S1_AXI_AWREADY = grant_s1 ? M_AXI_AWREADY : 1'b0;

    // W 通道合路
    assign M_AXI_WDATA   = grant_s1 ? S1_AXI_WDATA  : S0_AXI_WDATA;
    assign M_AXI_WSTRB   = grant_s1 ? S1_AXI_WSTRB  : S0_AXI_WSTRB;
    assign M_AXI_WLAST   = grant_s1 ? S1_AXI_WLAST  : S0_AXI_WLAST;
    assign M_AXI_WVALID  = grant_s1 ? S1_AXI_WVALID : S0_AXI_WVALID;
    assign S0_AXI_WREADY = !grant_s1 ? M_AXI_WREADY : 1'b0;
    assign S1_AXI_WREADY =  grant_s1 ? M_AXI_WREADY : 1'b0;

    // B 通道分路
    assign S0_AXI_BID    = M_AXI_BID;
    assign S0_AXI_BRESP  = M_AXI_BRESP;
    assign S0_AXI_BVALID = !grant_s1 ? M_AXI_BVALID : 1'b0;
    assign S1_AXI_BID    = M_AXI_BID;
    assign S1_AXI_BRESP  = M_AXI_BRESP;
    assign S1_AXI_BVALID =  grant_s1 ? M_AXI_BVALID : 1'b0;
    assign M_AXI_BREADY  =  grant_s1 ? S1_AXI_BREADY : S0_AXI_BREADY;

    // AR 通道合路
    assign M_AXI_ARID    = grant_s1 ? S1_AXI_ARID    : S0_AXI_ARID;
    assign M_AXI_ARADDR  = grant_s1 ? S1_AXI_ARADDR  : S0_AXI_ARADDR;
    assign M_AXI_ARLEN   = grant_s1 ? S1_AXI_ARLEN   : S0_AXI_ARLEN;
    assign M_AXI_ARSIZE  = grant_s1 ? S1_AXI_ARSIZE  : S0_AXI_ARSIZE;
    assign M_AXI_ARBURST = grant_s1 ? S1_AXI_ARBURST : S0_AXI_ARBURST;
    assign M_AXI_ARLOCK  = grant_s1 ? S1_AXI_ARLOCK  : S0_AXI_ARLOCK;
    assign M_AXI_ARCACHE = grant_s1 ? S1_AXI_ARCACHE : S0_AXI_ARCACHE;
    assign M_AXI_ARPROT  = grant_s1 ? S1_AXI_ARPROT  : S0_AXI_ARPROT;
    assign M_AXI_ARQOS   = grant_s1 ? S1_AXI_ARQOS   : S0_AXI_ARQOS;
    assign M_AXI_ARVALID = grant_s1 ? S1_AXI_ARVALID : (S0_AXI_ARVALID && !block_s0_new);
    assign S0_AXI_ARREADY = (!grant_s1 && !block_s0_new) ? M_AXI_ARREADY : 1'b0;
    assign S1_AXI_ARREADY = grant_s1 ? M_AXI_ARREADY : 1'b0;

    // R 通道分路
    assign S0_AXI_RID    = M_AXI_RID;
    assign S0_AXI_RDATA  = M_AXI_RDATA;
    assign S0_AXI_RRESP  = M_AXI_RRESP;
    assign S0_AXI_RLAST  = M_AXI_RLAST;
    assign S0_AXI_RVALID = !grant_s1 ? M_AXI_RVALID : 1'b0;
    assign S1_AXI_RID    = M_AXI_RID;
    assign S1_AXI_RDATA  = M_AXI_RDATA;
    assign S1_AXI_RRESP  = M_AXI_RRESP;
    assign S1_AXI_RLAST  = M_AXI_RLAST;
    assign S1_AXI_RVALID =  grant_s1 ? M_AXI_RVALID : 1'b0;
    assign M_AXI_RREADY  =  grant_s1 ? S1_AXI_RREADY : S0_AXI_RREADY;

endmodule
