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
// 文件名: mmu_l2_stlb.sv
// 描述  : Sv39 / Sv32 BRAM 映射组相联共享 L2 STLB（默认 64 组 × 4 路 = 256 项）
//         - 主阵列采用统一 True Dual-Port 同步 BRAM (SETS*WAYS × ENTRY_W)，无异步复位
//         - 每拍并行读取/比对 2 路（4 路 2~3 拍完成查表，支持首对命中提前返回）
//         - 统一单写口有效位对数组实现全局 sfence.vma 单拍清零，ASID 冲刷 2 项/拍扫表
//         - 内置紧凑全相联大页/巨页旁路表（默认 4 项），1 拍命中返回
//         - 完整保留同组同标签非连续 4KB 页互斥 sub_valid 共存与回填严格去重语义
// ============================================================================

`default_nettype none
`include "mmu_pkg.svh"

module mmu_l2_stlb #(
    parameter int SETS                  = 64,                       // 组数（须为 2 的幂）
    parameter int WAYS                  = 4,                        // 路数（支持 2 或 4）
    parameter int SUPER_ENTRIES         = 4,                        // 大页/巨页全相联旁路项数
    parameter int ENABLE_TLB_COALESCING = 1,                        // 1: 启用 4 页合并; 0: 退化为标准单页表项
    parameter bit SV32_MODE             = mmu_pkg::MMU_DEFAULT_SV32,// 0: Sv39 (默认); 1: Sv32
    parameter int VA_EFF_W              = SV32_MODE ? 32 : 39,      // 有效虚拟地址位宽
    parameter int TAG_L1_W              = SV32_MODE ? 18 : 25,      // L1 标签位宽 VA[VA_EFF_W-1:14]
    parameter int PPN_W                 = SV32_MODE ? 22 : 44,      // 物理页号位宽
    parameter int ASID_W                = SV32_MODE ? 9  : 8        // ASID 位宽
) (
    input  wire                clk,                     // 系统时钟
    input  wire                rst_n,                   // 低有效异步复位

    // ------------------------------------------------------------------------
    // 同步查表请求端口
    // ------------------------------------------------------------------------
    input  wire                req_valid_i,             // 查表请求有效
    input  wire [VA_EFF_W-1:0] req_va_i,                // 有效虚拟地址
    input  wire [ASID_W-1:0]   satp_asid_i,             // 当前 satp.ASID

    // ------------------------------------------------------------------------
    // 同步查表响应端口（返回完整表项元数据供 L1 TLB 直接回填）
    // ------------------------------------------------------------------------
    output wire                resp_valid_o,            // 响应有效脉冲
    output wire                resp_hit_o,              // L2 STLB 命中标志
    output wire [TAG_L1_W-1:0] resp_tag_o,              // 命中表项 L1 标签 VA[VA_EFF_W-1:14]
    output wire [ASID_W-1:0]   resp_asid_o,             // 命中表项 ASID
    output wire                resp_global_o,           // 命中表项全局标志 G
    output wire [1:0]          resp_pg_size_o,          // 命中表项页大小编码
    output wire                resp_is_coalesced_o,     // 命中表项合并标志
    output wire [3:0]          resp_sub_valid_o,        // 命中表项 4 位子页有效位图
    output wire [PPN_W-1:0]    resp_ppn_o,              // 命中表项物理页号
    output wire [5:0]          resp_perm_o,             // 命中表项 6 位权限 {D, A, U, X, W, R}

    // ------------------------------------------------------------------------
    // 回填端口（来自硬件 PTW）
    // ------------------------------------------------------------------------
    input  wire                refill_valid_i,          // 回填有效
    input  wire [TAG_L1_W-1:0] refill_tag_i,            // L1 标签 VA[VA_EFF_W-1:14]
    input  wire [ASID_W-1:0]   refill_asid_i,           // 回填 ASID
    input  wire                refill_global_i,         // 回填全局标志 G
    input  wire [1:0]          refill_pg_size_i,        // 回填页大小编码
    input  wire                refill_is_coalesced_i,   // 回填合并标志
    input  wire [3:0]          refill_sub_valid_i,      // 回填 4 位子页有效位图
    input  wire [PPN_W-1:0]    refill_ppn_i,            // 回填物理页号
    input  wire [5:0]          refill_perm_i,           // 回填 6 位权限 {D, A, U, X, W, R}

    // ------------------------------------------------------------------------
    // sfence.vma 冲刷端口
    // ------------------------------------------------------------------------
    input  wire                sfence_valid_i,          // 冲刷触发信号
    input  wire                sfence_va_valid_i,       // rs1 != 0
    input  wire [VA_EFF_W-1:0] sfence_va_i,             // 目标虚拟地址
    input  wire                sfence_asid_valid_i,     // rs2 != 0
    input  wire [ASID_W-1:0]   sfence_asid_i,           // 目标 ASID
    output wire                sfence_busy_o            // 顺序扫组冲刷忙标志
);

    localparam int SET_BITS    = $clog2(SETS);
    localparam int WAY_BITS    = (WAYS > 1) ? $clog2(WAYS) : 1;
    localparam int DEPTH       = SETS * WAYS;
    localparam int ADDR_W      = SET_BITS + WAY_BITS;
    localparam int PAIRS       = (WAYS >= 2) ? (WAYS / 2) : 1;
    localparam int PAIR_BITS   = (PAIRS > 1) ? $clog2(PAIRS) : 1;
    localparam int SWEEP_PAIRS = SETS * PAIRS;
    localparam int SWEEP_W     = (SWEEP_PAIRS > 1) ? $clog2(SWEEP_PAIRS) : 1;

    localparam int TAG_BITS    = TAG_L1_W - SET_BITS;
    localparam int SP_TAG_W    = SV32_MODE ? 10 : 18;
    localparam int SP_TAG_LO   = TAG_L1_W - SP_TAG_W;
    localparam int SP_PTR_W    = (SUPER_ENTRIES > 1) ? $clog2(SUPER_ENTRIES) : 1;
    localparam int VPN_W       = VA_EFF_W - 12;

    // BRAM 表项位域偏移定义
    localparam int F_PERM_LO   = 0;
    localparam int F_PPN_LO    = 6;
    localparam int F_SUB_LO    = 6 + PPN_W;
    localparam int F_COAL_BIT  = 10 + PPN_W;
    localparam int F_GLB_BIT   = 11 + PPN_W;
    localparam int F_ASID_LO   = 12 + PPN_W;
    localparam int F_TAG_LO    = 12 + PPN_W + ASID_W;
    localparam int ENTRY_W     = 12 + PPN_W + ASID_W + TAG_BITS;

    localparam logic [PAIR_BITS-1:0] LAST_PAIR  = PAIR_BITS'(PAIRS - 1);
    localparam logic [SWEEP_W-1:0]   LAST_SWEEP = SWEEP_W'(SWEEP_PAIRS - 1);

    // 显式吸收页内偏移低 12 位
    logic [11:0] unused_req_va_lo;
    logic [11:0] unused_sfence_va_lo;
    assign unused_req_va_lo    = req_va_i[11:0];
    assign unused_sfence_va_lo = sfence_va_i[11:0];

    // ------------------------------------------------------------------------
    // 主阵列：统一 True Dual-Port 同步 BRAM（无异步复位，综合为 RAMB18E1/RAMB36E1）
    // ------------------------------------------------------------------------
    logic [ENTRY_W-1:0] stlb_mem [0:DEPTH-1];
    logic [ENTRY_W-1:0] bram_rdata_a_q;
    logic [ENTRY_W-1:0] bram_rdata_b_q;

    logic               bram_we_a;
    logic [ADDR_W-1:0]  bram_addr_a;
    logic [ENTRY_W-1:0] bram_wdata_a;
    logic [ADDR_W-1:0]  bram_addr_b;

    always_ff @(posedge clk) begin
        if (bram_we_a) begin
            stlb_mem[bram_addr_a] <= bram_wdata_a;
        end
        bram_rdata_a_q <= stlb_mem[bram_addr_a];
    end

    always_ff @(posedge clk) begin
        bram_rdata_b_q <= stlb_mem[bram_addr_b];
    end

    // 有效位对数组（每对 2 bit，共 SETS*PAIRS 项；单读单写译码器 + 全局单拍清零）
    logic [SWEEP_PAIRS-1:0][1:0] stlb_vpair_q;
    // PLRU 状态（单读单写译码器）
    logic [SETS-1:0][2:0]        plru_q;

    // ------------------------------------------------------------------------
    // 大页/巨页全相联旁路表（仅 sp_valid_q / sp_repl_ptr_q 异步复位）
    // ------------------------------------------------------------------------
    logic [SUPER_ENTRIES-1:0] sp_valid_q;
    logic [SP_TAG_W-1:0]      sp_tag_q     [SUPER_ENTRIES];
    logic [ASID_W-1:0]        sp_asid_q    [SUPER_ENTRIES];
    logic                     sp_global_q  [SUPER_ENTRIES];
    logic [1:0]               sp_pg_size_q [SUPER_ENTRIES];
    logic [PPN_W-1:0]         sp_ppn_q     [SUPER_ENTRIES];
    logic [5:0]               sp_perm_q    [SUPER_ENTRIES];
    logic [SP_PTR_W-1:0]      sp_repl_ptr_q;

    // ------------------------------------------------------------------------
    // 主状态机与流水控制寄存器
    // ------------------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE          = 3'd0,
        ST_LOOKUP        = 3'd1,
        ST_REFILL_SCAN   = 3'd2,
        ST_REFILL_WRITE  = 3'd3,
        ST_SF_VA_SCAN    = 3'd4,
        ST_SF_ASID_SWEEP = 3'd5,
        ST_WB_SECOND     = 3'd6
    } stlb_state_t;

    stlb_state_t          state_q;
    stlb_state_t          wb2_ret_state_q;
    logic                 sfence_busy_q;
    logic                 scan_rd_valid_q;
    logic [PAIR_BITS-1:0] scan_pair_q;
    logic [1:0]           rd_vpair_q;

    // 查表工作寄存器
    logic [SET_BITS-1:0] lk_set_q;
    logic [TAG_BITS-1:0] lk_tag_q;
    logic [1:0]          lk_sub_q;
    logic [ASID_W-1:0]   lk_asid_q;

    // 回填期间到达查表请求的 1 项挂起缓冲
    logic                pend_req_valid_q;
    logic [VPN_W-1:0]    pend_req_vpn_q;
    logic [ASID_W-1:0]   pend_req_asid_q;

    // 回填工作寄存器
    logic [SET_BITS-1:0] rf_set_q;
    logic [TAG_BITS-1:0] rf_tag_hi_q;
    logic [ASID_W-1:0]   rf_asid_q;
    logic                rf_global_q;
    logic                rf_coal_q;
    logic [3:0]          rf_sub_q;
    logic [PPN_W-1:0]    rf_ppn_q;
    logic [5:0]          rf_perm_q;
    logic                rf_found_free_q;
    logic [WAY_BITS-1:0] rf_free_way_q;

    // sfence.vma 工作寄存器
    logic [SET_BITS-1:0] sf_va_set_q;
    logic [TAG_BITS-1:0] sf_va_tag_q;
    logic [1:0]          sf_va_sub_q;
    logic                sf_va_asid_en_q;
    logic [ASID_W-1:0]   sf_asid_q;
    logic [SWEEP_W-1:0]  sweep_pair_q;
    logic [SWEEP_W-1:0]  sweep_eval_pair_q;
    logic                sweep_eval_valid_q;

    // 双路同时部分写回时的第二路地址（数据由 Port B 重读，省去 83-bit 寄存器）
    logic [ADDR_W-1:0]   wb2_addr_q;

    // 同步查表响应输出寄存器
    logic                resp_valid_q;
    logic                resp_hit_q;
    logic [TAG_L1_W-1:0] resp_tag_q;
    logic [ASID_W-1:0]   resp_asid_q;
    logic                resp_global_q;
    logic [1:0]          resp_pg_size_q;
    logic                resp_is_coalesced_q;
    logic [3:0]          resp_sub_valid_q;
    logic [PPN_W-1:0]    resp_ppn_q;
    logic [5:0]          resp_perm_q;

    // ------------------------------------------------------------------------
    // PLRU 与路号辅助函数（适配 2 路与 4 路）
    // ------------------------------------------------------------------------
    function automatic logic [WAY_BITS-1:0] plru_pick_victim(input logic [2:0] p);
        if (WAYS == 2) begin
            return WAY_BITS'(p[0]);
        end else begin
            if (p[0] == 1'b0) begin
                return (p[1] == 1'b0) ? WAY_BITS'(0) : WAY_BITS'(1);
            end else begin
                return (p[2] == 1'b0) ? WAY_BITS'(2) : WAY_BITS'(3);
            end
        end
    endfunction

    function automatic logic [2:0] plru_update_mru(input logic [2:0] p, input logic [WAY_BITS-1:0] way);
        logic [2:0] next_p;
        next_p = p;
        if (WAYS == 2) begin
            next_p[0] = ~way[0];
        end else begin
            case (way)
                WAY_BITS'(0): begin next_p[0] = 1'b1; next_p[1] = 1'b1; end
                WAY_BITS'(1): begin next_p[0] = 1'b1; next_p[1] = 1'b0; end
                WAY_BITS'(2): begin next_p[0] = 1'b0; next_p[2] = 1'b1; end
                WAY_BITS'(3): begin next_p[0] = 1'b0; next_p[2] = 1'b0; end
                default:      next_p = p;
            endcase
        end
        return next_p;
    endfunction

    function automatic logic [WAY_BITS-1:0] pair_way_a(input logic [PAIR_BITS-1:0] p);
        if (WAYS == 2) begin
            return WAY_BITS'(0);
        end else begin
            return WAY_BITS'({p[0], 1'b0});
        end
    endfunction

    function automatic logic [WAY_BITS-1:0] pair_way_b(input logic [PAIR_BITS-1:0] p);
        if (WAYS == 2) begin
            return WAY_BITS'(1);
        end else begin
            return WAY_BITS'({p[0], 1'b1});
        end
    endfunction

    function automatic logic [SWEEP_W-1:0] make_pair_idx(
        input logic [SET_BITS-1:0]  s,
        input logic [PAIR_BITS-1:0] p
    );
        if (WAYS == 2) begin
            return SWEEP_W'(s);
        end else begin
            return SWEEP_W'({s, p[0]});
        end
    endfunction

    // ------------------------------------------------------------------------
    // 当前激活查表源选择（优先新到达请求，其次挂起缓冲请求）
    // ------------------------------------------------------------------------
    logic                eff_req_valid;
    logic [VPN_W-1:0]    eff_req_vpn;
    logic [ASID_W-1:0]   eff_req_asid;
    logic [SET_BITS-1:0] eff_req_set;
    logic [TAG_BITS-1:0] eff_req_tag;
    logic [1:0]          eff_req_sub;

    assign eff_req_valid = (state_q == ST_IDLE) && !sfence_valid_i && (req_valid_i || pend_req_valid_q);
    assign eff_req_vpn   = req_valid_i ? req_va_i[VA_EFF_W-1:12] : pend_req_vpn_q;
    assign eff_req_asid  = req_valid_i ? satp_asid_i             : pend_req_asid_q;
    assign eff_req_sub   = eff_req_vpn[1:0];
    assign eff_req_set   = eff_req_vpn[2 + SET_BITS - 1 : 2];
    assign eff_req_tag   = eff_req_vpn[VPN_W - 1 : 2 + SET_BITS];

    // 回填输入解包
    logic [SET_BITS-1:0] refill_set;
    logic [TAG_BITS-1:0] refill_tag_hi;
    logic                eff_refill_coalesced;
    logic [3:0]          eff_refill_sub_valid;

    assign refill_set           = refill_tag_i[SET_BITS-1:0];
    assign refill_tag_hi        = refill_tag_i[TAG_L1_W-1:SET_BITS];
    assign eff_refill_coalesced = (ENABLE_TLB_COALESCING != 0) ? refill_is_coalesced_i : 1'b0;
    assign eff_refill_sub_valid = (refill_pg_size_i == mmu_pkg::PG_4K) ? refill_sub_valid_i : 4'b1111;

    // ------------------------------------------------------------------------
    // 大页/巨页旁路表：查表比对 + 共享维护比较器（sfence / refill 互斥）
    // ------------------------------------------------------------------------
    logic [SUPER_ENTRIES-1:0] sp_hit;
    logic                     comb_sp_hit;
    logic [SP_TAG_W-1:0]      sp_tag_or;
    logic [ASID_W-1:0]        sp_asid_or;
    logic                     sp_global_or;
    logic [1:0]               sp_pg_size_or;
    logic [PPN_W-1:0]         sp_ppn_or;
    logic [5:0]               sp_perm_or;

    logic [SUPER_ENTRIES-1:0] sp_maint_kill;
    logic                     sp_found_free;
    logic [SP_PTR_W-1:0]      sp_victim_idx;

    logic [SP_TAG_W-1:0]      sp_maint_tag;
    logic [ASID_W-1:0]        sp_maint_asid;

    assign sp_maint_tag  = sfence_valid_i ? sfence_va_i[VA_EFF_W-1 : 14 + SP_TAG_LO] :
                                            refill_tag_i[TAG_L1_W-1 : SP_TAG_LO];
    assign sp_maint_asid = sfence_valid_i ? sfence_asid_i : refill_asid_i;

    generate
        if (SV32_MODE) begin : g_sp_sv32
            always_comb begin
                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                    logic asid_ok;
                    logic tag_ok;
                    asid_ok   = sp_global_q[s] || (sp_asid_q[s] == eff_req_asid);
                    tag_ok    = (sp_tag_q[s] == eff_req_vpn[19:10]);
                    sp_hit[s] = sp_valid_q[s] && asid_ok && tag_ok;

                    sp_maint_kill[s] = 1'b0;
                    if (sp_valid_q[s]) begin
                        if (sfence_valid_i) begin
                            if (!sfence_va_valid_i && !sfence_asid_valid_i) begin
                                sp_maint_kill[s] = 1'b1;
                            end else if (!sfence_va_valid_i && sfence_asid_valid_i) begin
                                sp_maint_kill[s] = !sp_global_q[s] && (sp_asid_q[s] == sp_maint_asid);
                            end else begin
                                sp_maint_kill[s] = ((!sfence_asid_valid_i) ||
                                                    (!sp_global_q[s] && (sp_asid_q[s] == sp_maint_asid))) &&
                                                   (sp_tag_q[s] == sp_maint_tag);
                            end
                        end else if (refill_valid_i && (refill_pg_size_i != mmu_pkg::PG_4K)) begin
                            sp_maint_kill[s] = (sp_global_q[s] || refill_global_i || (sp_asid_q[s] == sp_maint_asid)) &&
                                               (sp_tag_q[s] == sp_maint_tag);
                        end
                    end
                end
            end
        end else begin : g_sp_sv39
            always_comb begin
                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                    logic asid_ok;
                    logic hi_ok;
                    logic lo_ok;
                    logic m_hi_eq;
                    logic m_lo_eq;
                    logic m_asid_eq;

                    asid_ok   = sp_global_q[s] || (sp_asid_q[s] == eff_req_asid);
                    hi_ok     = (sp_tag_q[s][17:9] == eff_req_vpn[26:18]);
                    lo_ok     = (sp_pg_size_q[s] == mmu_pkg::PG_1G) || (sp_tag_q[s][8:0] == eff_req_vpn[17:9]);
                    sp_hit[s] = sp_valid_q[s] && asid_ok && hi_ok && lo_ok;

                    m_hi_eq          = (sp_tag_q[s][17:9] == sp_maint_tag[17:9]);
                    m_lo_eq          = (sp_tag_q[s][8:0]  == sp_maint_tag[8:0]);
                    m_asid_eq        = (sp_asid_q[s] == sp_maint_asid);
                    sp_maint_kill[s] = 1'b0;

                    if (sp_valid_q[s]) begin
                        if (sfence_valid_i) begin
                            if (!sfence_va_valid_i && !sfence_asid_valid_i) begin
                                sp_maint_kill[s] = 1'b1;
                            end else if (!sfence_va_valid_i && sfence_asid_valid_i) begin
                                sp_maint_kill[s] = !sp_global_q[s] && m_asid_eq;
                            end else begin
                                sp_maint_kill[s] = ((!sfence_asid_valid_i) || (!sp_global_q[s] && m_asid_eq)) &&
                                                   m_hi_eq && ((sp_pg_size_q[s] == mmu_pkg::PG_1G) || m_lo_eq);
                            end
                        end else if (refill_valid_i && (refill_pg_size_i != mmu_pkg::PG_4K)) begin
                            sp_maint_kill[s] = (sp_global_q[s] || refill_global_i || m_asid_eq) &&
                                               m_hi_eq &&
                                               ((sp_pg_size_q[s] == mmu_pkg::PG_1G) ||
                                                (refill_pg_size_i == mmu_pkg::PG_1G) || m_lo_eq);
                        end
                    end
                end
            end
        end
    endgenerate

    always_comb begin
        comb_sp_hit   = |sp_hit;
        sp_tag_or     = '0;
        sp_asid_or    = '0;
        sp_global_or  = 1'b0;
        sp_pg_size_or = 2'd0;
        sp_ppn_or     = '0;
        sp_perm_or    = 6'd0;
        for (int s = 0; s < SUPER_ENTRIES; s++) begin
            if (sp_hit[s]) begin
                sp_tag_or     = sp_tag_or     | sp_tag_q[s];
                sp_asid_or    = sp_asid_or    | sp_asid_q[s];
                sp_global_or  = sp_global_or  | sp_global_q[s];
                sp_pg_size_or = sp_pg_size_or | sp_pg_size_q[s];
                sp_ppn_or     = sp_ppn_or     | sp_ppn_q[s];
                sp_perm_or    = sp_perm_or    | sp_perm_q[s];
            end
        end

        sp_found_free = 1'b0;
        sp_victim_idx = sp_repl_ptr_q;
        for (int s = SUPER_ENTRIES - 1; s >= 0; s--) begin
            if (!sp_valid_q[s]) begin
                sp_found_free = 1'b1;
                sp_victim_idx = SP_PTR_W'(s);
            end
        end
    end

    // ------------------------------------------------------------------------
    // BRAM 双路读出字段解包与共享双路比较器
    // ------------------------------------------------------------------------
    logic                rd_valid_a, rd_valid_b;
    logic [TAG_BITS-1:0] a_tag,  b_tag;
    logic [ASID_W-1:0]   a_asid, b_asid;
    logic                a_glb,  b_glb;
    logic                a_coal, b_coal;
    logic [3:0]          a_sub,  b_sub;
    logic [PPN_W-1:0]    a_ppn,  b_ppn;
    logic [5:0]          a_perm, b_perm;

    assign rd_valid_a = rd_vpair_q[0];
    assign rd_valid_b = rd_vpair_q[1];

    assign a_tag  = bram_rdata_a_q[F_TAG_LO  +: TAG_BITS];
    assign a_asid = bram_rdata_a_q[F_ASID_LO +: ASID_W];
    assign a_glb  = bram_rdata_a_q[F_GLB_BIT];
    assign a_coal = bram_rdata_a_q[F_COAL_BIT];
    assign a_sub  = bram_rdata_a_q[F_SUB_LO  +: 4];
    assign a_ppn  = bram_rdata_a_q[F_PPN_LO  +: PPN_W];
    assign a_perm = bram_rdata_a_q[F_PERM_LO +: 6];

    assign b_tag  = bram_rdata_b_q[F_TAG_LO  +: TAG_BITS];
    assign b_asid = bram_rdata_b_q[F_ASID_LO +: ASID_W];
    assign b_glb  = bram_rdata_b_q[F_GLB_BIT];
    assign b_coal = bram_rdata_b_q[F_COAL_BIT];
    assign b_sub  = bram_rdata_b_q[F_SUB_LO  +: 4];
    assign b_ppn  = bram_rdata_b_q[F_PPN_LO  +: PPN_W];
    assign b_perm = bram_rdata_b_q[F_PERM_LO +: 6];

    logic [TAG_BITS-1:0] cmp_tag;
    logic [ASID_W-1:0]   cmp_asid;
    logic                a_tag_eq,  b_tag_eq;
    logic                a_asid_eq, b_asid_eq;

    assign cmp_tag  = (state_q == ST_LOOKUP)      ? lk_tag_q    :
                      (state_q == ST_REFILL_SCAN) ? rf_tag_hi_q : sf_va_tag_q;
    assign cmp_asid = (state_q == ST_LOOKUP)      ? lk_asid_q   :
                      (state_q == ST_REFILL_SCAN) ? rf_asid_q   : sf_asid_q;

    assign a_tag_eq  = (a_tag  == cmp_tag);
    assign b_tag_eq  = (b_tag  == cmp_tag);
    assign a_asid_eq = (a_asid == cmp_asid);
    assign b_asid_eq = (b_asid == cmp_asid);

    logic lk_hit_a, lk_hit_b;
    assign lk_hit_a = rd_valid_a && a_sub[lk_sub_q] && (a_glb || a_asid_eq) && a_tag_eq;
    assign lk_hit_b = rd_valid_b && b_sub[lk_sub_q] && (b_glb || b_asid_eq) && b_tag_eq;

    // 回填去重与 VA 冲刷统一子页掩码计算
    logic [3:0]         clear_sub_mask;
    logic               ov_a, ov_b;
    logic [3:0]         rem_sub_a, rem_sub_b;
    logic               kill_a, kill_b;
    logic               upd_a, upd_b;
    logic [ENTRY_W-1:0] upd_entry_a, upd_entry_b;

    assign clear_sub_mask = ((state_q == ST_REFILL_SCAN) ||
                             ((state_q == ST_WB_SECOND) && (wb2_ret_state_q != ST_IDLE) && (wb2_ret_state_q != ST_SF_VA_SCAN))) ?
                            rf_sub_q : (4'b0001 << sf_va_sub_q);

    always_comb begin
        logic asid_ov_a, asid_ov_b;
        if (state_q == ST_REFILL_SCAN) begin
            asid_ov_a = a_glb || rf_global_q || a_asid_eq;
            asid_ov_b = b_glb || rf_global_q || b_asid_eq;
        end else begin
            asid_ov_a = (!sf_va_asid_en_q) || (!a_glb && a_asid_eq);
            asid_ov_b = (!sf_va_asid_en_q) || (!b_glb && b_asid_eq);
        end

        ov_a      = rd_valid_a && asid_ov_a && a_tag_eq;
        ov_b      = rd_valid_b && asid_ov_b && b_tag_eq;
        rem_sub_a = a_sub & (~clear_sub_mask);
        rem_sub_b = b_sub & (~clear_sub_mask);

        kill_a    = ov_a && (rem_sub_a == 4'b0000);
        kill_b    = ov_b && (rem_sub_b == 4'b0000);
        upd_a     = ov_a && (rem_sub_a != 4'b0000) && (rem_sub_a != a_sub);
        upd_b     = ov_b && (rem_sub_b != 4'b0000) && (rem_sub_b != b_sub);

        upd_entry_a = {a_tag, a_asid, a_glb, a_coal, rem_sub_a, a_ppn, a_perm};
        upd_entry_b = {b_tag, b_asid, b_glb, b_coal, rem_sub_b, b_ppn, b_perm};
    end

    // 当前对路号、地址、统一 PLRU 读写与统一有效位对写口
    logic [WAY_BITS-1:0] cur_way_a, cur_way_b;
    logic [SET_BITS-1:0] active_set;
    logic [SWEEP_W-1:0]  cur_pair_idx;
    logic [ADDR_W-1:0]   cur_idx_a, cur_idx_b;
    logic [SET_BITS-1:0] plru_rw_set;
    logic [2:0]          plru_cur_val;
    logic [WAY_BITS-1:0] rf_victim_way;
    logic [WAY_BITS-1:0] plru_upd_way;
    logic                plru_we;
    logic [ENTRY_W-1:0]  rf_new_entry;

    assign cur_way_a     = pair_way_a(scan_pair_q);
    assign cur_way_b     = pair_way_b(scan_pair_q);
    assign active_set    = (state_q == ST_LOOKUP)      ? lk_set_q :
                           (state_q == ST_REFILL_SCAN) ? rf_set_q : sf_va_set_q;
    assign cur_pair_idx  = make_pair_idx(active_set, scan_pair_q);
    assign cur_idx_a     = {cur_pair_idx, 1'b0};
    assign cur_idx_b     = {cur_pair_idx, 1'b1};

    assign plru_rw_set   = (state_q == ST_LOOKUP) ? lk_set_q : rf_set_q;
    assign plru_cur_val  = plru_q[plru_rw_set];
    assign rf_victim_way = rf_found_free_q ? rf_free_way_q : plru_pick_victim(plru_cur_val);
    assign plru_upd_way  = (state_q == ST_LOOKUP) ? (lk_hit_a ? cur_way_a : cur_way_b) : rf_victim_way;
    assign plru_we       = !sfence_valid_i &&
                           (((state_q == ST_LOOKUP) && (lk_hit_a || lk_hit_b)) ||
                            (state_q == ST_REFILL_WRITE));
    assign rf_new_entry  = {rf_tag_hi_q, rf_asid_q, rf_global_q, rf_coal_q, rf_sub_q, rf_ppn_q, rf_perm_q};

    // 统一单写口有效位对控制（消除多写口 256-bit 译码器开销）
    logic               vpair_clear_all;
    logic [SWEEP_W-1:0] vpair_wr_idx;
    logic [1:0]         vpair_wr_en;
    logic [1:0]         vpair_wr_val;

    always_comb begin
        vpair_clear_all = sfence_valid_i && !sfence_va_valid_i && !sfence_asid_valid_i;
        vpair_wr_idx    = cur_pair_idx;
        vpair_wr_en     = 2'b00;
        vpair_wr_val    = 2'b00;

        if (!sfence_valid_i) begin
            case (state_q)
                ST_REFILL_SCAN,
                ST_SF_VA_SCAN: begin
                    if (scan_rd_valid_q) begin
                        vpair_wr_idx = cur_pair_idx;
                        vpair_wr_en  = {kill_b, kill_a};
                        vpair_wr_val = 2'b00;
                    end
                end

                ST_REFILL_WRITE: begin
                    vpair_wr_idx = (WAYS == 2) ? SWEEP_W'(rf_set_q) : SWEEP_W'({rf_set_q, rf_victim_way[WAY_BITS-1]});
                    vpair_wr_en  = rf_victim_way[0] ? 2'b10 : 2'b01;
                    vpair_wr_val = 2'b11;
                end

                ST_SF_ASID_SWEEP: begin
                    if (sweep_eval_valid_q) begin
                        vpair_wr_idx = sweep_eval_pair_q;
                        vpair_wr_en  = {
                            (rd_valid_b && !b_glb && b_asid_eq),
                            (rd_valid_a && !a_glb && a_asid_eq)
                        };
                        vpair_wr_val = 2'b00;
                    end
                end

                default: begin
                    vpair_wr_en = 2'b00;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // BRAM 端口地址与写使能组合调度（同步给出下一拍读出的有效位对索引）
    // ------------------------------------------------------------------------
    logic [SWEEP_W-1:0] next_rd_pair;

    always_comb begin
        logic [SET_BITS-1:0]  sf_s0;
        logic [PAIR_BITS-1:0] nxt_p;
        sf_s0        = sfence_va_i[14 + SET_BITS - 1 : 14];
        nxt_p        = scan_pair_q + PAIR_BITS'(1);
        bram_we_a    = 1'b0;
        bram_addr_a  = '0;
        bram_wdata_a = '0;
        bram_addr_b  = '0;
        next_rd_pair = '0;

        if (sfence_valid_i) begin
            if (sfence_va_valid_i) begin
                next_rd_pair = make_pair_idx(sf_s0, '0);
                bram_addr_a  = {next_rd_pair, 1'b0};
                bram_addr_b  = {next_rd_pair, 1'b1};
            end else if (sfence_asid_valid_i) begin
                next_rd_pair = '0;
                bram_addr_a  = {SWEEP_W'(0), 1'b0};
                bram_addr_b  = {SWEEP_W'(0), 1'b1};
            end
        end else begin
            case (state_q)
                ST_IDLE: begin
                    if (eff_req_valid && !comb_sp_hit) begin
                        next_rd_pair = make_pair_idx(eff_req_set, '0);
                        bram_addr_a  = {next_rd_pair, 1'b0};
                        bram_addr_b  = {next_rd_pair, 1'b1};
                    end else if (refill_valid_i && (refill_pg_size_i == mmu_pkg::PG_4K)) begin
                        next_rd_pair = make_pair_idx(refill_set, '0);
                        bram_addr_a  = {next_rd_pair, 1'b0};
                        bram_addr_b  = {next_rd_pair, 1'b1};
                    end
                end

                ST_LOOKUP: begin
                    if (scan_pair_q != LAST_PAIR) begin
                        next_rd_pair = make_pair_idx(lk_set_q, nxt_p);
                        bram_addr_a  = {next_rd_pair, 1'b0};
                        bram_addr_b  = {next_rd_pair, 1'b1};
                    end
                end

                ST_REFILL_SCAN,
                ST_SF_VA_SCAN: begin
                    if (!scan_rd_valid_q) begin
                        next_rd_pair = cur_pair_idx;
                        bram_addr_a  = {next_rd_pair, 1'b0};
                        bram_addr_b  = {next_rd_pair, 1'b1};
                    end else if (upd_a) begin
                        bram_we_a    = 1'b1;
                        bram_addr_a  = cur_idx_a;
                        bram_wdata_a = upd_entry_a;
                        // 若 B 也需部分更新，Port B 重读 cur_idx_b 供下拍 ST_WB_SECOND 写回
                        bram_addr_b  = cur_idx_b;
                    end else if (upd_b) begin
                        bram_we_a    = 1'b1;
                        bram_addr_a  = cur_idx_b;
                        bram_wdata_a = upd_entry_b;
                    end else if (scan_pair_q != LAST_PAIR) begin
                        next_rd_pair = make_pair_idx(active_set, nxt_p);
                        bram_addr_a  = {next_rd_pair, 1'b0};
                        bram_addr_b  = {next_rd_pair, 1'b1};
                    end
                end

                ST_WB_SECOND: begin
                    bram_we_a    = 1'b1;
                    bram_addr_a  = wb2_addr_q;
                    bram_wdata_a = upd_entry_b;
                end

                ST_REFILL_WRITE: begin
                    bram_we_a    = 1'b1;
                    bram_addr_a  = {rf_set_q, rf_victim_way};
                    bram_wdata_a = rf_new_entry;
                end

                ST_SF_ASID_SWEEP: begin
                    next_rd_pair = sweep_pair_q;
                    bram_addr_a  = {sweep_pair_q, 1'b0};
                    bram_addr_b  = {sweep_pair_q, 1'b1};
                end

                default: begin
                    bram_we_a = 1'b0;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // 时序控制逻辑（带异步复位）
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q             <= ST_IDLE;
            wb2_ret_state_q     <= ST_IDLE;
            sfence_busy_q       <= 1'b0;
            scan_rd_valid_q     <= 1'b0;
            scan_pair_q         <= '0;
            rd_vpair_q          <= 2'b00;
            pend_req_valid_q    <= 1'b0;
            rf_found_free_q     <= 1'b0;
            rf_free_way_q       <= '0;
            sweep_pair_q        <= '0;
            sweep_eval_pair_q   <= '0;
            sweep_eval_valid_q  <= 1'b0;
            resp_valid_q        <= 1'b0;
            resp_hit_q          <= 1'b0;
            sp_valid_q          <= '0;
            sp_repl_ptr_q       <= '0;
            stlb_vpair_q        <= '0;
            plru_q              <= '0;
        end else begin
            resp_valid_q <= 1'b0;

            // 统一单写口更新有效位对数组
            if (vpair_clear_all) begin
                stlb_vpair_q <= '0;
            end else begin
                if (vpair_wr_en[0]) begin
                    stlb_vpair_q[vpair_wr_idx][0] <= vpair_wr_val[0];
                end
                if (vpair_wr_en[1]) begin
                    stlb_vpair_q[vpair_wr_idx][1] <= vpair_wr_val[1];
                end
            end

            // 统一单写口更新 PLRU
            if (plru_we) begin
                plru_q[plru_rw_set] <= plru_update_mru(plru_cur_val, plru_upd_way);
            end

            // 回填期间若到达新的查表请求，暂存到 1 项挂起缓冲
            if (req_valid_i && !sfence_valid_i && (state_q != ST_IDLE)) begin
                pend_req_valid_q <= 1'b1;
            end

            // 1. sfence.vma 最高优先级
            if (sfence_valid_i) begin
                pend_req_valid_q   <= 1'b0;
                sweep_eval_valid_q <= 1'b0;

                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                    if (sp_maint_kill[s]) begin
                        sp_valid_q[s] <= 1'b0;
                    end
                end

                if (!sfence_va_valid_i && !sfence_asid_valid_i) begin
                    state_q       <= ST_IDLE;
                    sfence_busy_q <= 1'b0;
                end else if (sfence_va_valid_i) begin
                    state_q         <= ST_SF_VA_SCAN;
                    sfence_busy_q   <= 1'b1;
                    scan_pair_q     <= '0;
                    scan_rd_valid_q <= 1'b1;
                    rd_vpair_q      <= stlb_vpair_q[next_rd_pair];
                end else begin
                    state_q            <= ST_SF_ASID_SWEEP;
                    sfence_busy_q      <= 1'b1;
                    sweep_eval_pair_q  <= '0;
                    sweep_eval_valid_q <= 1'b1;
                    rd_vpair_q         <= stlb_vpair_q[next_rd_pair];
                    sweep_pair_q       <= SWEEP_W'(1);
                end
            end else begin
                case (state_q)
                    ST_IDLE: begin
                        if (eff_req_valid) begin
                            if (!req_valid_i) begin
                                pend_req_valid_q <= 1'b0;
                            end
                            if (comb_sp_hit) begin
                                resp_valid_q <= 1'b1;
                                resp_hit_q   <= 1'b1;
                            end else begin
                                state_q         <= ST_LOOKUP;
                                scan_pair_q     <= '0;
                                scan_rd_valid_q <= 1'b1;
                                rd_vpair_q      <= stlb_vpair_q[next_rd_pair];
                            end
                        end else if (refill_valid_i) begin
                            if (refill_pg_size_i == mmu_pkg::PG_4K) begin
                                state_q         <= ST_REFILL_SCAN;
                                scan_pair_q     <= '0;
                                scan_rd_valid_q <= 1'b1;
                                rf_found_free_q <= 1'b0;
                                rf_free_way_q   <= '0;
                                rd_vpair_q      <= stlb_vpair_q[next_rd_pair];
                            end else begin
                                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                                    if (sp_maint_kill[s]) begin
                                        sp_valid_q[s] <= 1'b0;
                                    end
                                end
                                sp_valid_q[sp_victim_idx] <= 1'b1;
                                if (!sp_found_free) begin
                                    if (sp_repl_ptr_q == SP_PTR_W'(SUPER_ENTRIES - 1)) begin
                                        sp_repl_ptr_q <= '0;
                                    end else begin
                                        sp_repl_ptr_q <= sp_repl_ptr_q + SP_PTR_W'(1);
                                    end
                                end
                            end
                        end
                    end

                    ST_LOOKUP: begin
                        if (lk_hit_a || lk_hit_b) begin
                            resp_valid_q <= 1'b1;
                            resp_hit_q   <= 1'b1;
                            state_q      <= ST_IDLE;
                        end else if (scan_pair_q == LAST_PAIR) begin
                            resp_valid_q <= 1'b1;
                            resp_hit_q   <= 1'b0;
                            state_q      <= ST_IDLE;
                        end else begin
                            scan_pair_q <= scan_pair_q + PAIR_BITS'(1);
                            rd_vpair_q  <= stlb_vpair_q[next_rd_pair];
                        end
                    end

                    ST_REFILL_SCAN: begin
                        if (!scan_rd_valid_q) begin
                            scan_rd_valid_q <= 1'b1;
                            rd_vpair_q      <= stlb_vpair_q[next_rd_pair];
                        end else begin
                            if (!rf_found_free_q) begin
                                if (!rd_valid_a || kill_a) begin
                                    rf_found_free_q <= 1'b1;
                                    rf_free_way_q   <= cur_way_a;
                                end else if (!rd_valid_b || kill_b) begin
                                    rf_found_free_q <= 1'b1;
                                    rf_free_way_q   <= cur_way_b;
                                end
                            end

                            if (upd_a && upd_b) begin
                                state_q         <= ST_WB_SECOND;
                                wb2_ret_state_q <= (scan_pair_q == LAST_PAIR) ? ST_REFILL_WRITE : ST_REFILL_SCAN;
                                scan_pair_q     <= scan_pair_q + PAIR_BITS'(1);
                                scan_rd_valid_q <= 1'b0;
                            end else if (upd_a || upd_b) begin
                                if (scan_pair_q == LAST_PAIR) begin
                                    state_q <= ST_REFILL_WRITE;
                                end else begin
                                    scan_pair_q     <= scan_pair_q + PAIR_BITS'(1);
                                    scan_rd_valid_q <= 1'b0;
                                end
                            end else begin
                                if (scan_pair_q == LAST_PAIR) begin
                                    state_q <= ST_REFILL_WRITE;
                                end else begin
                                    scan_pair_q <= scan_pair_q + PAIR_BITS'(1);
                                    rd_vpair_q  <= stlb_vpair_q[next_rd_pair];
                                end
                            end
                        end
                    end

                    ST_REFILL_WRITE: begin
                        state_q <= ST_IDLE;
                    end

                    ST_SF_VA_SCAN: begin
                        if (!scan_rd_valid_q) begin
                            scan_rd_valid_q <= 1'b1;
                            rd_vpair_q      <= stlb_vpair_q[next_rd_pair];
                        end else begin
                            if (upd_a && upd_b) begin
                                state_q         <= ST_WB_SECOND;
                                wb2_ret_state_q <= (scan_pair_q == LAST_PAIR) ? ST_IDLE : ST_SF_VA_SCAN;
                                scan_pair_q     <= scan_pair_q + PAIR_BITS'(1);
                                scan_rd_valid_q <= 1'b0;
                            end else if (upd_a || upd_b) begin
                                if (scan_pair_q == LAST_PAIR) begin
                                    state_q       <= ST_IDLE;
                                    sfence_busy_q <= 1'b0;
                                end else begin
                                    scan_pair_q     <= scan_pair_q + PAIR_BITS'(1);
                                    scan_rd_valid_q <= 1'b0;
                                end
                            end else begin
                                if (scan_pair_q == LAST_PAIR) begin
                                    state_q       <= ST_IDLE;
                                    sfence_busy_q <= 1'b0;
                                end else begin
                                    scan_pair_q <= scan_pair_q + PAIR_BITS'(1);
                                    rd_vpair_q  <= stlb_vpair_q[next_rd_pair];
                                end
                            end
                        end
                    end

                    ST_WB_SECOND: begin
                        state_q <= wb2_ret_state_q;
                        if (wb2_ret_state_q == ST_IDLE) begin
                            sfence_busy_q <= 1'b0;
                        end
                    end

                    ST_SF_ASID_SWEEP: begin
                        if (sweep_eval_valid_q && (sweep_eval_pair_q == LAST_SWEEP)) begin
                            sweep_eval_valid_q <= 1'b0;
                            state_q            <= ST_IDLE;
                            sfence_busy_q      <= 1'b0;
                        end else begin
                            sweep_eval_pair_q  <= sweep_pair_q;
                            sweep_eval_valid_q <= 1'b1;
                            rd_vpair_q         <= stlb_vpair_q[next_rd_pair];
                            if (sweep_pair_q != LAST_SWEEP) begin
                                sweep_pair_q <= sweep_pair_q + SWEEP_W'(1);
                            end
                        end
                    end

                    default: begin
                        state_q       <= ST_IDLE;
                        sfence_busy_q <= 1'b0;
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------------------
    // 时序数据通路寄存器（无异步复位，降低复位树开销）
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (req_valid_i && !sfence_valid_i && (state_q != ST_IDLE)) begin
            pend_req_vpn_q  <= req_va_i[VA_EFF_W-1:12];
            pend_req_asid_q <= satp_asid_i;
        end

        if (sfence_valid_i) begin
            sf_va_set_q     <= sfence_va_i[14 + SET_BITS - 1 : 14];
            sf_va_tag_q     <= sfence_va_i[VA_EFF_W - 1 : 14 + SET_BITS];
            sf_va_sub_q     <= sfence_va_i[13:12];
            sf_va_asid_en_q <= sfence_asid_valid_i;
            sf_asid_q       <= sfence_asid_i;
        end else begin
            case (state_q)
                ST_IDLE: begin
                    if (eff_req_valid) begin
                        if (comb_sp_hit) begin
                            resp_tag_q          <= {sp_tag_or, {SP_TAG_LO{1'b0}}};
                            resp_asid_q         <= sp_asid_or;
                            resp_global_q       <= sp_global_or;
                            resp_pg_size_q      <= sp_pg_size_or;
                            resp_is_coalesced_q <= 1'b0;
                            resp_sub_valid_q    <= 4'b1111;
                            resp_ppn_q          <= sp_ppn_or;
                            resp_perm_q         <= sp_perm_or;
                        end else begin
                            lk_set_q  <= eff_req_set;
                            lk_tag_q  <= eff_req_tag;
                            lk_sub_q  <= eff_req_sub;
                            lk_asid_q <= eff_req_asid;
                        end
                    end else if (refill_valid_i) begin
                        if (refill_pg_size_i == mmu_pkg::PG_4K) begin
                            rf_set_q    <= refill_set;
                            rf_tag_hi_q <= refill_tag_hi;
                            rf_asid_q   <= refill_asid_i;
                            rf_global_q <= refill_global_i;
                            rf_coal_q   <= eff_refill_coalesced;
                            rf_sub_q    <= eff_refill_sub_valid;
                            rf_ppn_q    <= refill_ppn_i;
                            rf_perm_q   <= refill_perm_i;
                        end else begin
                            sp_tag_q[sp_victim_idx]     <= refill_tag_i[TAG_L1_W-1:SP_TAG_LO];
                            sp_asid_q[sp_victim_idx]    <= refill_asid_i;
                            sp_global_q[sp_victim_idx]  <= refill_global_i;
                            sp_pg_size_q[sp_victim_idx] <= refill_pg_size_i;
                            sp_ppn_q[sp_victim_idx]     <= refill_ppn_i;
                            sp_perm_q[sp_victim_idx]    <= refill_perm_i;
                        end
                    end
                end

                ST_LOOKUP: begin
                    if (lk_hit_a) begin
                        resp_tag_q          <= {a_tag, lk_set_q};
                        resp_asid_q         <= a_asid;
                        resp_global_q       <= a_glb;
                        resp_pg_size_q      <= mmu_pkg::PG_4K;
                        resp_is_coalesced_q <= a_coal;
                        resp_sub_valid_q    <= a_sub;
                        resp_ppn_q          <= a_ppn;
                        resp_perm_q         <= a_perm;
                    end else if (lk_hit_b) begin
                        resp_tag_q          <= {b_tag, lk_set_q};
                        resp_asid_q         <= b_asid;
                        resp_global_q       <= b_glb;
                        resp_pg_size_q      <= mmu_pkg::PG_4K;
                        resp_is_coalesced_q <= b_coal;
                        resp_sub_valid_q    <= b_sub;
                        resp_ppn_q          <= b_ppn;
                        resp_perm_q         <= b_perm;
                    end else if (scan_pair_q == LAST_PAIR) begin
                        resp_tag_q          <= {lk_tag_q, lk_set_q};
                        resp_asid_q         <= '0;
                        resp_global_q       <= 1'b0;
                        resp_pg_size_q      <= mmu_pkg::PG_4K;
                        resp_is_coalesced_q <= 1'b0;
                        resp_sub_valid_q    <= 4'b0000;
                        resp_ppn_q          <= '0;
                        resp_perm_q         <= 6'd0;
                    end
                end

                ST_REFILL_SCAN,
                ST_SF_VA_SCAN: begin
                    if (scan_rd_valid_q && upd_a && upd_b) begin
                        wb2_addr_q <= cur_idx_b;
                    end
                end

                default: begin
                    // 保持
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // 输出端口连续赋值
    // ------------------------------------------------------------------------
    assign resp_valid_o        = resp_valid_q;
    assign resp_hit_o          = resp_hit_q;
    assign resp_tag_o          = resp_tag_q;
    assign resp_asid_o         = resp_asid_q;
    assign resp_global_o       = resp_global_q;
    assign resp_pg_size_o      = resp_pg_size_q;
    assign resp_is_coalesced_o = resp_is_coalesced_q;
    assign resp_sub_valid_o    = resp_sub_valid_q;
    assign resp_ppn_o          = resp_ppn_q;
    assign resp_perm_o         = resp_perm_q;
    assign sfence_busy_o       = sfence_busy_q;

endmodule

`default_nettype wire
