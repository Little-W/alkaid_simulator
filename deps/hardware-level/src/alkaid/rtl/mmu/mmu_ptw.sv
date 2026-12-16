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
// 文件名: mmu_ptw.sv
// 描述  : Sv39 三级 / Sv32 二级硬件页表遍历器 (Page Table Walker) + L0 4-PTE 突发并行合并填充
//         - Sv39 (SV32_MODE=0): 64-bit PTE, 3-level walk (L2->L1->L0), 4KB/2MB/1GB, 规范地址校验
//         - Sv32 (SV32_MODE=1): 32-bit PTE, 2-level walk (L1->L0), 4KB/4MB, 34-bit 物理页表地址
//         - 独立支持 AXI_DATA_WIDTH = 32 / 64 / 128 位总线（与 XLEN 解耦）
//         - 支持在途 AXI4 事务安全中止（不违背 AXI4 A3.2.1 协议）
// ============================================================================

`default_nettype none
`include "mmu_pkg.svh"

module mmu_ptw #(
    parameter int ENABLE_TLB_COALESCING = 1,                        // 1: 启用 L0 4-PTE 突发合并; 0: 标准单页遍历
    parameter int AXI_ID_WIDTH          = 4,                        // AXI4 读事务 ID 位宽
    parameter int AXI_ADDR_WIDTH        = 64,                       // AXI4 地址位宽
    parameter int AXI_DATA_WIDTH        = 64,                       // AXI4 数据位宽（独立支持 32 / 64 / 128）
    parameter bit SV32_MODE             = mmu_pkg::MMU_DEFAULT_SV32,// 0: Sv39 (默认); 1: Sv32
    parameter int VA_WIDTH              = SV32_MODE ? 32 : 64,      // 输入虚拟地址位宽
    parameter int TAG_W                 = SV32_MODE ? 18 : 25,      // 回填 L1 标签位宽
    parameter int PPN_W                 = SV32_MODE ? 22 : 44,      // 物理页号位宽
    parameter int ASID_W                = SV32_MODE ? 9  : 8        // ASID 位宽
) (
    input  wire                      clk,                   // 系统时钟
    input  wire                      rst_n,                 // 低有效异步复位

    // ------------------------------------------------------------------------
    // 遍历请求与控制端口
    // ------------------------------------------------------------------------
    input  wire                      req_valid_i,           // PTW 请求有效
    output wire                      req_ready_o,           // PTW 空闲可接收请求
    input  wire [VA_WIDTH-1:0]       req_va_i,              // 完整虚拟地址
    input  wire [1:0]                req_acc_type_i,        // 访问类型 (Fetch/Load/Store/AMO)
    input  wire [1:0]                req_priv_i,            // 有效特权级
    input  wire [PPN_W-1:0]          satp_ppn_i,            // satp.PPN 根页表物理页号
    input  wire [ASID_W-1:0]         satp_asid_i,           // satp.ASID
    input  wire                      mstatus_sum_i,         // mstatus.SUM
    input  wire                      mstatus_mxr_i,         // mstatus.MXR
    input  wire                      abort_i,               // 中止当前遍历（如 sfence.vma 到达）

    // ------------------------------------------------------------------------
    // 遍历完成响应端口（单拍脉冲）
    // ------------------------------------------------------------------------
    output wire                      resp_valid_o,          // 响应有效脉冲
    output wire                      resp_fault_o,          // 故障标志（页故障或总线访问故障）
    output wire [3:0]                resp_fault_cause_o,    // 异常原因码 (1/5/7/12/13/15)
    output wire [TAG_W-1:0]          resp_tag_o,            // 回填 L1 标签
    output wire [ASID_W-1:0]         resp_asid_o,           // 回填 ASID
    output wire                      resp_global_o,         // 回填全局标志 G
    output wire [1:0]                resp_pg_size_o,        // 回填页大小编码
    output wire                      resp_is_coalesced_o,   // 回填合并标志
    output wire [3:0]                resp_sub_valid_o,      // 回填 4 位子页有效位图
    output wire [PPN_W-1:0]          resp_ppn_o,            // 回填物理页号
    output wire [5:0]                resp_perm_o,           // 回填 6 位权限 {D, A, U, X, W, R}
    output wire                      resp_coalesced_fill_o, // 本次完成多页合并回填（>=2 页）统计脉冲

    // ------------------------------------------------------------------------
    // AXI4 Read Master 接口（独立支持 32/64/128-bit 数据位宽）
    // ------------------------------------------------------------------------
    output wire [AXI_ID_WIDTH-1:0]   m_axi_arid_o,
    output wire [AXI_ADDR_WIDTH-1:0] m_axi_araddr_o,
    output wire [7:0]                m_axi_arlen_o,
    output wire [2:0]                m_axi_arsize_o,
    output wire [1:0]                m_axi_arburst_o,
    output wire                      m_axi_arlock_o,
    output wire [3:0]                m_axi_arcache_o,
    output wire [2:0]                m_axi_arprot_o,
    output wire                      m_axi_arvalid_o,
    input  wire                      m_axi_arready_i,

    input  wire [AXI_ID_WIDTH-1:0]   m_axi_rid_i,
    input  wire [AXI_DATA_WIDTH-1:0] m_axi_rdata_i,
    input  wire [1:0]                m_axi_rresp_i,
    input  wire                      m_axi_rlast_i,
    input  wire                      m_axi_rvalid_i,
    output wire                      m_axi_rready_o
);

    localparam int PTE_W        = SV32_MODE ? 32 : 64;
    localparam int VPN_W        = SV32_MODE ? 20 : 27;
    localparam logic [1:0] INIT_LEVEL = SV32_MODE ? 2'd1 : 2'd2;

    // 独立于 XLEN 的 AXI4 突发拍数与位宽计算（支持 AXI_DATA_WIDTH = 32 / 64 / 128）
    localparam int SINGLE_BEATS = (PTE_W > AXI_DATA_WIDTH) ? (PTE_W / AXI_DATA_WIDTH) : 1;
    localparam int BURST_BEATS  = (4 * PTE_W) / AXI_DATA_WIDTH;
    localparam logic [2:0] SINGLE_ARSIZE =
        (PTE_W == 32)          ? 3'b010 :
        (AXI_DATA_WIDTH == 32) ? 3'b010 :
                                 3'b011;
    localparam logic [2:0] BURST_ARSIZE =
        (AXI_DATA_WIDTH == 32)  ? 3'b010 :
        (AXI_DATA_WIDTH == 64)  ? 3'b011 :
                                  3'b100;

    // ------------------------------------------------------------------------
    // PTW 状态机定义
    // ------------------------------------------------------------------------
    typedef enum logic [2:0] {
        PTW_IDLE  = 3'd0, // 空闲态，等待遍历请求
        PTW_AR    = 3'd1, // 发起 AXI4 AR 读地址通道握手
        PTW_R     = 3'd2, // 接收 AXI4 R 通道返回的 PTE 数据拍
        PTW_CHECK = 3'd3, // 校验 PTE 合法性、权限及 L0 并行合并判定
        PTW_RESP  = 3'd4  // 输出单拍遍历完成响应
    } ptw_state_t;

    ptw_state_t        state_q;
    logic [VPN_W-1:0]  vpn_q;          // 锁存的虚拟页号 (Sv39: 27b VA[38:12]; Sv32: 20b VA[31:12])
    logic [1:0]        acc_type_q;
    logic [1:0]        priv_q;
    logic [ASID_W-1:0] asid_q;
    logic              sum_q;
    logic              mxr_q;
    logic [1:0]        level_q;        // Sv39: 2->1->0; Sv32: 1->0
    logic [PPN_W-1:0]  pt_base_ppn_q;  // 当前级页表基址 PPN
    logic              aborted_q;      // 在途 AXI 事务被中止标志

    // 突发接收缓冲（最多 4 个 PTE，最大 8 拍用于 Sv39 + 32-bit AXI 突发）
    logic [2:0]        beat_cnt_q;
    logic [PTE_W-1:0]  pte_buf_q   [4];
    logic [1:0]        rresp_buf_q [4];

    // 响应输出寄存器
    logic              resp_fault_q;
    logic [3:0]        resp_fault_cause_q;
    logic              resp_global_q;
    logic [1:0]        resp_pg_size_q;
    logic              resp_is_coalesced_q;
    logic [3:0]        resp_sub_valid_q;
    logic [PPN_W-1:0]  resp_ppn_q;
    logic [5:0]        resp_perm_q;
    logic              resp_coalesced_fill_q;

    // 显式吸收未使用的 AXI RID 与页内偏移低 12 位
    logic [AXI_ID_WIDTH-1:0] unused_rid;
    logic [11:0]             unused_req_va_lo;
    assign unused_rid       = m_axi_rid_i;
    assign unused_req_va_lo = req_va_i[11:0];

    // 规范虚拟地址检查（Sv32 全 32 位均为规范地址；Sv39 检查 VA[63:38]）
    logic req_va_canon;
    generate
        if (SV32_MODE) begin : g_canon_sv32
            assign req_va_canon = 1'b1;
            if (VA_WIDTH > 32) begin : g_unused_va_hi
                logic [VA_WIDTH-33:0] unused_req_va_hi;
                assign unused_req_va_hi = req_va_i[VA_WIDTH-1:32];
            end
        end else begin : g_canon_sv39
            assign req_va_canon = mmu_pkg::is_canonical_va(req_va_i[63:38]);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // AXI4 AR 通道地址、突发长度与单拍位宽生成（组合逻辑）
    // ------------------------------------------------------------------------
    logic [63:0] araddr_comb;
    logic [7:0]  arlen_comb;
    logic [2:0]  arsize_comb;
    logic [2:0]  last_beat_idx;
    logic        l0_burst_en;

    assign l0_burst_en   = (ENABLE_TLB_COALESCING != 0) && (level_q == 2'd0);
    assign arlen_comb    = l0_burst_en ? 8'(BURST_BEATS - 1)  : 8'(SINGLE_BEATS - 1);
    assign arsize_comb   = l0_burst_en ? BURST_ARSIZE         : SINGLE_ARSIZE;
    assign last_beat_idx = l0_burst_en ? 3'(BURST_BEATS - 1)  : 3'(SINGLE_BEATS - 1);

    generate
        if (SV32_MODE) begin : g_araddr_sv32
            always_comb begin
                araddr_comb = 64'd0;
                case (level_q)
                    2'd1: begin
                        // Sv32 L1 根页表项地址 (34-bit PA 零扩展到 64-bit): {PPN[21:0], VPN[1], 2'b00}
                        araddr_comb = {30'd0, pt_base_ppn_q, vpn_q[19:10], 2'b00};
                    end
                    2'd0: begin
                        if (ENABLE_TLB_COALESCING != 0) begin
                            // L0 4-PTE 突发合并: 16 字节对齐（VPN[0][1:0] = 2'b00）
                            araddr_comb = {30'd0, pt_base_ppn_q, vpn_q[9:2], 2'b00, 2'b00};
                        end else begin
                            // 标准单页模式: 读请求页对应的 1 个 32-bit PTE
                            araddr_comb = {30'd0, pt_base_ppn_q, vpn_q[9:0], 2'b00};
                        end
                    end
                    default: begin
                        araddr_comb = 64'd0;
                    end
                endcase
            end
        end else begin : g_araddr_sv39
            always_comb begin
                araddr_comb = 64'd0;
                case (level_q)
                    2'd2: begin
                        // Sv39 L2 页表项地址: {PPN[43:0], VPN[2], 3'b000}
                        araddr_comb = {8'd0, pt_base_ppn_q, vpn_q[26:18], 3'b000};
                    end
                    2'd1: begin
                        // Sv39 L1 页表项地址: {PPN[43:0], VPN[1], 3'b000}
                        araddr_comb = {8'd0, pt_base_ppn_q, vpn_q[17:9], 3'b000};
                    end
                    2'd0: begin
                        if (ENABLE_TLB_COALESCING != 0) begin
                            // L0 4-PTE 突发合并: 32 字节对齐（VPN[0][1:0] = 2'b00）
                            araddr_comb = {8'd0, pt_base_ppn_q, vpn_q[8:2], 2'b00, 3'b000};
                        end else begin
                            // 标准单页模式: 仅读请求页对应的 1 个 64-bit PTE
                            araddr_comb = {8'd0, pt_base_ppn_q, vpn_q[8:0], 3'b000};
                        end
                    end
                    default: begin
                        araddr_comb = 64'd0;
                    end
                endcase
            end
        end
    endgenerate

    // 显式吸收 AXI_ADDR_WIDTH < 64 时的高位地址
    generate
        if (AXI_ADDR_WIDTH < 64) begin : g_unused_araddr_hi
            logic [63-AXI_ADDR_WIDTH:0] unused_araddr_hi;
            assign unused_araddr_hi = araddr_comb[63:AXI_ADDR_WIDTH];
        end
    endgenerate

    // ------------------------------------------------------------------------
    // AXI4 R 通道数据抽取与 PTE 拼装（支持 32/64/128-bit 总线，独立于 XLEN）
    // ------------------------------------------------------------------------
    logic [PTE_W-1:0] pte_buf_next   [4];
    logic [1:0]       rresp_buf_next [4];

    generate
        if (SV32_MODE) begin : g_rcap_sv32
            if (AXI_DATA_WIDTH == 32) begin : g_bus32
                always_comb begin
                    for (int k = 0; k < 4; k++) begin
                        pte_buf_next[k]   = pte_buf_q[k];
                        rresp_buf_next[k] = rresp_buf_q[k];
                    end
                    pte_buf_next[beat_cnt_q[1:0]]   = m_axi_rdata_i[31:0];
                    rresp_buf_next[beat_cnt_q[1:0]] = m_axi_rresp_i;
                end
            end else if (AXI_DATA_WIDTH == 64) begin : g_bus64
                always_comb begin
                    for (int k = 0; k < 4; k++) begin
                        pte_buf_next[k]   = pte_buf_q[k];
                        rresp_buf_next[k] = rresp_buf_q[k];
                    end
                    if (!l0_burst_en) begin
                        pte_buf_next[0]   = araddr_comb[2] ? m_axi_rdata_i[63:32] : m_axi_rdata_i[31:0];
                        rresp_buf_next[0] = m_axi_rresp_i;
                    end else if (beat_cnt_q[0] == 1'b0) begin
                        pte_buf_next[0]   = m_axi_rdata_i[31:0];
                        pte_buf_next[1]   = m_axi_rdata_i[63:32];
                        rresp_buf_next[0] = m_axi_rresp_i;
                        rresp_buf_next[1] = m_axi_rresp_i;
                    end else begin
                        pte_buf_next[2]   = m_axi_rdata_i[31:0];
                        pte_buf_next[3]   = m_axi_rdata_i[63:32];
                        rresp_buf_next[2] = m_axi_rresp_i;
                        rresp_buf_next[3] = m_axi_rresp_i;
                    end
                end
            end else begin : g_bus128
                always_comb begin
                    for (int k = 0; k < 4; k++) begin
                        pte_buf_next[k]   = pte_buf_q[k];
                        rresp_buf_next[k] = rresp_buf_q[k];
                    end
                    if (!l0_burst_en) begin
                        case (araddr_comb[3:2])
                            2'd0:    pte_buf_next[0] = m_axi_rdata_i[31:0];
                            2'd1:    pte_buf_next[0] = m_axi_rdata_i[63:32];
                            2'd2:    pte_buf_next[0] = m_axi_rdata_i[95:64];
                            default: pte_buf_next[0] = m_axi_rdata_i[127:96];
                        endcase
                        rresp_buf_next[0] = m_axi_rresp_i;
                    end else begin
                        pte_buf_next[0]   = m_axi_rdata_i[31:0];
                        pte_buf_next[1]   = m_axi_rdata_i[63:32];
                        pte_buf_next[2]   = m_axi_rdata_i[95:64];
                        pte_buf_next[3]   = m_axi_rdata_i[127:96];
                        rresp_buf_next[0] = m_axi_rresp_i;
                        rresp_buf_next[1] = m_axi_rresp_i;
                        rresp_buf_next[2] = m_axi_rresp_i;
                        rresp_buf_next[3] = m_axi_rresp_i;
                    end
                end
            end
        end else begin : g_rcap_sv39
            if (AXI_DATA_WIDTH == 32) begin : g_bus32
                always_comb begin
                    logic [1:0] pte_idx;
                    for (int k = 0; k < 4; k++) begin
                        pte_buf_next[k]   = pte_buf_q[k];
                        rresp_buf_next[k] = rresp_buf_q[k];
                    end
                    pte_idx = l0_burst_en ? beat_cnt_q[2:1] : 2'd0;
                    if (beat_cnt_q[0] == 1'b0) begin
                        pte_buf_next[pte_idx][31:0] = m_axi_rdata_i[31:0];
                        rresp_buf_next[pte_idx]     = m_axi_rresp_i;
                    end else begin
                        pte_buf_next[pte_idx][63:32] = m_axi_rdata_i[31:0];
                        rresp_buf_next[pte_idx]      = (rresp_buf_q[pte_idx] != 2'b00) ?
                                                        rresp_buf_q[pte_idx] : m_axi_rresp_i;
                    end
                end
            end else if (AXI_DATA_WIDTH == 64) begin : g_bus64
                always_comb begin
                    for (int k = 0; k < 4; k++) begin
                        pte_buf_next[k]   = pte_buf_q[k];
                        rresp_buf_next[k] = rresp_buf_q[k];
                    end
                    pte_buf_next[beat_cnt_q[1:0]]   = m_axi_rdata_i[63:0];
                    rresp_buf_next[beat_cnt_q[1:0]] = m_axi_rresp_i;
                end
            end else begin : g_bus128
                always_comb begin
                    for (int k = 0; k < 4; k++) begin
                        pte_buf_next[k]   = pte_buf_q[k];
                        rresp_buf_next[k] = rresp_buf_q[k];
                    end
                    if (!l0_burst_en) begin
                        pte_buf_next[0]   = araddr_comb[3] ? m_axi_rdata_i[127:64] : m_axi_rdata_i[63:0];
                        rresp_buf_next[0] = m_axi_rresp_i;
                    end else if (beat_cnt_q[0] == 1'b0) begin
                        pte_buf_next[0]   = m_axi_rdata_i[63:0];
                        pte_buf_next[1]   = m_axi_rdata_i[127:64];
                        rresp_buf_next[0] = m_axi_rresp_i;
                        rresp_buf_next[1] = m_axi_rresp_i;
                    end else begin
                        pte_buf_next[2]   = m_axi_rdata_i[63:0];
                        pte_buf_next[3]   = m_axi_rdata_i[127:64];
                        rresp_buf_next[2] = m_axi_rresp_i;
                        rresp_buf_next[3] = m_axi_rresp_i;
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // PTW_CHECK 级并行 PTE 校验与 L0 4-PTE 合并评估（组合逻辑）
    // ------------------------------------------------------------------------
    logic [1:0]       req_sub_idx;
    logic [1:0]       req_buf_idx;
    logic [PTE_W-1:0] cur_pte;
    logic [1:0]       cur_rresp;
    logic [5:0]       cur_perm;
    logic             cur_global;
    logic [PPN_W-1:0] cur_ppn;
    logic             cur_valid_leaf;
    logic             cur_valid_ptr;
    logic             cur_super_misaligned;
    logic             cur_perm_ok;
    logic             natural_aligned;
    logic [3:0]       coal_sub_mask;
    logic [2:0]       coal_cnt;

    assign req_sub_idx = vpn_q[1:0];
    assign req_buf_idx = l0_burst_en ? req_sub_idx : 2'd0;
    assign cur_pte     = pte_buf_q[req_buf_idx];
    assign cur_rresp   = rresp_buf_q[req_buf_idx];
    assign cur_global  = cur_pte[mmu_pkg::PTE_G];
    assign cur_perm_ok = mmu_pkg::check_perm(cur_perm, priv_q, acc_type_q, sum_q, mxr_q);

    // 非叶指针 PTE 的 D/A/U 保留位必须为 0（RISC-V 特权规范 §4.3.1 / §4.4.1）
    logic cur_ptr_rsvd_zero;
    assign cur_ptr_rsvd_zero = !cur_pte[mmu_pkg::PTE_D] && !cur_pte[mmu_pkg::PTE_A] && !cur_pte[mmu_pkg::PTE_U];

    generate
        if (SV32_MODE) begin : g_check_sv32
            logic cur_fmt_ok;
            logic [1:0] unused_rsw;
            assign unused_rsw = cur_pte[9:8];

            assign cur_perm   = mmu_pkg::pte32_to_perm(cur_pte);
            assign cur_ppn    = cur_pte[31:10];
            assign cur_fmt_ok = cur_pte[mmu_pkg::PTE_V] &&
                                !(~cur_pte[mmu_pkg::PTE_R] & cur_pte[mmu_pkg::PTE_W]);
            assign cur_valid_leaf = cur_fmt_ok && (cur_pte[mmu_pkg::PTE_R] || cur_pte[mmu_pkg::PTE_X]);
            assign cur_valid_ptr  = cur_fmt_ok && !cur_pte[mmu_pkg::PTE_R] && !cur_pte[mmu_pkg::PTE_W] &&
                                    !cur_pte[mmu_pkg::PTE_X] && cur_ptr_rsvd_zero;

            // Sv32 L1 4MB 大页对齐检查：PTE.PPN[0] = pte_buf_q[0][19:10] 必须为 0
            assign cur_super_misaligned = (level_q == 2'd1) ? (|pte_buf_q[0][19:10]) : 1'b0;

            always_comb begin
                coal_sub_mask = 4'b0000;
                for (int k = 0; k < 4; k++) begin
                    logic [31:0] k_pte;
                    logic [5:0]  k_perm;
                    logic [21:0] k_ppn;
                    logic [1:0]  k_idx;
                    k_pte  = pte_buf_q[k];
                    k_perm = mmu_pkg::pte32_to_perm(k_pte);
                    k_ppn  = k_pte[31:10];
                    k_idx  = k[1:0];

                    if ((rresp_buf_q[k] == 2'b00) &&
                        mmu_pkg::is_pte32_leaf(k_pte) &&
                        (k_pte[mmu_pkg::PTE_G] == cur_global) &&
                        (k_perm == cur_perm) &&
                        (k_ppn == {cur_ppn[21:2], k_idx})) begin
                        coal_sub_mask[k] = 1'b1;
                    end
                end

                coal_cnt = {2'b00, coal_sub_mask[0]} + {2'b00, coal_sub_mask[1]} +
                           {2'b00, coal_sub_mask[2]} + {2'b00, coal_sub_mask[3]};
            end
        end else begin : g_check_sv39
            // 5+5 分组并行归约 PTE[63:54] 保留位，避免 10-bit 比较串行链
            logic cur_rsvd_nz_lo, cur_rsvd_nz_hi, cur_fmt_ok;
            logic [1:0] unused_rsw;
            assign unused_rsw     = cur_pte[9:8];
            assign cur_perm       = mmu_pkg::pte_to_perm(cur_pte);
            assign cur_ppn        = cur_pte[53:10];
            assign cur_rsvd_nz_lo = |cur_pte[58:54];
            assign cur_rsvd_nz_hi = |cur_pte[63:59];
            assign cur_fmt_ok     = cur_pte[mmu_pkg::PTE_V] && !cur_rsvd_nz_lo && !cur_rsvd_nz_hi &&
                                    !(~cur_pte[mmu_pkg::PTE_R] & cur_pte[mmu_pkg::PTE_W]);
            assign cur_valid_leaf = cur_fmt_ok && (cur_pte[mmu_pkg::PTE_R] || cur_pte[mmu_pkg::PTE_X]);
            assign cur_valid_ptr  = cur_fmt_ok && !cur_pte[mmu_pkg::PTE_R] && !cur_pte[mmu_pkg::PTE_W] &&
                                    !cur_pte[mmu_pkg::PTE_X] && cur_ptr_rsvd_zero;

            // L2/L1 大页始终来自 pte_buf_q[0]（l0_burst_en==0），按 6-bit 分组并行归约 PPN[17:0]
            logic [17:0] super_ppn_lo;
            logic        sp_nz_g0, sp_nz_g1, sp_nz_g2;
            logic        sp_nz_9, sp_nz_18;
            assign super_ppn_lo = pte_buf_q[0][27:10];
            assign sp_nz_g0     = |super_ppn_lo[5:0];
            assign sp_nz_g1     = |super_ppn_lo[11:6];
            assign sp_nz_g2     = |super_ppn_lo[17:12];
            assign sp_nz_9      = sp_nz_g0 || (|super_ppn_lo[8:6]);
            assign sp_nz_18     = sp_nz_g0 || sp_nz_g1 || sp_nz_g2;
            assign cur_super_misaligned = (level_q == 2'd2) ? sp_nz_18 :
                                          (level_q == 2'd1) ? sp_nz_9  : 1'b0;

            always_comb begin
                coal_sub_mask = 4'b0000;
                for (int k = 0; k < 4; k++) begin
                    logic [63:0] k_pte;
                    logic [5:0]  k_perm;
                    logic [43:0] k_ppn;
                    logic [1:0]  k_idx;
                    k_pte  = pte_buf_q[k];
                    k_perm = mmu_pkg::pte_to_perm(k_pte);
                    k_ppn  = k_pte[53:10];
                    k_idx  = k[1:0];

                    // 合法叶表项 + 相同权限 + 相同全局位 + 物理页号连续 + 无 AXI 错
                    if ((rresp_buf_q[k] == 2'b00) &&
                        mmu_pkg::is_pte_leaf(k_pte) &&
                        (k_pte[mmu_pkg::PTE_G] == cur_global) &&
                        (k_perm == cur_perm) &&
                        (k_ppn == {cur_ppn[43:2], k_idx})) begin
                        coal_sub_mask[k] = 1'b1;
                    end
                end

                coal_cnt = {2'b00, coal_sub_mask[0]} + {2'b00, coal_sub_mask[1]} +
                           {2'b00, coal_sub_mask[2]} + {2'b00, coal_sub_mask[3]};
            end
        end
    endgenerate

    // L0 4-PTE 并行合并判定
    assign natural_aligned = (ENABLE_TLB_COALESCING != 0) && (level_q == 2'd0) && (cur_ppn[1:0] == req_sub_idx);

    // ------------------------------------------------------------------------
    // PTW 主状态机时序逻辑
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q               <= PTW_IDLE;
            vpn_q                 <= '0;
            acc_type_q            <= mmu_pkg::ACC_LOAD;
            priv_q                <= mmu_pkg::PRIV_S;
            asid_q                <= '0;
            sum_q                 <= 1'b0;
            mxr_q                 <= 1'b0;
            level_q               <= INIT_LEVEL;
            pt_base_ppn_q         <= '0;
            aborted_q             <= 1'b0;
            beat_cnt_q            <= 3'd0;
            resp_fault_q          <= 1'b0;
            resp_fault_cause_q    <= 4'd0;
            resp_global_q         <= 1'b0;
            resp_pg_size_q        <= mmu_pkg::PG_4K;
            resp_is_coalesced_q   <= 1'b0;
            resp_sub_valid_q      <= 4'b0000;
            resp_ppn_q            <= '0;
            resp_perm_q           <= 6'd0;
            resp_coalesced_fill_q <= 1'b0;
            for (int k = 0; k < 4; k++) begin
                pte_buf_q[k]   <= '0;
                rresp_buf_q[k] <= 2'b00;
            end
        end else begin
            case (state_q)
                PTW_IDLE: begin
                    aborted_q             <= 1'b0;
                    resp_coalesced_fill_q <= 1'b0;
                    if (req_valid_i && !abort_i) begin
                        vpn_q         <= req_va_i[12 + VPN_W - 1 : 12];
                        acc_type_q    <= req_acc_type_i;
                        priv_q        <= req_priv_i;
                        asid_q        <= satp_asid_i;
                        sum_q         <= mstatus_sum_i;
                        mxr_q         <= mstatus_mxr_i;
                        level_q       <= INIT_LEVEL;
                        pt_base_ppn_q <= satp_ppn_i;

                        // 规范虚拟地址检查：非规范地址直接报页故障，不发起总线访问
                        if (!req_va_canon) begin
                            resp_fault_q       <= 1'b1;
                            resp_fault_cause_q <= mmu_pkg::page_fault_cause(req_acc_type_i);
                            state_q            <= PTW_RESP;
                        end else begin
                            state_q <= PTW_AR;
                        end
                    end
                end

                PTW_AR: begin
                    // 遵循 AXI4 A3.2.1 规范：ARVALID 拉高后在 ARREADY 握手前不得撤回
                    if (abort_i) begin
                        aborted_q <= 1'b1;
                    end
                    if (m_axi_arready_i) begin
                        beat_cnt_q <= 3'd0;
                        state_q    <= PTW_R;
                    end
                end

                PTW_R: begin
                    if (abort_i) begin
                        aborted_q <= 1'b1;
                    end
                    if (m_axi_rvalid_i) begin
                        for (int k = 0; k < 4; k++) begin
                            pte_buf_q[k]   <= pte_buf_next[k];
                            rresp_buf_q[k] <= rresp_buf_next[k];
                        end
                        beat_cnt_q <= beat_cnt_q + 3'd1;

                        if (m_axi_rlast_i || (beat_cnt_q == last_beat_idx)) begin
                            if (aborted_q || abort_i) begin
                                state_q <= PTW_IDLE;
                            end else begin
                                state_q <= PTW_CHECK;
                            end
                        end
                    end
                end

                PTW_CHECK: begin
                    if (abort_i) begin
                        state_q <= PTW_IDLE;
                    end else if (cur_rresp != 2'b00) begin
                        // AXI 总线读错误 -> 上报 Access Fault
                        resp_fault_q          <= 1'b1;
                        resp_fault_cause_q    <= mmu_pkg::access_fault_cause(acc_type_q);
                        resp_coalesced_fill_q <= 1'b0;
                        state_q               <= PTW_RESP;
                    end else if (level_q != 2'd0) begin
                        // Sv39 L2/L1 或 Sv32 L1 级处理
                        if (cur_valid_ptr) begin
                            // 非叶指针表项：下钻下一级页表
                            pt_base_ppn_q <= cur_ppn;
                            level_q       <= level_q - 2'd1;
                            state_q       <= PTW_AR;
                        end else if (cur_valid_leaf && !cur_super_misaligned && cur_perm_ok) begin
                            // 合法大页/巨页（Sv39: 1GB/2MB; Sv32: 4MB）
                            resp_fault_q          <= 1'b0;
                            resp_fault_cause_q    <= 4'd0;
                            resp_global_q         <= cur_global;
                            resp_pg_size_q        <= SV32_MODE ? mmu_pkg::PG_4M :
                                                     ((level_q == 2'd2) ? mmu_pkg::PG_1G : mmu_pkg::PG_2M);
                            resp_is_coalesced_q   <= 1'b0;
                            resp_sub_valid_q      <= 4'b1111;
                            resp_ppn_q            <= cur_ppn;
                            resp_perm_q           <= cur_perm;
                            resp_coalesced_fill_q <= 1'b0;
                            state_q               <= PTW_RESP;
                        end else begin
                            // 非法 PTE、未对齐大页或权限/AD 不足 -> 页故障
                            resp_fault_q          <= 1'b1;
                            resp_fault_cause_q    <= mmu_pkg::page_fault_cause(acc_type_q);
                            resp_coalesced_fill_q <= 1'b0;
                            state_q               <= PTW_RESP;
                        end
                    end else begin
                        // L0 叶级处理（L0 不允许指针表项）
                        if (cur_valid_leaf && cur_perm_ok) begin
                            resp_fault_q       <= 1'b0;
                            resp_fault_cause_q <= 4'd0;
                            resp_global_q      <= cur_global;
                            resp_pg_size_q     <= mmu_pkg::PG_4K;
                            resp_perm_q        <= cur_perm;

                            if (natural_aligned) begin
                                // 自然对齐：单拍回填合并簇（最多 4 页）
                                resp_is_coalesced_q   <= 1'b1;
                                resp_sub_valid_q      <= coal_sub_mask;
                                resp_ppn_q            <= {cur_ppn[PPN_W-1:2], 2'b00};
                                resp_coalesced_fill_q <= (coal_cnt > 3'd1);
                            end else begin
                                // 非对齐单页兜底或关闭合并模式：仅回填当前请求的 4KB 页
                                resp_is_coalesced_q   <= 1'b0;
                                resp_sub_valid_q      <= (4'b0001 << req_sub_idx);
                                resp_ppn_q            <= cur_ppn;
                                resp_coalesced_fill_q <= 1'b0;
                            end
                            state_q <= PTW_RESP;
                        end else begin
                            resp_fault_q          <= 1'b1;
                            resp_fault_cause_q    <= mmu_pkg::page_fault_cause(acc_type_q);
                            resp_coalesced_fill_q <= 1'b0;
                            state_q               <= PTW_RESP;
                        end
                    end
                end

                PTW_RESP: begin
                    state_q <= PTW_IDLE;
                end

                default: begin
                    state_q <= PTW_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // 输出端口连续赋值
    // ------------------------------------------------------------------------
    assign req_ready_o           = (state_q == PTW_IDLE);
    assign resp_valid_o          = (state_q == PTW_RESP) && !abort_i;
    assign resp_fault_o          = resp_fault_q;
    assign resp_fault_cause_o    = resp_fault_cause_q;
    assign resp_tag_o            = vpn_q[VPN_W-1:2];
    assign resp_asid_o           = asid_q;
    assign resp_global_o         = resp_global_q;
    assign resp_pg_size_o        = resp_pg_size_q;
    assign resp_is_coalesced_o   = resp_is_coalesced_q;
    assign resp_sub_valid_o      = resp_sub_valid_q;
    assign resp_ppn_o            = resp_ppn_q;
    assign resp_perm_o           = resp_perm_q;
    assign resp_coalesced_fill_o = resp_coalesced_fill_q;

    // AXI4 Read Master 端口驱动
    assign m_axi_arid_o    = '0;
    assign m_axi_araddr_o  = araddr_comb[AXI_ADDR_WIDTH-1:0];
    assign m_axi_arlen_o   = arlen_comb;
    assign m_axi_arsize_o  = arsize_comb;
    assign m_axi_arburst_o = 2'b01;  // INCR 递增突发
    assign m_axi_arlock_o  = 1'b0;
    assign m_axi_arcache_o = 4'b0011; // Normal Non-cacheable Bufferable
    assign m_axi_arprot_o  = 3'b001;  // Privileged Data Access
    assign m_axi_arvalid_o = (state_q == PTW_AR);
    assign m_axi_rready_o  = (state_q == PTW_R);

endmodule

`default_nettype wire
