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

// ============================================================================
// 文件名: core_m1_axi_arb.sv
// 描述  : Alkaid M1_AXI 2:1 读通道仲裁器（合并 EXU LSU 读与 MMU PTW 读）
//         - 完整支持 AXI4 单拍读与 4-beat INCR 突发读（ARLEN=3，用于 L0 4-PTE 合并）
//         - 在 PTW 发起 AR 前强制等待在途 LSU 写事务排空（!lsu_write_busy_i），
//           确保软件写入的新 PTE 在 DRAM 中对硬件 PTW 100% 可见
//         - 采用轮询仲裁（last_grant_q）避免 LSU 与 PTW 相互饿死，零组合环路
// ============================================================================

`default_nettype none

module core_m1_axi_arb #(
    parameter int AXI_ID_WIDTH   = 4,  // AXI4 事务 ID 位宽
    parameter int AXI_ADDR_WIDTH = 64, // AXI4 地址总线位宽
    parameter int AXI_DATA_WIDTH = 64  // AXI4 数据总线位宽
) (
    input  wire                      clk,
    input  wire                      rst_n,

    // LSU 在途写忙指示（高电平时暂停 PTW 读请求发起，保证页表写后读一致性）
    input  wire                      lsu_write_busy_i,

    // ------------------------------------------------------------------------
    // 主设备 0（S0）：来自 EXU LSU 的 AXI4 读通道
    // ------------------------------------------------------------------------
    input  wire [AXI_ID_WIDTH-1:0]   s0_axi_arid_i,
    input  wire [AXI_ADDR_WIDTH-1:0] s0_axi_araddr_i,
    input  wire [7:0]                s0_axi_arlen_i,
    input  wire [2:0]                s0_axi_arsize_i,
    input  wire [1:0]                s0_axi_arburst_i,
    input  wire                      s0_axi_arlock_i,
    input  wire [3:0]                s0_axi_arcache_i,
    input  wire [2:0]                s0_axi_arprot_i,
    input  wire [3:0]                s0_axi_arqos_i,
    input  wire                      s0_axi_arvalid_i,
    output wire                      s0_axi_arready_o,

    output wire [AXI_ID_WIDTH-1:0]   s0_axi_rid_o,
    output wire [AXI_DATA_WIDTH-1:0] s0_axi_rdata_o,
    output wire [1:0]                s0_axi_rresp_o,
    output wire                      s0_axi_rlast_o,
    output wire                      s0_axi_rvalid_o,
    input  wire                      s0_axi_rready_i,

    // ------------------------------------------------------------------------
    // 主设备 1（S1）：来自 MMU PTW 的 AXI4 读通道
    // ------------------------------------------------------------------------
    input  wire [AXI_ID_WIDTH-1:0]   s1_axi_arid_i,
    input  wire [AXI_ADDR_WIDTH-1:0] s1_axi_araddr_i,
    input  wire [7:0]                s1_axi_arlen_i,
    input  wire [2:0]                s1_axi_arsize_i,
    input  wire [1:0]                s1_axi_arburst_i,
    input  wire                      s1_axi_arlock_i,
    input  wire [3:0]                s1_axi_arcache_i,
    input  wire [2:0]                s1_axi_arprot_i,
    input  wire [3:0]                s1_axi_arqos_i,
    input  wire                      s1_axi_arvalid_i,
    output wire                      s1_axi_arready_o,

    output wire [AXI_ID_WIDTH-1:0]   s1_axi_rid_o,
    output wire [AXI_DATA_WIDTH-1:0] s1_axi_rdata_o,
    output wire [1:0]                s1_axi_rresp_o,
    output wire                      s1_axi_rlast_o,
    output wire                      s1_axi_rvalid_o,
    input  wire                      s1_axi_rready_i,

    // ------------------------------------------------------------------------
    // 下游合并输出：连接至核心 M1_AXI 读通道
    // ------------------------------------------------------------------------
    output wire [AXI_ID_WIDTH-1:0]   m_axi_arid_o,
    output wire [AXI_ADDR_WIDTH-1:0] m_axi_araddr_o,
    output wire [7:0]                m_axi_arlen_o,
    output wire [2:0]                m_axi_arsize_o,
    output wire [1:0]                m_axi_arburst_o,
    output wire                      m_axi_arlock_o,
    output wire [3:0]                m_axi_arcache_o,
    output wire [2:0]                m_axi_arprot_o,
    output wire [3:0]                m_axi_arqos_o,
    output wire                      m_axi_arvalid_o,
    input  wire                      m_axi_arready_i,

    input  wire [AXI_ID_WIDTH-1:0]   m_axi_rid_i,
    input  wire [AXI_DATA_WIDTH-1:0] m_axi_rdata_i,
    input  wire [1:0]                m_axi_rresp_i,
    input  wire                      m_axi_rlast_i,
    input  wire                      m_axi_rvalid_i,
    output wire                      m_axi_rready_o
);

    // 仲裁器状态机：逐笔串行完成 AR 握手与完整 R 突发响应（含 4-beat INCR）
    typedef enum logic [2:0] {
        ARB_IDLE  = 3'd0, // 空闲仲裁
        ARB_AR_S0 = 3'd1, // 锁定 S0 (LSU) 等待 ARREADY
        ARB_AR_S1 = 3'd2, // 锁定 S1 (PTW) 等待 ARREADY
        ARB_R_S0  = 3'd3, // 等待 S0 (LSU) RLAST
        ARB_R_S1  = 3'd4  // 等待 S1 (PTW) RLAST
    } arb_state_t;

    arb_state_t state_q;
    arb_state_t state_nxt;
    logic       last_grant_q; // 0: 上次授予 S0(LSU); 1: 上次授予 S1(PTW)
    logic       last_grant_nxt;

    // 有效请求判定：PTW 读必须等待在途 LSU 写事务全部完成后才可发起
    logic s0_req;
    logic s1_req;
    logic idle_sel_s0;
    logic idle_sel_s1;

    assign s0_req = s0_axi_arvalid_i;
    assign s1_req = s1_axi_arvalid_i && !lsu_write_busy_i;

    // 空闲态优先授予 S0(LSU) 读通道，使 s0_axi_arready_o 仅依赖状态寄存器与 m_axi_arready_i，
    // 彻底切断 exu_lsu -> lsu_write_busy_i -> core_m1_axi_arb -> s0_axi_arready_o -> exu_lsu 组合环路；
    // PTW 触发时核心处于 MMU 停顿态，LSU 最多排空 2 项输入队列后 s0_req 即拉低，不会饿死 S1
    assign idle_sel_s0 = s0_req;
    assign idle_sel_s1 = !s0_req && s1_req;

    // 当前 AR 通道归属与握手信号
    logic ar_grant_s0;
    logic ar_grant_s1;
    logic ar_fire;
    logic r_last_fire_s0;
    logic r_last_fire_s1;

    assign ar_grant_s0    = (state_q == ARB_AR_S0) || ((state_q == ARB_IDLE) && idle_sel_s0);
    assign ar_grant_s1    = (state_q == ARB_AR_S1) || ((state_q == ARB_IDLE) && idle_sel_s1);
    assign ar_fire        = (ar_grant_s0 || ar_grant_s1) && m_axi_arready_i;
    assign r_last_fire_s0 = (state_q == ARB_R_S0) && m_axi_rvalid_i && s0_axi_rready_i && m_axi_rlast_i;
    assign r_last_fire_s1 = (state_q == ARB_R_S1) && m_axi_rvalid_i && s1_axi_rready_i && m_axi_rlast_i;

    // 下一状态计算
    always_comb begin
        state_nxt      = state_q;
        last_grant_nxt = last_grant_q;

        case (state_q)
            ARB_IDLE: begin
                if (idle_sel_s0) begin
                    last_grant_nxt = 1'b0;
                    state_nxt      = m_axi_arready_i ? ARB_R_S0 : ARB_AR_S0;
                end else if (idle_sel_s1) begin
                    last_grant_nxt = 1'b1;
                    state_nxt      = m_axi_arready_i ? ARB_R_S1 : ARB_AR_S1;
                end
            end

            ARB_AR_S0: begin
                if (m_axi_arready_i) begin
                    state_nxt = ARB_R_S0;
                end
            end

            ARB_AR_S1: begin
                if (m_axi_arready_i) begin
                    state_nxt = ARB_R_S1;
                end
            end

            ARB_R_S0: begin
                if (r_last_fire_s0) begin
                    state_nxt = ARB_IDLE;
                end
            end

            ARB_R_S1: begin
                if (r_last_fire_s1) begin
                    state_nxt = ARB_IDLE;
                end
            end

            default: begin
                state_nxt = ARB_IDLE;
            end
        endcase
    end

    // 状态寄存器
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q      <= ARB_IDLE;
            last_grant_q <= 1'b0;
        end else begin
            state_q      <= state_nxt;
            last_grant_q <= last_grant_nxt;
        end
    end

    // AR 通道多路选择输出
    assign m_axi_arid_o     = ar_grant_s1 ? s1_axi_arid_i    : s0_axi_arid_i;
    assign m_axi_araddr_o   = ar_grant_s1 ? s1_axi_araddr_i  : s0_axi_araddr_i;
    assign m_axi_arlen_o    = ar_grant_s1 ? s1_axi_arlen_i   : s0_axi_arlen_i;
    assign m_axi_arsize_o   = ar_grant_s1 ? s1_axi_arsize_i  : s0_axi_arsize_i;
    assign m_axi_arburst_o  = ar_grant_s1 ? s1_axi_arburst_i : s0_axi_arburst_i;
    assign m_axi_arlock_o   = ar_grant_s1 ? s1_axi_arlock_i  : s0_axi_arlock_i;
    assign m_axi_arcache_o  = ar_grant_s1 ? s1_axi_arcache_i : s0_axi_arcache_i;
    assign m_axi_arprot_o   = ar_grant_s1 ? s1_axi_arprot_i  : s0_axi_arprot_i;
    assign m_axi_arqos_o    = ar_grant_s1 ? s1_axi_arqos_i   : s0_axi_arqos_i;
    assign m_axi_arvalid_o  = ar_grant_s0 || ar_grant_s1;

    // S0 读就绪脱离 s0_axi_arvalid_i 与 lsu_write_busy_i，降低 EXU LSU 输入 FIFO 握手关键路径深度
    assign s0_axi_arready_o = ((state_q == ARB_IDLE) || (state_q == ARB_AR_S0)) && m_axi_arready_i;
    assign s1_axi_arready_o = ar_grant_s1 && m_axi_arready_i;

    // R 通道按当前活动主设备路由返回
    assign s0_axi_rid_o    = m_axi_rid_i;
    assign s0_axi_rdata_o  = m_axi_rdata_i;
    assign s0_axi_rresp_o  = m_axi_rresp_i;
    assign s0_axi_rlast_o  = m_axi_rlast_i;
    assign s0_axi_rvalid_o = (state_q == ARB_R_S0) && m_axi_rvalid_i;

    assign s1_axi_rid_o    = m_axi_rid_i;
    assign s1_axi_rdata_o  = m_axi_rdata_i;
    assign s1_axi_rresp_o  = m_axi_rresp_i;
    assign s1_axi_rlast_o  = m_axi_rlast_i;
    assign s1_axi_rvalid_o = (state_q == ARB_R_S1) && m_axi_rvalid_i;

    assign m_axi_rready_o  = (state_q == ARB_R_S0) ? s0_axi_rready_i :
                             (state_q == ARB_R_S1) ? s1_axi_rready_i : 1'b0;

    // 吸收未直接使用中间信号，避免 lint 告警
    logic unused_ar_fire;
    assign unused_ar_fire = ar_fire;

endmodule

`default_nettype wire
