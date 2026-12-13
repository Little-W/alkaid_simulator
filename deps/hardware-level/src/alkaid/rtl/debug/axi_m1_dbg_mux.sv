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
//           S1 侧内置单拍请求/响应寄存切片（AW/W/AR/B/R），完全隔离 jtag_dm
//           与 M1 关键路径的组合负载，同时用单比特寄存控制（s0_en_q/grant_s1_q）
//           将 S0 侧门控开销压缩至最小。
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
    //   ARB_S1_WR   : S1 单笔写事务独占，直至 B 通道锁存至 S1 响应寄存切片
    //   ARB_S1_RD   : S1 单笔读事务独占，直至 RLAST 锁存至 S1 响应寄存切片
    typedef enum logic [1:0] {
        ARB_S0       = 2'd0,
        ARB_DRAIN_S0 = 2'd1,
        ARB_S1_WR    = 2'd2,
        ARB_S1_RD    = 2'd3
    } arb_state_e;

    arb_state_e arb_state_q;
    arb_state_e arb_state_nxt;
    logic       grant_s1_q;
    logic       s0_en_q;
    logic [3:0] s0_wr_cnt_q;
    logic [3:0] s0_rd_cnt_q;

    // S1 单项请求寄存切片（AW / W / AR）
    logic                      s1_aw_valid_q;
    logic [ID_WIDTH-1:0]       s1_awid_q;
    logic [ADDR_WIDTH-1:0]     s1_awaddr_q;
    logic [7:0]                s1_awlen_q;
    logic [2:0]                s1_awsize_q;
    logic [1:0]                s1_awburst_q;
    logic                      s1_awlock_q;
    logic [3:0]                s1_awcache_q;
    logic [2:0]                s1_awprot_q;
    logic [3:0]                s1_awqos_q;

    logic                      s1_w_valid_q;
    logic [DATA_WIDTH-1:0]     s1_wdata_q;
    logic [(DATA_WIDTH/8)-1:0] s1_wstrb_q;
    logic                      s1_wlast_q;

    logic                      s1_ar_valid_q;
    logic [ID_WIDTH-1:0]       s1_arid_q;
    logic [ADDR_WIDTH-1:0]     s1_araddr_q;
    logic [7:0]                s1_arlen_q;
    logic [2:0]                s1_arsize_q;
    logic [1:0]                s1_arburst_q;
    logic                      s1_arlock_q;
    logic [3:0]                s1_arcache_q;
    logic [2:0]                s1_arprot_q;
    logic [3:0]                s1_arqos_q;

    // S1 单项响应寄存切片（B / R）
    logic                      s1_b_valid_q;
    logic [ID_WIDTH-1:0]       s1_bid_q;
    logic [1:0]                s1_bresp_q;

    logic                      s1_r_valid_q;
    logic [ID_WIDTH-1:0]       s1_rid_q;
    logic [DATA_WIDTH-1:0]     s1_rdata_q;
    logic [1:0]                s1_rresp_q;
    logic                      s1_rlast_q;

    logic s1_req_wr;
    logic s1_req_rd;
    logic s1_req_any;
    logic s0_idle;

    logic s0_aw_fire;
    logic s0_b_fire;
    logic s0_ar_fire;
    logic s0_r_fire;

    logic s1_b_cap;
    logic s1_r_cap;

    assign s1_req_wr  = (s1_aw_valid_q || s1_w_valid_q) && !s1_b_valid_q;
    assign s1_req_rd  = s1_ar_valid_q && !s1_r_valid_q;
    assign s1_req_any = s1_req_wr || s1_req_rd;
    assign s0_idle    = (s0_wr_cnt_q == 4'd0) && (s0_rd_cnt_q == 4'd0);

    // 统计 S0 在途读写事务计数
    assign s0_aw_fire = s0_en_q && S0_AXI_AWVALID && M_AXI_AWREADY;
    assign s0_b_fire  = !grant_s1_q && M_AXI_BVALID && S0_AXI_BREADY;
    assign s0_ar_fire = s0_en_q && S0_AXI_ARVALID && M_AXI_ARREADY;
    assign s0_r_fire  = !grant_s1_q && M_AXI_RVALID && S0_AXI_RREADY && M_AXI_RLAST;

    // S1 响应捕获条件（仅在 S1 独占且响应寄存切片空闲时接收下游响应）
    assign s1_b_cap = (arb_state_q == ARB_S1_WR) && M_AXI_BVALID && !s1_b_valid_q;
    assign s1_r_cap = (arb_state_q == ARB_S1_RD) && M_AXI_RVALID && !s1_r_valid_q;

    // 仲裁次态组合逻辑（用于同步更新 arb_state_q / grant_s1_q / s0_en_q）
    always_comb begin
        arb_state_nxt = arb_state_q;
        case (arb_state_q)
            ARB_S0: begin
                if (s1_req_any) begin
                    if (s0_idle && !s0_aw_fire && !s0_ar_fire) begin
                        arb_state_nxt = s1_req_wr ? ARB_S1_WR : ARB_S1_RD;
                    end else begin
                        arb_state_nxt = ARB_DRAIN_S0;
                    end
                end
            end

            ARB_DRAIN_S0: begin
                if (s0_idle) begin
                    if (s1_req_wr) begin
                        arb_state_nxt = ARB_S1_WR;
                    end else if (s1_req_rd) begin
                        arb_state_nxt = ARB_S1_RD;
                    end else begin
                        arb_state_nxt = ARB_S0;
                    end
                end
            end

            ARB_S1_WR: begin
                if (s1_b_cap) begin
                    arb_state_nxt = ARB_S0;
                end
            end

            ARB_S1_RD: begin
                if (s1_r_cap && M_AXI_RLAST) begin
                    arb_state_nxt = ARB_S0;
                end
            end

            default: arb_state_nxt = ARB_S0;
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            arb_state_q   <= ARB_S0;
            grant_s1_q    <= 1'b0;
            s0_en_q       <= 1'b1;
            s0_wr_cnt_q   <= 4'd0;
            s0_rd_cnt_q   <= 4'd0;

            s1_aw_valid_q <= 1'b0;
            s1_awid_q     <= {ID_WIDTH{1'b0}};
            s1_awaddr_q   <= {ADDR_WIDTH{1'b0}};
            s1_awlen_q    <= 8'd0;
            s1_awsize_q   <= 3'd0;
            s1_awburst_q  <= 2'd0;
            s1_awlock_q   <= 1'b0;
            s1_awcache_q  <= 4'd0;
            s1_awprot_q   <= 3'd0;
            s1_awqos_q    <= 4'd0;

            s1_w_valid_q  <= 1'b0;
            s1_wdata_q    <= {DATA_WIDTH{1'b0}};
            s1_wstrb_q    <= {(DATA_WIDTH/8){1'b0}};
            s1_wlast_q    <= 1'b0;

            s1_ar_valid_q <= 1'b0;
            s1_arid_q     <= {ID_WIDTH{1'b0}};
            s1_araddr_q   <= {ADDR_WIDTH{1'b0}};
            s1_arlen_q    <= 8'd0;
            s1_arsize_q   <= 3'd0;
            s1_arburst_q  <= 2'd0;
            s1_arlock_q   <= 1'b0;
            s1_arcache_q  <= 4'd0;
            s1_arprot_q   <= 3'd0;
            s1_arqos_q    <= 4'd0;

            s1_b_valid_q  <= 1'b0;
            s1_bid_q      <= {ID_WIDTH{1'b0}};
            s1_bresp_q    <= 2'd0;

            s1_r_valid_q  <= 1'b0;
            s1_rid_q      <= {ID_WIDTH{1'b0}};
            s1_rdata_q    <= {DATA_WIDTH{1'b0}};
            s1_rresp_q    <= 2'd0;
            s1_rlast_q    <= 1'b0;
        end else begin
            // 同步更新仲裁状态与单比特预译码控制寄存器
            arb_state_q <= arb_state_nxt;
            grant_s1_q  <= (arb_state_nxt == ARB_S1_WR) || (arb_state_nxt == ARB_S1_RD);
            s0_en_q     <= (arb_state_nxt == ARB_S0);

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

            // S1 AW 寄存切片：空则接收 S1，满且下游握手则清零
            if (!s1_aw_valid_q) begin
                if (S1_AXI_AWVALID) begin
                    s1_aw_valid_q <= 1'b1;
                    s1_awid_q     <= S1_AXI_AWID;
                    s1_awaddr_q   <= S1_AXI_AWADDR;
                    s1_awlen_q    <= S1_AXI_AWLEN;
                    s1_awsize_q   <= S1_AXI_AWSIZE;
                    s1_awburst_q  <= S1_AXI_AWBURST;
                    s1_awlock_q   <= S1_AXI_AWLOCK;
                    s1_awcache_q  <= S1_AXI_AWCACHE;
                    s1_awprot_q   <= S1_AXI_AWPROT;
                    s1_awqos_q    <= S1_AXI_AWQOS;
                end
            end else if (grant_s1_q && M_AXI_AWREADY) begin
                s1_aw_valid_q <= 1'b0;
            end

            // S1 W 寄存切片：与 AW 独立握手，支持同拍同时接收 AW+W
            if (!s1_w_valid_q) begin
                if (S1_AXI_WVALID) begin
                    s1_w_valid_q <= 1'b1;
                    s1_wdata_q   <= S1_AXI_WDATA;
                    s1_wstrb_q   <= S1_AXI_WSTRB;
                    s1_wlast_q   <= S1_AXI_WLAST;
                end
            end else if (grant_s1_q && M_AXI_WREADY) begin
                s1_w_valid_q <= 1'b0;
            end

            // S1 AR 寄存切片
            if (!s1_ar_valid_q) begin
                if (S1_AXI_ARVALID) begin
                    s1_ar_valid_q <= 1'b1;
                    s1_arid_q     <= S1_AXI_ARID;
                    s1_araddr_q   <= S1_AXI_ARADDR;
                    s1_arlen_q    <= S1_AXI_ARLEN;
                    s1_arsize_q   <= S1_AXI_ARSIZE;
                    s1_arburst_q  <= S1_AXI_ARBURST;
                    s1_arlock_q   <= S1_AXI_ARLOCK;
                    s1_arcache_q  <= S1_AXI_ARCACHE;
                    s1_arprot_q   <= S1_AXI_ARPROT;
                    s1_arqos_q    <= S1_AXI_ARQOS;
                end
            end else if (grant_s1_q && M_AXI_ARREADY) begin
                s1_ar_valid_q <= 1'b0;
            end

            // S1 B 响应寄存切片：空则捕获下游 B，满且 S1 接收则清零
            if (!s1_b_valid_q) begin
                if (s1_b_cap) begin
                    s1_b_valid_q <= 1'b1;
                    s1_bid_q     <= M_AXI_BID;
                    s1_bresp_q   <= M_AXI_BRESP;
                end
            end else if (S1_AXI_BREADY) begin
                s1_b_valid_q <= 1'b0;
            end

            // S1 R 响应寄存切片：空则捕获下游 R，满且 S1 接收则清零
            if (!s1_r_valid_q) begin
                if (s1_r_cap) begin
                    s1_r_valid_q <= 1'b1;
                    s1_rid_q     <= M_AXI_RID;
                    s1_rdata_q   <= M_AXI_RDATA;
                    s1_rresp_q   <= M_AXI_RRESP;
                    s1_rlast_q   <= M_AXI_RLAST;
                end
            end else if (S1_AXI_RREADY) begin
                s1_r_valid_q <= 1'b0;
            end
        end
    end

    // AW 通道合路（S1 来自寄存切片，S0 仅经单比特 s0_en_q 门控）
    assign M_AXI_AWID     = grant_s1_q ? s1_awid_q     : S0_AXI_AWID;
    assign M_AXI_AWADDR   = grant_s1_q ? s1_awaddr_q   : S0_AXI_AWADDR;
    assign M_AXI_AWLEN    = grant_s1_q ? s1_awlen_q    : S0_AXI_AWLEN;
    assign M_AXI_AWSIZE   = grant_s1_q ? s1_awsize_q   : S0_AXI_AWSIZE;
    assign M_AXI_AWBURST  = grant_s1_q ? s1_awburst_q  : S0_AXI_AWBURST;
    assign M_AXI_AWLOCK   = grant_s1_q ? s1_awlock_q   : S0_AXI_AWLOCK;
    assign M_AXI_AWCACHE  = grant_s1_q ? s1_awcache_q  : S0_AXI_AWCACHE;
    assign M_AXI_AWPROT   = grant_s1_q ? s1_awprot_q   : S0_AXI_AWPROT;
    assign M_AXI_AWQOS    = grant_s1_q ? s1_awqos_q    : S0_AXI_AWQOS;
    assign M_AXI_AWVALID  = grant_s1_q ? s1_aw_valid_q : (S0_AXI_AWVALID && s0_en_q);
    assign S0_AXI_AWREADY = s0_en_q    ? M_AXI_AWREADY : 1'b0;
    assign S1_AXI_AWREADY = !s1_aw_valid_q;

    // W 通道合路
    assign M_AXI_WDATA    = grant_s1_q  ? s1_wdata_q   : S0_AXI_WDATA;
    assign M_AXI_WSTRB    = grant_s1_q  ? s1_wstrb_q   : S0_AXI_WSTRB;
    assign M_AXI_WLAST    = grant_s1_q  ? s1_wlast_q   : S0_AXI_WLAST;
    assign M_AXI_WVALID   = grant_s1_q  ? s1_w_valid_q : S0_AXI_WVALID;
    assign S0_AXI_WREADY  = !grant_s1_q ? M_AXI_WREADY : 1'b0;
    assign S1_AXI_WREADY  = !s1_w_valid_q;

    // B 通道分路（S1 响应完全由寄存切片输出）
    assign S0_AXI_BID     = M_AXI_BID;
    assign S0_AXI_BRESP   = M_AXI_BRESP;
    assign S0_AXI_BVALID  = !grant_s1_q ? M_AXI_BVALID : 1'b0;
    assign S1_AXI_BID     = s1_bid_q;
    assign S1_AXI_BRESP   = s1_bresp_q;
    assign S1_AXI_BVALID  = s1_b_valid_q;
    assign M_AXI_BREADY   = grant_s1_q  ? ((arb_state_q == ARB_S1_WR) && !s1_b_valid_q) : S0_AXI_BREADY;

    // AR 通道合路
    assign M_AXI_ARID     = grant_s1_q ? s1_arid_q     : S0_AXI_ARID;
    assign M_AXI_ARADDR   = grant_s1_q ? s1_araddr_q   : S0_AXI_ARADDR;
    assign M_AXI_ARLEN    = grant_s1_q ? s1_arlen_q    : S0_AXI_ARLEN;
    assign M_AXI_ARSIZE   = grant_s1_q ? s1_arsize_q   : S0_AXI_ARSIZE;
    assign M_AXI_ARBURST  = grant_s1_q ? s1_arburst_q  : S0_AXI_ARBURST;
    assign M_AXI_ARLOCK   = grant_s1_q ? s1_arlock_q   : S0_AXI_ARLOCK;
    assign M_AXI_ARCACHE  = grant_s1_q ? s1_arcache_q  : S0_AXI_ARCACHE;
    assign M_AXI_ARPROT   = grant_s1_q ? s1_arprot_q   : S0_AXI_ARPROT;
    assign M_AXI_ARQOS    = grant_s1_q ? s1_arqos_q    : S0_AXI_ARQOS;
    assign M_AXI_ARVALID  = grant_s1_q ? s1_ar_valid_q : (S0_AXI_ARVALID && s0_en_q);
    assign S0_AXI_ARREADY = s0_en_q    ? M_AXI_ARREADY : 1'b0;
    assign S1_AXI_ARREADY = !s1_ar_valid_q;

    // R 通道分路（S1 响应完全由寄存切片输出）
    assign S0_AXI_RID     = M_AXI_RID;
    assign S0_AXI_RDATA   = M_AXI_RDATA;
    assign S0_AXI_RRESP   = M_AXI_RRESP;
    assign S0_AXI_RLAST   = M_AXI_RLAST;
    assign S0_AXI_RVALID  = !grant_s1_q ? M_AXI_RVALID : 1'b0;
    assign S1_AXI_RID     = s1_rid_q;
    assign S1_AXI_RDATA   = s1_rdata_q;
    assign S1_AXI_RRESP   = s1_rresp_q;
    assign S1_AXI_RLAST   = s1_rlast_q;
    assign S1_AXI_RVALID  = s1_r_valid_q;
    assign M_AXI_RREADY   = grant_s1_q  ? ((arb_state_q == ARB_S1_RD) && !s1_r_valid_q) : S0_AXI_RREADY;

endmodule
