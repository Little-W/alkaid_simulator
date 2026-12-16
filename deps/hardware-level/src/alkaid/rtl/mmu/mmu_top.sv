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
// 文件名: mmu_top.sv
// 描述  : Alkaid RISC-V Sv39 MMU 顶层模块
//         集成 L1 ITLB + L1 DTLB + 共享 L2 STLB + 硬件 PTW + IFU/LSU 缺失仲裁器
//         - M 态直通与 satp.MODE==Bare 直通；支持 LSU MPRV/MPP 有效特权级切换
//         - 完整 SUM / MXR / U / R / W / X / A / D 与 AMO (R+W+D) 权限检查
//         - 输出 L1/L2 命中/缺失、PTW 请求与多页合并填充性能计数器脉冲（用于 Phase 5 A/B 评测）
// ============================================================================

`default_nettype none
`include "mmu_pkg.svh"

module mmu_top #(
    parameter int ENABLE_TLB_COALESCING = 1, // 1: 启用 4 页合并 + L0 4-beat 突发; 0: 标准单页 TLB
    parameter int L1_ITLB_ENTRIES       = 16,   // L1 ITLB 物理表项数
    parameter int L1_DTLB_ENTRIES       = 16,   // L1 DTLB 物理表项数
    parameter int L2_STLB_SETS          = 64,   // L2 STLB 组数
    parameter int L2_STLB_WAYS          = 4,    // L2 STLB 路数
    parameter int L2_SUPER_ENTRIES      = 8,    // L2 STLB 大页/巨页旁路项数
    parameter int AXI_ID_WIDTH          = 4,    // AXI4 ID 位宽
    parameter int AXI_ADDR_WIDTH        = 64,   // AXI4 地址位宽
    parameter int AXI_DATA_WIDTH        = 64,   // AXI4 数据位宽
    parameter bit REGISTER_DTLB_RESP    = 1'b1, // 1: Sv39 模式下寄存 L1 DTLB 响应切断组合长路径（M态/Bare 仍 0 周期直通）
    parameter bit REGISTER_ITLB_RESP    = 1'b1  // 1: Sv39 模式下启用单表项寄存 uITLB + 寄存取指故障，切断 u_l1_itlb -> IFU/ICache 组合长路径
) (
    input  wire                      clk,                   // 系统时钟
    input  wire                      rst_n,                 // 低有效异步复位

    // ------------------------------------------------------------------------
    // 特权级与 CSR 控制接口
    // ------------------------------------------------------------------------
    input  wire [1:0]                cur_priv_i,            // 当前特权级 (M=11, S=01, U=00)
    input  wire [63:0]               satp_i,                // satp CSR 值
    input  wire                      mstatus_mprv_i,        // mstatus.MPRV（仅影响 LSU）
    input  wire [1:0]                mstatus_mpp_i,         // mstatus.MPP
    input  wire                      mstatus_sum_i,         // mstatus.SUM
    input  wire                      mstatus_mxr_i,         // mstatus.MXR

    // ------------------------------------------------------------------------
    // sfence.vma 冲刷控制接口
    // ------------------------------------------------------------------------
    input  wire                      sfence_valid_i,        // sfence.vma 触发脉冲
    input  wire                      sfence_va_valid_i,     // rs1 != 0
    input  wire [63:0]               sfence_va_i,           // rs1 虚拟地址
    input  wire                      sfence_asid_valid_i,   // rs2 != 0
    input  wire [7:0]                sfence_asid_i,         // rs2[7:0] ASID
    output wire                      sfence_busy_o,         // L2 STLB 冲刷忙（流水线停顿信号）

    // ------------------------------------------------------------------------
    // IFU 取指地址转换端口（L1 ITLB 命中 0 额外周期）
    // ------------------------------------------------------------------------
    input  wire                      ifu_req_valid_i,       // IFU 地址转换请求有效
    input  wire [63:0]               ifu_req_va_i,          // IFU 64 位虚拟地址
    output wire                      ifu_resp_valid_o,      // IFU 转换结果有效（命中/直通/故障）
    output wire [63:0]               ifu_resp_pa_o,         // IFU 64 位物理地址
    output wire                      ifu_resp_fault_o,      // IFU 页故障或访问故障
    output wire [3:0]                ifu_resp_fault_cause_o,// IFU 异常原因码 (1 或 12)
    output wire                      ifu_stall_o,           // IFU 转换停顿（缺失或冲刷忙）

    // ------------------------------------------------------------------------
    // LSU 访存地址转换端口（L1 DTLB 命中 0 额外周期）
    // ------------------------------------------------------------------------
    input  wire                      lsu_req_valid_i,       // LSU 地址转换请求有效
    input  wire [63:0]               lsu_req_va_i,          // LSU 64 位虚拟地址
    input  wire [1:0]                lsu_req_acc_type_i,    // LSU 访存类型 (01:Load, 10:Store, 11:AMO)
    input  wire                      lsu_ex_hold_i,         // EXU 非 MMU 停顿/LSU 访存停顿（保持已寄存的 Sv39 DTLB 响应）
    output wire                      lsu_resp_valid_o,      // LSU 转换结果有效（命中/直通/故障）
    output wire [63:0]               lsu_resp_pa_o,         // LSU 64 位物理地址
    output wire                      lsu_resp_fault_o,      // LSU 页故障或访问故障
    output wire [3:0]                lsu_resp_fault_cause_o,// LSU 异常原因码 (5/7/13/15)
    output wire                      lsu_stall_o,           // LSU 转换停顿（缺失或冲刷忙）

    // ------------------------------------------------------------------------
    // 64-bit AXI4 Read Master 接口（PTW 读页表用）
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
    output wire                      m_axi_rready_o,

    // ------------------------------------------------------------------------
    // 性能计数器单拍脉冲输出（用于 Phase 5 A/B 性能评测）
    // ------------------------------------------------------------------------
    output wire                      perf_itlb_hit_o,       // L1 ITLB 命中脉冲
    output wire                      perf_itlb_miss_o,      // L1 ITLB 缺失脉冲
    output wire                      perf_dtlb_hit_o,       // L1 DTLB 命中脉冲
    output wire                      perf_dtlb_miss_o,      // L1 DTLB 缺失脉冲
    output wire                      perf_stlb_hit_o,       // L2 STLB 命中脉冲
    output wire                      perf_stlb_miss_o,      // L2 STLB 缺失脉冲
    output wire                      perf_ptw_req_o,        // PTW 发起请求脉冲
    output wire                      perf_coalesced_fills_o // PTW 多页合并回填成功脉冲
);

    // ------------------------------------------------------------------------
    // SATP 字段解包与有效特权级计算
    // ------------------------------------------------------------------------
    logic [3:0]  satp_mode;
    logic [7:0]  satp_asid;
    logic [43:0] satp_ppn;
    logic [7:0]  unused_satp_asid_hi;
    logic [24:0] unused_sfence_va_hi;

    assign satp_mode           = satp_i[63:60];
    assign unused_satp_asid_hi = satp_i[59:52];
    assign satp_asid           = satp_i[51:44];
    assign satp_ppn            = satp_i[43:0];
    assign unused_sfence_va_hi = sfence_va_i[63:39];

    // 锁存上一拍 Sv39 有效 satp 字段（不含未使用的 ASID 高 8 位），检测 csrw satp 切换；
    // satp 切换时仅中止在途推测性 PTW 并阻断陈旧回填，不冲刷既有带 ASID 标记的 TLB 表项
    logic [3:0]  satp_mode_q;
    logic [7:0]  satp_asid_q;
    logic [43:0] satp_ppn_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            satp_mode_q <= 4'd0;
            satp_asid_q <= 8'd0;
            satp_ppn_q  <= 44'd0;
        end else begin
            satp_mode_q <= satp_mode;
            satp_asid_q <= satp_asid;
            satp_ppn_q  <= satp_ppn;
        end
    end

    logic satp_changed;
    assign satp_changed = (satp_mode != satp_mode_q) ||
                          (satp_asid != satp_asid_q) ||
                          (satp_ppn  != satp_ppn_q);

    logic mmu_flush_abort;
    assign mmu_flush_abort = sfence_valid_i || satp_changed;

    logic [1:0] ifu_eff_priv;
    logic [1:0] lsu_eff_priv;
    logic       ifu_trans_en;
    logic       lsu_trans_en;
    logic       ifu_va_canon;
    logic       lsu_va_canon;

    // IFU 始终使用 cur_priv_i（MPRV 对取指无效）
    assign ifu_eff_priv = cur_priv_i;
    // LSU 在 M 态且 MPRV=1 时使用 MPP 作为有效特权级
    assign lsu_eff_priv = ((cur_priv_i == mmu_pkg::PRIV_M) && mstatus_mprv_i) ? mstatus_mpp_i : cur_priv_i;

    assign ifu_trans_en = (satp_mode == mmu_pkg::SATP_MODE_SV39) && (ifu_eff_priv != mmu_pkg::PRIV_M);
    assign lsu_trans_en = (satp_mode == mmu_pkg::SATP_MODE_SV39) && (lsu_eff_priv != mmu_pkg::PRIV_M);

    assign ifu_va_canon = mmu_pkg::is_canonical_va(ifu_req_va_i[63:38]);
    assign lsu_va_canon = mmu_pkg::is_canonical_va(lsu_req_va_i[63:38]);

    // ------------------------------------------------------------------------
    // L1 ITLB / L1 DTLB 实例连接信号
    // ------------------------------------------------------------------------
    logic        itlb_hit;
    logic [55:0] itlb_pa;
    logic [5:0]  itlb_perm;
    logic [1:0]  unused_itlb_pg_size;
    logic        unused_itlb_is_coal;

    logic        dtlb_hit;
    logic [55:0] dtlb_pa;
    logic [5:0]  dtlb_perm;
    logic [1:0]  unused_dtlb_pg_size;
    logic        unused_dtlb_is_coal;

    logic        itlb_refill_valid;
    logic        dtlb_refill_valid;
    logic [24:0] l1_refill_tag;
    logic [7:0]  l1_refill_asid;
    logic        l1_refill_global;
    logic [1:0]  l1_refill_pg_size;
    logic        l1_refill_is_coal;
    logic [3:0]  l1_refill_sub_valid;
    logic [43:0] l1_refill_ppn;
    logic [5:0]  l1_refill_perm;

    // ------------------------------------------------------------------------
    // L2 STLB 实例连接信号
    // ------------------------------------------------------------------------
    logic        stlb_req_valid;
    logic [38:0] stlb_req_va;
    logic        stlb_resp_valid;
    logic        stlb_resp_hit;
    logic [24:0] stlb_resp_tag;
    logic [7:0]  stlb_resp_asid;
    logic        stlb_resp_global;
    logic [1:0]  stlb_resp_pg_size;
    logic        stlb_resp_is_coal;
    logic [3:0]  stlb_resp_sub_valid;
    logic [43:0] stlb_resp_ppn;
    logic [5:0]  stlb_resp_perm;
    logic        stlb_refill_valid;
    logic        stlb_sfence_busy;

    // ------------------------------------------------------------------------
    // PTW 实例连接信号
    // ------------------------------------------------------------------------
    logic        ptw_req_valid;
    logic        ptw_req_ready;
    logic        ptw_abort;
    logic        ptw_resp_valid;
    logic        ptw_resp_fault;
    logic [3:0]  ptw_resp_fault_cause;
    logic [24:0] ptw_resp_tag;
    logic [7:0]  ptw_resp_asid;
    logic        ptw_resp_global;
    logic [1:0]  ptw_resp_pg_size;
    logic        ptw_resp_is_coal;
    logic [3:0]  ptw_resp_sub_valid;
    logic [43:0] ptw_resp_ppn;
    logic [5:0]  ptw_resp_perm;
    logic        ptw_resp_coal_fill;

    // ------------------------------------------------------------------------
    // L1 命中权限检查与缺失检测
    // ------------------------------------------------------------------------
    logic ifu_perm_ok;
    logic lsu_perm_ok;
    logic ifu_l1_miss;
    logic lsu_l1_miss;

    assign ifu_perm_ok = mmu_pkg::check_perm(itlb_perm, ifu_eff_priv, mmu_pkg::ACC_FETCH, mstatus_sum_i, mstatus_mxr_i);
    assign lsu_perm_ok = mmu_pkg::check_perm(dtlb_perm, lsu_eff_priv, lsu_req_acc_type_i, mstatus_sum_i, mstatus_mxr_i);

    logic        itlb_cache_valid_q;
    logic [26:0] itlb_cache_vpn_q;
    logic [1:0]  itlb_cache_priv_q;
    logic [43:0] itlb_cache_ppn_q;
    logic        itlb_fault_valid_q;
    logic [26:0] itlb_fault_vpn_q;
    logic        itlb_fault_noncanon_q;
    logic [1:0]  itlb_fault_priv_q;
    logic [3:0]  itlb_fault_cause_q;
    logic        itlb_cache_hit;
    logic        itlb_fault_match;

    logic        dtlb_resp_valid_q;
    logic [43:0] dtlb_resp_ppn_q;
    logic        dtlb_resp_fault_q;
    logic [3:0]  dtlb_resp_cause_q;
    logic        udtlb_hit;

    assign ifu_l1_miss = ifu_req_valid_i && ifu_trans_en && ifu_va_canon && !itlb_hit &&
                         !(REGISTER_ITLB_RESP && (itlb_cache_hit || itlb_fault_match));
    assign lsu_l1_miss = lsu_req_valid_i && lsu_trans_en && lsu_va_canon && !dtlb_hit &&
                         !(REGISTER_DTLB_RESP && (dtlb_resp_valid_q || udtlb_hit));

    // ------------------------------------------------------------------------
    // 缺失仲裁与 L2 STLB / PTW 控制状态机（LSU 优先级高于 IFU）
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        MISS_IDLE      = 2'd0, // 空闲，仲裁 LSU/IFU 缺失
        MISS_STLB_WAIT = 2'd1, // 等待 L2 STLB 同步读响应
        MISS_PTW_WAIT  = 2'd2, // 等待 PTW 页表遍历完成
        MISS_REFILL    = 2'd3  // 等待寄存回填级写入 L1 TLB，防止重复发起缺失
    } miss_state_t;

    miss_state_t miss_state_q;
    logic        miss_is_lsu_q;
    logic [63:0] miss_va_q;
    logic [1:0]  miss_acc_q;
    logic [1:0]  miss_priv_q;

    // L1 缺失到 L2 STLB 查表的单拍寄存请求脉冲（切断 L1 TLB 查表 -> L2 STLB 查表组合长路径）
    logic        stlb_req_valid_q;

    // L2 STLB / PTW 到 L1 ITLB / L1 DTLB 的单拍寄存回填流水级（切断组合回填长路径）
    logic        l1_refill_valid_q;
    logic        l1_refill_is_lsu_q;
    logic [24:0] l1_refill_tag_q;
    logic [7:0]  l1_refill_asid_q;
    logic        l1_refill_global_q;
    logic [1:0]  l1_refill_pg_size_q;
    logic        l1_refill_is_coal_q;
    logic [3:0]  l1_refill_sub_valid_q;
    logic [43:0] l1_refill_ppn_q;
    logic [5:0]  l1_refill_perm_q;

    // 记录刚完成回填的通道（防止回填后次拍重放时重复计入 L1 Hit 性能计数器）
    logic        just_refilled_ifu_q;
    logic        just_refilled_lsu_q;

    // 性能计数器组合脉冲
    logic        perf_itlb_hit_comb;
    logic        perf_itlb_miss_comb;
    logic        perf_dtlb_hit_comb;
    logic        perf_dtlb_miss_comb;
    logic        perf_stlb_hit_comb;
    logic        perf_stlb_miss_comb;
    logic        perf_ptw_req_comb;
    logic        perf_coal_fill_comb;

    // 缺失处理控制组合信号
    logic        accept_lsu_miss;
    logic        accept_ifu_miss;
    logic        stlb_hit_refill;
    logic        ptw_ok_refill;
    logic        ptw_fault_ifu;
    logic        ptw_fault_lsu;

    assign accept_lsu_miss = (miss_state_q == MISS_IDLE) && !mmu_flush_abort && !stlb_sfence_busy &&
                             ptw_req_ready && lsu_l1_miss;
    assign accept_ifu_miss = (miss_state_q == MISS_IDLE) && !mmu_flush_abort && !stlb_sfence_busy &&
                             ptw_req_ready && !lsu_l1_miss && ifu_l1_miss;

    // 使用寄存后的缺失请求脉冲与 miss_va_q 驱动 L2 STLB，隔离 L1 组合查表路径
    assign stlb_req_valid  = stlb_req_valid_q && !mmu_flush_abort;
    assign stlb_req_va     = miss_va_q[38:0];

    // 检查当前 IFU/LSU 请求是否仍与在途缺失页号和特权级一致，防止分支/异常冲刷后陈旧 PTW 故障污染新 PC
    logic ifu_miss_still_matches;
    logic lsu_miss_still_matches;
    logic ifu_stlb_cancelled;

    assign ifu_miss_still_matches = ifu_req_valid_i && (ifu_req_va_i[38:12] == miss_va_q[38:12]) &&
                                    (ifu_eff_priv == miss_priv_q);
    assign lsu_miss_still_matches = lsu_req_valid_i && (lsu_req_va_i[38:12] == miss_va_q[38:12]) &&
                                    (lsu_eff_priv == miss_priv_q) && (lsu_req_acc_type_i == miss_acc_q);
    assign ifu_stlb_cancelled     = !miss_is_lsu_q && !ifu_miss_still_matches;

    assign stlb_hit_refill = (miss_state_q == MISS_STLB_WAIT) && stlb_resp_valid && stlb_resp_hit && !mmu_flush_abort;
    assign ptw_req_valid   = (miss_state_q == MISS_STLB_WAIT) && stlb_resp_valid && !stlb_resp_hit &&
                             !mmu_flush_abort && !ifu_stlb_cancelled;
    assign ptw_abort       = mmu_flush_abort;

    assign ptw_ok_refill   = (miss_state_q == MISS_PTW_WAIT) && ptw_resp_valid && !ptw_resp_fault && !mmu_flush_abort;
    assign ptw_fault_lsu   = (miss_state_q == MISS_PTW_WAIT) && ptw_resp_valid && ptw_resp_fault &&
                              miss_is_lsu_q && lsu_miss_still_matches;
    assign ptw_fault_ifu   = (miss_state_q == MISS_PTW_WAIT) && ptw_resp_valid && ptw_resp_fault &&
                             !miss_is_lsu_q && ifu_miss_still_matches;

    // 回填路径多路选择：L2 STLB 命中或 PTW 正常完成后先寄存一拍再写入 L1 ITLB/DTLB
    // mmu_flush_abort（sfence.vma 或 satp 切换）同步门控并清零寄存回填级，防止旧 satp 陈旧表项污染 TLB
    logic        l1_refill_en_comb;
    assign l1_refill_en_comb   = stlb_hit_refill || ptw_ok_refill;

    assign itlb_refill_valid   = l1_refill_valid_q && !l1_refill_is_lsu_q && !mmu_flush_abort;
    assign dtlb_refill_valid   = l1_refill_valid_q &&  l1_refill_is_lsu_q && !mmu_flush_abort;
    assign stlb_refill_valid   = ptw_ok_refill;

    assign l1_refill_tag       = l1_refill_tag_q;
    assign l1_refill_asid      = l1_refill_asid_q;
    assign l1_refill_global    = l1_refill_global_q;
    assign l1_refill_pg_size   = l1_refill_pg_size_q;
    assign l1_refill_is_coal   = l1_refill_is_coal_q;
    assign l1_refill_sub_valid = l1_refill_sub_valid_q;
    assign l1_refill_ppn       = l1_refill_ppn_q;
    assign l1_refill_perm      = l1_refill_perm_q;

    // 缺失状态机与 L1 寄存回填级时序逻辑
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miss_state_q          <= MISS_IDLE;
            miss_is_lsu_q         <= 1'b0;
            miss_va_q             <= 64'd0;
            miss_acc_q            <= mmu_pkg::ACC_LOAD;
            miss_priv_q           <= mmu_pkg::PRIV_S;
            stlb_req_valid_q      <= 1'b0;
            l1_refill_valid_q     <= 1'b0;
            l1_refill_is_lsu_q    <= 1'b0;
            l1_refill_tag_q       <= 25'd0;
            l1_refill_asid_q      <= 8'd0;
            l1_refill_global_q    <= 1'b0;
            l1_refill_pg_size_q   <= mmu_pkg::PG_4K;
            l1_refill_is_coal_q   <= 1'b0;
            l1_refill_sub_valid_q <= 4'b0000;
            l1_refill_ppn_q       <= 44'd0;
            l1_refill_perm_q      <= 6'd0;
            just_refilled_ifu_q   <= 1'b0;
            just_refilled_lsu_q   <= 1'b0;
        end else begin
            just_refilled_ifu_q <= itlb_refill_valid;
            just_refilled_lsu_q <= dtlb_refill_valid;

            if (mmu_flush_abort) begin
                // sfence.vma 冲刷或 satp 切换时立即清除在途缺失状态、待查表请求与待回填寄存器
                miss_state_q      <= MISS_IDLE;
                stlb_req_valid_q  <= 1'b0;
                l1_refill_valid_q <= 1'b0;
            end else begin
                // L2 STLB 查表请求仅在接收新缺失的下一拍拉高一拍
                stlb_req_valid_q <= accept_lsu_miss || accept_ifu_miss;

                // 默认清除上一拍已送出的 L1 回填脉冲；若有新回填则锁存数据
                if (l1_refill_en_comb) begin
                    l1_refill_valid_q     <= 1'b1;
                    l1_refill_is_lsu_q    <= miss_is_lsu_q;
                    l1_refill_tag_q       <= stlb_hit_refill ? stlb_resp_tag       : ptw_resp_tag;
                    l1_refill_asid_q      <= stlb_hit_refill ? stlb_resp_asid      : ptw_resp_asid;
                    l1_refill_global_q    <= stlb_hit_refill ? stlb_resp_global    : ptw_resp_global;
                    l1_refill_pg_size_q   <= stlb_hit_refill ? stlb_resp_pg_size   : ptw_resp_pg_size;
                    l1_refill_is_coal_q   <= stlb_hit_refill ? stlb_resp_is_coal   : ptw_resp_is_coal;
                    l1_refill_sub_valid_q <= stlb_hit_refill ? stlb_resp_sub_valid : ptw_resp_sub_valid;
                    l1_refill_ppn_q       <= stlb_hit_refill ? stlb_resp_ppn       : ptw_resp_ppn;
                    l1_refill_perm_q      <= stlb_hit_refill ? stlb_resp_perm      : ptw_resp_perm;
                end else begin
                    l1_refill_valid_q     <= 1'b0;
                end

                case (miss_state_q)
                    MISS_IDLE: begin
                        if (accept_lsu_miss) begin
                            miss_is_lsu_q <= 1'b1;
                            miss_va_q     <= lsu_req_va_i;
                            miss_acc_q    <= lsu_req_acc_type_i;
                            miss_priv_q   <= lsu_eff_priv;
                            miss_state_q  <= MISS_STLB_WAIT;
                        end else if (accept_ifu_miss) begin
                            miss_is_lsu_q <= 1'b0;
                            miss_va_q     <= ifu_req_va_i;
                            miss_acc_q    <= mmu_pkg::ACC_FETCH;
                            miss_priv_q   <= ifu_eff_priv;
                            miss_state_q  <= MISS_STLB_WAIT;
                        end
                    end

                    MISS_STLB_WAIT: begin
                        if (stlb_resp_valid) begin
                            if (stlb_resp_hit) begin
                                // 进入 MISS_REFILL 等待单拍寄存回填写入 L1 TLB
                                miss_state_q <= MISS_REFILL;
                            end else if (ifu_stlb_cancelled) begin
                                miss_state_q <= MISS_IDLE;
                            end else begin
                                miss_state_q <= MISS_PTW_WAIT;
                            end
                        end
                    end

                    MISS_PTW_WAIT: begin
                        if (ptw_resp_valid) begin
                            if (!ptw_resp_fault) begin
                                // PTW 正常返回：进入 MISS_REFILL 等待写入 L1 TLB
                                miss_state_q <= MISS_REFILL;
                            end else begin
                                miss_state_q <= MISS_IDLE;
                            end
                        end
                    end

                    MISS_REFILL: begin
                        // L1 TLB 在本拍上升沿完成回填，下一拍返回 IDLE 并命中新表项
                        miss_state_q <= MISS_IDLE;
                    end

                    default: begin
                        miss_state_q <= MISS_IDLE;
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------------------
    // IFU / LSU 组合响应生成（扁平并行逻辑，消除 6 级串联 if-else 深度）
    // ------------------------------------------------------------------------
    logic        sfence_block;
    logic        lsu_sfence_block;
    assign sfence_block     = stlb_sfence_busy || sfence_valid_i;
    // LSU 侧在 EXU 发射 sfence.vma 当拍与 req_mem_i 互斥，仅由纯 FF 寄存器 stlb_sfence_busy 阻断，
    // 彻底切断 lsu_mem_inflight_busy -> sfence_valid_i -> lsu_resp_fault_o -> exu_lsu 组合路径
    assign lsu_sfence_block = stlb_sfence_busy;

    logic        ifu_trans_active;
    logic        ifu_page_fault;
    logic        ifu_ptw_fault_act;
    logic        ifu_resp_valid_comb;
    logic [63:0] ifu_resp_pa_comb;
    logic        ifu_resp_fault_comb;
    logic [3:0]  ifu_resp_cause_comb;
    logic        ifu_stall_comb;

    logic ifu_ctrl_en;
    assign ifu_ctrl_en         = ifu_req_valid_i && !sfence_block;
    assign ifu_trans_active    = ifu_ctrl_en && ifu_trans_en;
    assign ifu_page_fault      = ifu_trans_active && (!ifu_va_canon || (itlb_hit && !ifu_perm_ok));
    assign ifu_ptw_fault_act   = ifu_trans_active && ifu_va_canon && !itlb_hit && ptw_fault_ifu;

    // ------------------------------------------------------------------------
    // Sv39 单表项寄存 uITLB + 单拍寄存取指故障（彻底切断 u_l1_itlb -> IFU/ICache 组合长路径）
    //   - M 态或 satp.MODE==Bare (ifu_trans_en==0)：0 周期直通，对裸机 IPC 零影响
    //   - Sv39 同页取指 (itlb_cache_hit==1)：0 额外停顿，1.0 beat/cycle 吞吐，且与 u_l1_itlb 完全解耦
    //   - Sv39 跨页首次取指：1 拍将 u_l1_itlb 命中结果锁存入 uITLB FF，次拍起纯 FF 输出 PPN
    //   - Sv39 取指故障（非规范 VA / 权限故障 / PTW 故障）：锁存 1 拍故障脉冲后自动清零，不跨 trap 持久缓存
    // ------------------------------------------------------------------------
    generate
        if (REGISTER_ITLB_RESP) begin : gen_reg_itlb_resp
            logic itlb_fill_ok;
            logic itlb_fill_fault;

            assign itlb_cache_hit = itlb_cache_valid_q &&
                                    ifu_va_canon &&
                                    (ifu_eff_priv == itlb_cache_priv_q) &&
                                    (ifu_req_va_i[38:12] == itlb_cache_vpn_q);
            assign itlb_fault_match = itlb_fault_valid_q &&
                                      (ifu_eff_priv == itlb_fault_priv_q) &&
                                      (itlb_fault_noncanon_q ? !ifu_va_canon :
                                       (ifu_va_canon && (ifu_req_va_i[38:12] == itlb_fault_vpn_q)));

            assign itlb_fill_ok    = ifu_trans_active && !itlb_cache_hit && !itlb_fault_match &&
                                     ifu_va_canon && itlb_hit && ifu_perm_ok;
            assign itlb_fill_fault = ifu_trans_active && !itlb_cache_hit && !itlb_fault_match &&
                                     (ifu_page_fault || ifu_ptw_fault_act);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    itlb_cache_valid_q    <= 1'b0;
                    itlb_cache_vpn_q      <= 27'd0;
                    itlb_cache_priv_q     <= mmu_pkg::PRIV_S;
                    itlb_cache_ppn_q      <= 44'd0;
                    itlb_fault_valid_q    <= 1'b0;
                    itlb_fault_vpn_q      <= 27'd0;
                    itlb_fault_noncanon_q <= 1'b0;
                    itlb_fault_priv_q     <= mmu_pkg::PRIV_S;
                    itlb_fault_cause_q    <= 4'd0;
                end else if (mmu_flush_abort) begin
                    itlb_cache_valid_q    <= 1'b0;
                    itlb_fault_valid_q    <= 1'b0;
                end else begin
                    if (itlb_fill_ok) begin
                        itlb_cache_valid_q <= 1'b1;
                        itlb_cache_vpn_q   <= ifu_req_va_i[38:12];
                        itlb_cache_priv_q  <= ifu_eff_priv;
                        itlb_cache_ppn_q   <= itlb_pa[55:12];
                    end

                    if (itlb_fill_fault) begin
                        itlb_fault_valid_q    <= 1'b1;
                        itlb_fault_vpn_q      <= ifu_req_va_i[38:12];
                        itlb_fault_noncanon_q <= !ifu_va_canon;
                        itlb_fault_priv_q     <= ifu_eff_priv;
                        itlb_fault_cause_q    <= ifu_page_fault ? mmu_pkg::CAUSE_INST_PAGE_FAULT :
                                                                  ptw_resp_fault_cause;
                    end else begin
                        itlb_fault_valid_q    <= 1'b0;
                    end
                end
            end

            assign ifu_resp_valid_comb = ifu_ctrl_en &&
                                         (!ifu_trans_en || itlb_cache_hit || itlb_fault_match);
            assign ifu_resp_pa_comb    = {
                (ifu_trans_en ? {8'd0, itlb_cache_ppn_q} : ifu_req_va_i[63:12]),
                ifu_req_va_i[11:0]
            };
            assign ifu_resp_fault_comb = ifu_trans_active && itlb_fault_match;
            assign ifu_resp_cause_comb = ifu_resp_fault_comb ? itlb_fault_cause_q : 4'd0;
            assign ifu_stall_comb      = ifu_req_valid_i &&
                                         (sfence_block || (ifu_trans_en && !itlb_cache_hit && !itlb_fault_match));
        end else begin : gen_comb_itlb_resp
            assign itlb_cache_valid_q    = 1'b0;
            assign itlb_cache_vpn_q      = 27'd0;
            assign itlb_cache_priv_q     = 2'd0;
            assign itlb_cache_ppn_q      = 44'd0;
            assign itlb_fault_valid_q    = 1'b0;
            assign itlb_fault_vpn_q      = 27'd0;
            assign itlb_fault_noncanon_q = 1'b0;
            assign itlb_fault_priv_q     = 2'd0;
            assign itlb_fault_cause_q    = 4'd0;
            assign itlb_cache_hit        = 1'b0;
            assign itlb_fault_match      = 1'b0;
            // 单级 LUT6 折叠有效/故障响应（<=5 输入），避免 ifu_page_fault || ifu_ptw_fault_act 额外叠加组合级数
            assign ifu_resp_valid_comb = ifu_ctrl_en &&
                                         (!ifu_trans_en || !ifu_va_canon || itlb_hit || ptw_fault_ifu);
            // 页内偏移 [11:0] 在 Sv39 翻译下恒等直通；高位仅按 ifu_trans_en 选择，切断 sfence/hit/canon 到物理地址总线的组合关键路径
            assign ifu_resp_pa_comb    = {
                (ifu_trans_en ? {8'd0, itlb_pa[55:12]} : ifu_req_va_i[63:12]),
                ifu_req_va_i[11:0]
            };
            assign ifu_resp_fault_comb = ifu_trans_active &&
                                         (!ifu_va_canon || (itlb_hit ? !ifu_perm_ok : ptw_fault_ifu));
            assign ifu_resp_cause_comb = ifu_page_fault    ? mmu_pkg::CAUSE_INST_PAGE_FAULT :
                                         ifu_ptw_fault_act ? ptw_resp_fault_cause : 4'd0;
            assign ifu_stall_comb      = ifu_req_valid_i &&
                                         (sfence_block || (ifu_trans_en && ifu_va_canon && !itlb_hit && !ptw_fault_ifu));
        end
    endgenerate

    logic        lsu_trans_active;
    logic        lsu_page_fault;
    logic        lsu_ptw_fault_act;
    logic        lsu_resp_valid_comb;
    logic [63:0] lsu_resp_pa_comb;
    logic        lsu_resp_fault_comb;
    logic [3:0]  lsu_resp_cause_comb;
    logic        lsu_stall_comb;

    assign lsu_trans_active    = lsu_req_valid_i && !lsu_sfence_block && lsu_trans_en;
    assign lsu_page_fault      = lsu_trans_active && (!lsu_va_canon || (dtlb_hit && !lsu_perm_ok));
    assign lsu_ptw_fault_act   = lsu_trans_active && lsu_va_canon && !dtlb_hit && ptw_fault_lsu;

    // ------------------------------------------------------------------------
    // Sv39 L1 DTLB 响应寄存流水级（彻底切断 u_l1_dtlb -> exu_lsu / clint / ifu / axi 组合墙）
    //   - M 态或 satp.MODE==Bare (lsu_trans_en==0)：保持 0 周期直通，对 CoreMark IPC 零影响
    //   - Sv39 翻译使能 (lsu_trans_en==1)：第 1 拍完成 CAM 命中/权限/PA 计算并锁存入 FF，
    //     第 2 拍起由纯 FF 输出 PA、valid、fault、cause 与 stall，并在 lsu_ex_hold_i 期间保持
    // ------------------------------------------------------------------------
    logic lsu_lookup_hit_or_fault;
    assign lsu_lookup_hit_or_fault = lsu_trans_active && (!lsu_va_canon || dtlb_hit || ptw_fault_lsu);

    generate
        if (REGISTER_DTLB_RESP) begin : gen_reg_dtlb_resp
            // 2-entry registered uDTLB (mirrors uITLB): 0 extra stall cycles on same-page hits
            // while keeping the 16-entry u_l1_dtlb CAM completely decoupled from exu_lsu/dcache.
            logic [1:0]  udtlb_valid_q;
            logic [26:0] udtlb_vpn_q     [0:1];
            logic [43:0] udtlb_ppn_q     [0:1];
            logic [1:0]  udtlb_priv_q    [0:1];
            logic [1:0]  udtlb_sum_q;
            logic [1:0]  udtlb_mxr_q;
            logic [1:0]  udtlb_allow_r_q;
            logic [1:0]  udtlb_allow_w_q;
            logic        udtlb_repl_q;

            wire lsu_is_load_acc  = (lsu_req_acc_type_i == mmu_pkg::ACC_LOAD);
            wire lsu_is_write_acc = (lsu_req_acc_type_i == mmu_pkg::ACC_STORE) ||
                                    (lsu_req_acc_type_i == mmu_pkg::ACC_AMO);

            wire udtlb_match0 = udtlb_valid_q[0] && lsu_va_canon &&
                                (lsu_eff_priv  == udtlb_priv_q[0]) &&
                                (mstatus_sum_i == udtlb_sum_q[0]) &&
                                (mstatus_mxr_i == udtlb_mxr_q[0]) &&
                                (lsu_req_va_i[38:12] == udtlb_vpn_q[0]);
            wire udtlb_match1 = udtlb_valid_q[1] && lsu_va_canon &&
                                (lsu_eff_priv  == udtlb_priv_q[1]) &&
                                (mstatus_sum_i == udtlb_sum_q[1]) &&
                                (mstatus_mxr_i == udtlb_mxr_q[1]) &&
                                (lsu_req_va_i[38:12] == udtlb_vpn_q[1]);

            wire udtlb_hit0 = udtlb_match0 &&
                              ((lsu_is_load_acc  && udtlb_allow_r_q[0]) ||
                               (lsu_is_write_acc && udtlb_allow_w_q[0]));
            wire udtlb_hit1 = udtlb_match1 &&
                              ((lsu_is_load_acc  && udtlb_allow_r_q[1]) ||
                               (lsu_is_write_acc && udtlb_allow_w_q[1]));

            assign udtlb_hit = udtlb_hit0 || udtlb_hit1;
            wire [43:0] udtlb_hit_ppn = udtlb_hit1 ? udtlb_ppn_q[1] : udtlb_ppn_q[0];
            wire        udtlb_fill_ok = lsu_trans_active && !dtlb_resp_valid_q && !udtlb_hit &&
                                        lsu_va_canon && dtlb_hit && lsu_perm_ok;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    dtlb_resp_valid_q <= 1'b0;
                    dtlb_resp_ppn_q   <= 44'd0;
                    dtlb_resp_fault_q <= 1'b0;
                    dtlb_resp_cause_q <= 4'd0;
                    udtlb_valid_q     <= 2'b00;
                    udtlb_vpn_q[0]    <= 27'd0;
                    udtlb_vpn_q[1]    <= 27'd0;
                    udtlb_ppn_q[0]    <= 44'd0;
                    udtlb_ppn_q[1]    <= 44'd0;
                    udtlb_priv_q[0]   <= mmu_pkg::PRIV_S;
                    udtlb_priv_q[1]   <= mmu_pkg::PRIV_S;
                    udtlb_sum_q       <= 2'b00;
                    udtlb_mxr_q       <= 2'b00;
                    udtlb_allow_r_q   <= 2'b00;
                    udtlb_allow_w_q   <= 2'b00;
                    udtlb_repl_q      <= 1'b0;
                end else begin
                    if (mmu_flush_abort) begin
                        dtlb_resp_valid_q <= 1'b0;
                        udtlb_valid_q     <= 2'b00;
                    end else begin
                        if (!lsu_req_valid_i || !lsu_trans_en) begin
                            dtlb_resp_valid_q <= 1'b0;
                        end else if (dtlb_resp_valid_q) begin
                            if (!lsu_ex_hold_i) begin
                                dtlb_resp_valid_q <= 1'b0;
                            end
                        end else if (!udtlb_hit && lsu_lookup_hit_or_fault) begin
                            dtlb_resp_valid_q <= 1'b1;
                            dtlb_resp_ppn_q   <= dtlb_pa[55:12];
                            dtlb_resp_fault_q <= lsu_page_fault || lsu_ptw_fault_act;
                            dtlb_resp_cause_q <= lsu_page_fault    ? mmu_pkg::page_fault_cause(lsu_req_acc_type_i) :
                                                 lsu_ptw_fault_act ? ptw_resp_fault_cause : 4'd0;
                        end

                        if (udtlb_fill_ok) begin
                            if (udtlb_match0) begin
                                udtlb_ppn_q[0]     <= dtlb_pa[55:12];
                                udtlb_allow_r_q[0] <= udtlb_allow_r_q[0] || lsu_is_load_acc;
                                udtlb_allow_w_q[0] <= udtlb_allow_w_q[0] || lsu_is_write_acc;
                            end else if (udtlb_match1) begin
                                udtlb_ppn_q[1]     <= dtlb_pa[55:12];
                                udtlb_allow_r_q[1] <= udtlb_allow_r_q[1] || lsu_is_load_acc;
                                udtlb_allow_w_q[1] <= udtlb_allow_w_q[1] || lsu_is_write_acc;
                            end else begin
                                udtlb_valid_q[udtlb_repl_q]   <= 1'b1;
                                udtlb_vpn_q[udtlb_repl_q]     <= lsu_req_va_i[38:12];
                                udtlb_ppn_q[udtlb_repl_q]     <= dtlb_pa[55:12];
                                udtlb_priv_q[udtlb_repl_q]    <= lsu_eff_priv;
                                udtlb_sum_q[udtlb_repl_q]     <= mstatus_sum_i;
                                udtlb_mxr_q[udtlb_repl_q]     <= mstatus_mxr_i;
                                udtlb_allow_r_q[udtlb_repl_q] <= lsu_is_load_acc;
                                udtlb_allow_w_q[udtlb_repl_q] <= lsu_is_write_acc;
                                udtlb_repl_q                  <= ~udtlb_repl_q;
                            end
                        end
                    end
                end
            end

            wire [43:0] reg_dtlb_ppn = dtlb_resp_valid_q ? dtlb_resp_ppn_q : udtlb_hit_ppn;
            assign lsu_resp_valid_comb = lsu_req_valid_i && !lsu_sfence_block &&
                                         (!lsu_trans_en || dtlb_resp_valid_q || udtlb_hit);
            assign lsu_resp_pa_comb    = {
                (lsu_trans_en ? {8'd0, reg_dtlb_ppn} : lsu_req_va_i[63:12]),
                lsu_req_va_i[11:0]
            };
            assign lsu_resp_fault_comb = lsu_req_valid_i && !lsu_sfence_block &&
                                         lsu_trans_en && dtlb_resp_valid_q && dtlb_resp_fault_q;
            assign lsu_resp_cause_comb = lsu_resp_fault_comb ? dtlb_resp_cause_q : 4'd0;
            assign lsu_stall_comb      = lsu_req_valid_i &&
                                         (lsu_sfence_block || (lsu_trans_en && !dtlb_resp_valid_q && !udtlb_hit));
        end else begin : gen_comb_dtlb_resp
            logic unused_lsu_ex_hold;
            assign unused_lsu_ex_hold  = lsu_ex_hold_i ^ lsu_lookup_hit_or_fault;
            assign udtlb_hit           = 1'b0;
            assign dtlb_resp_valid_q   = 1'b0;
            assign dtlb_resp_ppn_q     = 44'd0;
            assign dtlb_resp_fault_q   = 1'b0;
            assign dtlb_resp_cause_q   = 4'd0;
            assign lsu_resp_valid_comb = lsu_req_valid_i && !lsu_sfence_block &&
                                         (!lsu_trans_en || !lsu_va_canon || dtlb_hit || ptw_fault_lsu);
            assign lsu_resp_pa_comb    = {
                (lsu_trans_en ? {8'd0, dtlb_pa[55:12]} : lsu_req_va_i[63:12]),
                lsu_req_va_i[11:0]
            };
            assign lsu_resp_fault_comb = lsu_page_fault || lsu_ptw_fault_act;
            assign lsu_resp_cause_comb = lsu_page_fault    ? mmu_pkg::page_fault_cause(lsu_req_acc_type_i) :
                                         lsu_ptw_fault_act ? ptw_resp_fault_cause : 4'd0;
            assign lsu_stall_comb      = lsu_req_valid_i &&
                                         (lsu_sfence_block || (lsu_trans_en && lsu_va_canon && !dtlb_hit && !ptw_fault_lsu));
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 性能计数器脉冲生成
    // ------------------------------------------------------------------------
    assign perf_itlb_hit_comb  = ifu_req_valid_i && ifu_trans_en && ifu_va_canon &&
                                 (REGISTER_ITLB_RESP ? itlb_cache_hit : itlb_hit) &&
                                 !stlb_sfence_busy && !sfence_valid_i && !just_refilled_ifu_q;
    assign perf_itlb_miss_comb = accept_ifu_miss;
    assign perf_dtlb_hit_comb  = lsu_req_valid_i && lsu_trans_en && lsu_va_canon && dtlb_hit &&
                                 !stlb_sfence_busy && !sfence_valid_i && !just_refilled_lsu_q &&
                                 !(REGISTER_DTLB_RESP && dtlb_resp_valid_q);
    assign perf_dtlb_miss_comb = accept_lsu_miss;
    assign perf_stlb_hit_comb  = stlb_hit_refill;
    assign perf_stlb_miss_comb = ptw_req_valid;
    assign perf_ptw_req_comb   = ptw_req_valid;
    assign perf_coal_fill_comb = ptw_ok_refill && ptw_resp_coal_fill;

    // ------------------------------------------------------------------------
    // 子模块实例化：L1 ITLB / L1 DTLB / L2 STLB / PTW
    // ------------------------------------------------------------------------
    mmu_l1_tlb #(
        .ENTRIES               (L1_ITLB_ENTRIES),
        .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING)
    ) u_l1_itlb (
        .clk                   (clk),
        .rst_n                 (rst_n),
        // 上游响应与缺失逻辑已完整门控 ifu_req_valid_i/ifu_trans_en/ifu_va_canon，此处恒置 1 切断组合串行
        .lookup_valid_i        (1'b1),
        .lookup_va_i           (ifu_req_va_i[38:0]),
        .satp_asid_i           (satp_asid),
        .lookup_hit_o          (itlb_hit),
        .lookup_pa_o           (itlb_pa),
        .lookup_perm_o         (itlb_perm),
        .lookup_pg_size_o      (unused_itlb_pg_size),
        .lookup_is_coalesced_o (unused_itlb_is_coal),
        .refill_valid_i        (itlb_refill_valid),
        .refill_tag_i          (l1_refill_tag),
        .refill_asid_i         (l1_refill_asid),
        .refill_global_i       (l1_refill_global),
        .refill_pg_size_i      (l1_refill_pg_size),
        .refill_is_coalesced_i (l1_refill_is_coal),
        .refill_sub_valid_i    (l1_refill_sub_valid),
        .refill_ppn_i          (l1_refill_ppn),
        .refill_perm_i         (l1_refill_perm),
        .sfence_valid_i        (sfence_valid_i),
        .sfence_va_valid_i     (sfence_va_valid_i),
        .sfence_va_i           (sfence_va_i[38:0]),
        .sfence_asid_valid_i   (sfence_asid_valid_i),
        .sfence_asid_i         (sfence_asid_i)
    );

    mmu_l1_tlb #(
        .ENTRIES               (L1_DTLB_ENTRIES),
        .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING)
    ) u_l1_dtlb (
        .clk                   (clk),
        .rst_n                 (rst_n),
        // 上游响应与缺失逻辑已完整门控 lsu_req_valid_i/lsu_trans_en/lsu_va_canon，此处恒置 1 切断组合串行
        .lookup_valid_i        (1'b1),
        .lookup_va_i           (lsu_req_va_i[38:0]),
        .satp_asid_i           (satp_asid),
        .lookup_hit_o          (dtlb_hit),
        .lookup_pa_o           (dtlb_pa),
        .lookup_perm_o         (dtlb_perm),
        .lookup_pg_size_o      (unused_dtlb_pg_size),
        .lookup_is_coalesced_o (unused_dtlb_is_coal),
        .refill_valid_i        (dtlb_refill_valid),
        .refill_tag_i          (l1_refill_tag),
        .refill_asid_i         (l1_refill_asid),
        .refill_global_i       (l1_refill_global),
        .refill_pg_size_i      (l1_refill_pg_size),
        .refill_is_coalesced_i (l1_refill_is_coal),
        .refill_sub_valid_i    (l1_refill_sub_valid),
        .refill_ppn_i          (l1_refill_ppn),
        .refill_perm_i         (l1_refill_perm),
        .sfence_valid_i        (sfence_valid_i),
        .sfence_va_valid_i     (sfence_va_valid_i),
        .sfence_va_i           (sfence_va_i[38:0]),
        .sfence_asid_valid_i   (sfence_asid_valid_i),
        .sfence_asid_i         (sfence_asid_i)
    );

    mmu_l2_stlb #(
        .SETS                  (L2_STLB_SETS),
        .WAYS                  (L2_STLB_WAYS),
        .SUPER_ENTRIES         (L2_SUPER_ENTRIES),
        .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING)
    ) u_l2_stlb (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .req_valid_i           (stlb_req_valid),
        .req_va_i              (stlb_req_va),
        .satp_asid_i           (satp_asid),
        .resp_valid_o          (stlb_resp_valid),
        .resp_hit_o            (stlb_resp_hit),
        .resp_tag_o            (stlb_resp_tag),
        .resp_asid_o           (stlb_resp_asid),
        .resp_global_o         (stlb_resp_global),
        .resp_pg_size_o        (stlb_resp_pg_size),
        .resp_is_coalesced_o   (stlb_resp_is_coal),
        .resp_sub_valid_o      (stlb_resp_sub_valid),
        .resp_ppn_o            (stlb_resp_ppn),
        .resp_perm_o           (stlb_resp_perm),
        .refill_valid_i        (stlb_refill_valid),
        .refill_tag_i          (ptw_resp_tag),
        .refill_asid_i         (ptw_resp_asid),
        .refill_global_i       (ptw_resp_global),
        .refill_pg_size_i      (ptw_resp_pg_size),
        .refill_is_coalesced_i (ptw_resp_is_coal),
        .refill_sub_valid_i    (ptw_resp_sub_valid),
        .refill_ppn_i          (ptw_resp_ppn),
        .refill_perm_i         (ptw_resp_perm),
        .sfence_valid_i        (sfence_valid_i),
        .sfence_va_valid_i     (sfence_va_valid_i),
        .sfence_va_i           (sfence_va_i[38:0]),
        .sfence_asid_valid_i   (sfence_asid_valid_i),
        .sfence_asid_i         (sfence_asid_i),
        .sfence_busy_o         (stlb_sfence_busy)
    );

    mmu_ptw #(
        .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING),
        .AXI_ID_WIDTH          (AXI_ID_WIDTH),
        .AXI_ADDR_WIDTH        (AXI_ADDR_WIDTH),
        .AXI_DATA_WIDTH        (AXI_DATA_WIDTH)
    ) u_ptw (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .req_valid_i           (ptw_req_valid),
        .req_ready_o           (ptw_req_ready),
        .req_va_i              (miss_va_q),
        .req_acc_type_i        (miss_acc_q),
        .req_priv_i            (miss_priv_q),
        .satp_ppn_i            (satp_ppn),
        .satp_asid_i           (satp_asid),
        .mstatus_sum_i         (mstatus_sum_i),
        .mstatus_mxr_i         (mstatus_mxr_i),
        .abort_i               (ptw_abort),
        .resp_valid_o          (ptw_resp_valid),
        .resp_fault_o          (ptw_resp_fault),
        .resp_fault_cause_o    (ptw_resp_fault_cause),
        .resp_tag_o            (ptw_resp_tag),
        .resp_asid_o           (ptw_resp_asid),
        .resp_global_o         (ptw_resp_global),
        .resp_pg_size_o        (ptw_resp_pg_size),
        .resp_is_coalesced_o   (ptw_resp_is_coal),
        .resp_sub_valid_o      (ptw_resp_sub_valid),
        .resp_ppn_o            (ptw_resp_ppn),
        .resp_perm_o           (ptw_resp_perm),
        .resp_coalesced_fill_o (ptw_resp_coal_fill),
        .m_axi_arid_o          (m_axi_arid_o),
        .m_axi_araddr_o        (m_axi_araddr_o),
        .m_axi_arlen_o         (m_axi_arlen_o),
        .m_axi_arsize_o        (m_axi_arsize_o),
        .m_axi_arburst_o       (m_axi_arburst_o),
        .m_axi_arlock_o        (m_axi_arlock_o),
        .m_axi_arcache_o       (m_axi_arcache_o),
        .m_axi_arprot_o        (m_axi_arprot_o),
        .m_axi_arvalid_o       (m_axi_arvalid_o),
        .m_axi_arready_i       (m_axi_arready_i),
        .m_axi_rid_i           (m_axi_rid_i),
        .m_axi_rdata_i         (m_axi_rdata_i),
        .m_axi_rresp_i         (m_axi_rresp_i),
        .m_axi_rlast_i         (m_axi_rlast_i),
        .m_axi_rvalid_i        (m_axi_rvalid_i),
        .m_axi_rready_o        (m_axi_rready_o)
    );

    // ------------------------------------------------------------------------
    // 顶层输出端口连续赋值
    // ------------------------------------------------------------------------
    assign sfence_busy_o          = stlb_sfence_busy;

    assign ifu_resp_valid_o       = ifu_resp_valid_comb;
    assign ifu_resp_pa_o          = ifu_resp_pa_comb;
    assign ifu_resp_fault_o       = ifu_resp_fault_comb;
    assign ifu_resp_fault_cause_o = ifu_resp_cause_comb;
    assign ifu_stall_o            = ifu_stall_comb;

    assign lsu_resp_valid_o       = lsu_resp_valid_comb;
    assign lsu_resp_pa_o          = lsu_resp_pa_comb;
    assign lsu_resp_fault_o       = lsu_resp_fault_comb;
    assign lsu_resp_fault_cause_o = lsu_resp_cause_comb;
    assign lsu_stall_o            = lsu_stall_comb;

    assign perf_itlb_hit_o        = perf_itlb_hit_comb;
    assign perf_itlb_miss_o       = perf_itlb_miss_comb;
    assign perf_dtlb_hit_o        = perf_dtlb_hit_comb;
    assign perf_dtlb_miss_o       = perf_dtlb_miss_comb;
    assign perf_stlb_hit_o        = perf_stlb_hit_comb;
    assign perf_stlb_miss_o       = perf_stlb_miss_comb;
    assign perf_ptw_req_o         = perf_ptw_req_comb;
    assign perf_coalesced_fills_o = perf_coal_fill_comb;

endmodule

`default_nettype wire
