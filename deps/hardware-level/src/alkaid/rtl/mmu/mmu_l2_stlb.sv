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
// 描述  : Sv39 / Sv32 组相联共享 L2 STLB（默认 64 组 × 4 路 = 256 物理项，合并后最多 1024 个 4KB 页）
//         - Sv39 (SV32_MODE=0): VA[38:20] 19-bit Tag | VA[19:14] 6-bit Set | VA[13:12] 2-bit Sub-Page，旁路 2MB/1GB
//         - Sv32 (SV32_MODE=1): VA[31:20] 12-bit Tag | VA[19:14] 6-bit Set | VA[13:12] 2-bit Sub-Page，旁路 4MB
//         - 同步 1 拍 SRAM 友好读出 + 3-bit 二叉树伪 LRU (Tree-PLRU) 替换策略
//         - 内置全相联大页/巨页旁路表（消除大页在组相联阵列中的组号别名问题）
//         - 支持同组同标签 4 路非连续物理页互斥 sub_valid 共存与回填严格去重
//         - 支持全部 4 种 sfence.vma 模式：按 VA 两拍精准清除；全局/按 ASID 顺序扫组并拉高 sfence_busy_o
// ============================================================================

`default_nettype none
`include "mmu_pkg.svh"

module mmu_l2_stlb #(
    parameter int SETS                  = 64,                       // 组数（须为 2 的幂）
    parameter int WAYS                  = 4,                        // 路数（默认 4 路，配 3-bit Tree-PLRU）
    parameter int SUPER_ENTRIES         = 8,                        // 大页/巨页全相联旁路项数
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
    // 同步查表请求端口（请求拍送入，下一拍出结果）
    // ------------------------------------------------------------------------
    input  wire                req_valid_i,             // 查表请求有效
    input  wire [VA_EFF_W-1:0] req_va_i,                // 有效虚拟地址
    input  wire [ASID_W-1:0]   satp_asid_i,             // 当前 satp.ASID

    // ------------------------------------------------------------------------
    // 同步查表响应端口（延迟 1 拍，返回完整表项元数据供 L1 TLB 直接回填）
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
    input  wire [TAG_L1_W-1:0] refill_tag_i,            // L1 标签 VA[VA_EFF_W-1:14]（高位为 Tag，低 SET_BITS 位为 Set）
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

    localparam int SET_BITS  = $clog2(SETS);
    localparam int TAG_BITS  = TAG_L1_W - SET_BITS;     // Sv39: 19 bit; Sv32: 12 bit (SETS=64)
    localparam int SP_TAG_W  = SV32_MODE ? 10 : 18;     // Sv32: VA[31:22] (4MB); Sv39: VA[38:21] (2MB/1GB)
    localparam int SP_TAG_LO = TAG_L1_W - SP_TAG_W;     // Sv32: 8; Sv39: 7
    localparam int SP_PTR_W  = (SUPER_ENTRIES > 1) ? $clog2(SUPER_ENTRIES) : 1;

    // 显式吸收页内偏移低 12 位
    logic [11:0] unused_req_va_lo;
    logic [11:0] unused_sfence_va_lo;
    assign unused_req_va_lo    = req_va_i[11:0];
    assign unused_sfence_va_lo = sfence_va_i[11:0];

    // ------------------------------------------------------------------------
    // 主组相联阵列（4KB 单页与 16KB 4 页合并项，SRAM 友好结构）
    // ------------------------------------------------------------------------
    logic                stlb_valid_q        [SETS][WAYS];
    logic [TAG_BITS-1:0] stlb_tag_q          [SETS][WAYS];
    logic [ASID_W-1:0]   stlb_asid_q         [SETS][WAYS];
    logic                stlb_global_q       [SETS][WAYS];
    logic                stlb_is_coalesced_q [SETS][WAYS];
    logic [3:0]          stlb_sub_valid_q    [SETS][WAYS];
    logic [PPN_W-1:0]    stlb_ppn_q          [SETS][WAYS];
    logic [5:0]          stlb_perm_q         [SETS][WAYS];

    // 每组 3-bit 二叉树伪 LRU 状态（适用于 4 路）
    logic [2:0]          plru_q              [SETS];

    // ------------------------------------------------------------------------
    // 大页/巨页全相联旁路表（Sv39: 2MB/1GB; Sv32: 4MB）
    // ------------------------------------------------------------------------
    logic                sp_valid_q   [SUPER_ENTRIES];
    logic [SP_TAG_W-1:0] sp_tag_q     [SUPER_ENTRIES];
    logic [ASID_W-1:0]   sp_asid_q    [SUPER_ENTRIES];
    logic                sp_global_q  [SUPER_ENTRIES];
    logic [1:0]          sp_pg_size_q [SUPER_ENTRIES];
    logic [PPN_W-1:0]    sp_ppn_q     [SUPER_ENTRIES];
    logic [5:0]          sp_perm_q    [SUPER_ENTRIES];
    logic [SP_PTR_W-1:0] sp_repl_ptr_q;

    // ------------------------------------------------------------------------
    // 同步查表输出寄存器（1 拍流水级）
    // ------------------------------------------------------------------------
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
    // sfence.vma 顺序扫组状态机寄存器
    // ------------------------------------------------------------------------
    logic                sfence_sweep_q;
    logic                sfence_sweep_asid_en_q;
    logic [ASID_W-1:0]   sfence_sweep_asid_q;
    logic [SET_BITS-1:0] sfence_sweep_set_q;

    // 按 VA 冲刷两拍流水寄存器
    logic                sfence_va_pending_q;
    logic [SET_BITS-1:0] sf_va_set_q;
    logic [TAG_BITS-1:0] sf_va_tag_q;
    logic                sfence_busy_q;
    logic [1:0]          sf_va_sub_q;
    logic                sf_va_asid_en_q;
    logic [ASID_W-1:0]   sf_va_asid_q;
    logic                sf_way_valid_q  [WAYS];
    logic [TAG_BITS-1:0] sf_way_tag_q    [WAYS];
    logic [ASID_W-1:0]   sf_way_asid_q   [WAYS];
    logic                sf_way_global_q [WAYS];
    logic [3:0]          sf_way_sub_q    [WAYS];

    // 4KB 主阵列回填两拍流水寄存器
    logic                rf_pending_q;
    logic [SET_BITS-1:0] rf_set_q;
    logic [TAG_BITS-1:0] rf_tag_hi_q;
    logic [ASID_W-1:0]   rf_asid_q;
    logic                rf_global_q;
    logic                rf_coal_q;
    logic [3:0]          rf_sub_q;
    logic [PPN_W-1:0]    rf_ppn_q;
    logic [5:0]          rf_perm_q;
    logic [2:0]          rf_plru_q;
    logic                rf_way_valid_q  [WAYS];
    logic [TAG_BITS-1:0] rf_way_tag_q    [WAYS];
    logic [ASID_W-1:0]   rf_way_asid_q   [WAYS];
    logic                rf_way_global_q [WAYS];
    logic [3:0]          rf_way_sub_q    [WAYS];

    // 命中 PLRU 更新一拍流水寄存器
    logic                plru_upd_valid_q;
    logic [SET_BITS-1:0] plru_upd_set_q;
    logic [1:0]          plru_upd_way_q;
    logic [2:0]          plru_upd_old_q;

    // ------------------------------------------------------------------------
    // Tree-PLRU 辅助函数（4 路）
    // ------------------------------------------------------------------------
    function automatic logic [1:0] plru_pick_victim(input logic [2:0] p);
        if (p[0] == 1'b0) begin
            return (p[1] == 1'b0) ? 2'd0 : 2'd1;
        end else begin
            return (p[2] == 1'b0) ? 2'd2 : 2'd3;
        end
    endfunction

    function automatic logic [2:0] plru_update_mru(input logic [2:0] p, input logic [1:0] way);
        logic [2:0] next_p;
        next_p = p;
        case (way)
            2'd0: begin next_p[0] = 1'b1; next_p[1] = 1'b1; end
            2'd1: begin next_p[0] = 1'b1; next_p[1] = 1'b0; end
            2'd2: begin next_p[0] = 1'b0; next_p[2] = 1'b1; end
            2'd3: begin next_p[0] = 1'b0; next_p[2] = 1'b0; end
            default: next_p = p;
        endcase
        return next_p;
    endfunction

    // ------------------------------------------------------------------------
    // 组合查表比对逻辑（结果在时钟上升沿打拍输出，符合同步 SRAM 读时序）
    // ------------------------------------------------------------------------
    logic [SET_BITS-1:0]      req_set;
    logic [TAG_BITS-1:0]      req_tag;
    logic [1:0]               req_sub;
    logic [WAYS-1:0]          way_hit;
    logic [SUPER_ENTRIES-1:0] sp_hit;
    logic                     comb_main_hit;
    logic                     comb_sp_hit;
    logic [1:0]               comb_hit_way;
    logic [TAG_L1_W-1:0]      comb_tag;
    logic [ASID_W-1:0]        comb_asid;
    logic                     comb_global;
    logic [1:0]               comb_pg_size;
    logic                     comb_is_coalesced;
    logic [3:0]               comb_sub_valid;
    logic [PPN_W-1:0]         comb_ppn;
    logic [5:0]               comb_perm;

    logic [TAG_BITS-1:0]      main_tag_or;
    logic [ASID_W-1:0]        main_asid_or;
    logic                     main_global_or;
    logic                     main_coal_or;
    logic [3:0]               main_sub_or;
    logic [PPN_W-1:0]         main_ppn_or;
    logic [5:0]               main_perm_or;
    logic [SP_TAG_W-1:0]      sp_tag_or;
    logic [ASID_W-1:0]        sp_asid_or;
    logic                     sp_global_or;
    logic [1:0]               sp_pg_size_or;
    logic [PPN_W-1:0]         sp_ppn_or;
    logic [5:0]               sp_perm_or;

    assign req_set = req_va_i[14 + SET_BITS - 1 : 14];
    assign req_tag = req_va_i[VA_EFF_W - 1 : 14 + SET_BITS];
    assign req_sub = req_va_i[13:12];

    generate
        if (SV32_MODE) begin : g_lookup_sv32
            always_comb begin
                // 1. Sv32 主阵列目标组 4 路并行比对 (9-bit ASID + TAG_BITS)
                for (int w = 0; w < WAYS; w++) begin
                    logic [2:0] a_eq;
                    logic       asid_ok;
                    logic       tag_ok;
                    logic       sub_ok;
                    a_eq[0]    = (stlb_asid_q[req_set][w][2:0] == satp_asid_i[2:0]);
                    a_eq[1]    = (stlb_asid_q[req_set][w][5:3] == satp_asid_i[5:3]);
                    a_eq[2]    = (stlb_asid_q[req_set][w][8:6] == satp_asid_i[8:6]);
                    asid_ok    = stlb_global_q[req_set][w] || (a_eq[0] && a_eq[1] && a_eq[2]);
                    tag_ok     = (stlb_tag_q[req_set][w] == req_tag);
                    sub_ok     = stlb_sub_valid_q[req_set][w][req_sub];
                    way_hit[w] = (stlb_valid_q[req_set][w] && sub_ok) && (asid_ok && tag_ok);
                end

                // 2. Sv32 4MB 大页旁路表并行比对 (VPN[1] = VA[31:22])
                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                    logic [2:0] a_eq;
                    logic       asid_ok;
                    logic       tag_ok;
                    a_eq[0]   = (sp_asid_q[s][2:0] == satp_asid_i[2:0]);
                    a_eq[1]   = (sp_asid_q[s][5:3] == satp_asid_i[5:3]);
                    a_eq[2]   = (sp_asid_q[s][8:6] == satp_asid_i[8:6]);
                    asid_ok   = sp_global_q[s] || (a_eq[0] && a_eq[1] && a_eq[2]);
                    tag_ok    = (sp_tag_q[s] == req_va_i[31:22]);
                    sp_hit[s] = sp_valid_q[s] && asid_ok && tag_ok;
                end
            end
        end else begin : g_lookup_sv39
            always_comb begin
                // 1. Sv39 主阵列目标组 4 路并行比对（3 位分段平衡树，缩短比较级数）
                for (int w = 0; w < WAYS; w++) begin
                    logic [2:0] a_eq;
                    logic [6:0] t_eq;
                    logic       asid_ok;
                    logic       tag_ok;
                    logic       sub_ok;
                    a_eq[0]    = (stlb_asid_q[req_set][w][2:0] == satp_asid_i[2:0]);
                    a_eq[1]    = (stlb_asid_q[req_set][w][5:3] == satp_asid_i[5:3]);
                    a_eq[2]    = (stlb_asid_q[req_set][w][7:6] == satp_asid_i[7:6]);
                    asid_ok    = stlb_global_q[req_set][w] || (a_eq[0] && a_eq[1] && a_eq[2]);
                    t_eq[0]    = (stlb_tag_q[req_set][w][2:0]   == req_tag[2:0]);
                    t_eq[1]    = (stlb_tag_q[req_set][w][5:3]   == req_tag[5:3]);
                    t_eq[2]    = (stlb_tag_q[req_set][w][8:6]   == req_tag[8:6]);
                    t_eq[3]    = (stlb_tag_q[req_set][w][11:9]  == req_tag[11:9]);
                    t_eq[4]    = (stlb_tag_q[req_set][w][14:12] == req_tag[14:12]);
                    t_eq[5]    = (stlb_tag_q[req_set][w][17:15] == req_tag[17:15]);
                    t_eq[6]    = (TAG_BITS > 18) ? (stlb_tag_q[req_set][w][TAG_BITS-1:18] == req_tag[TAG_BITS-1:18]) : 1'b1;
                    tag_ok     = ((t_eq[0] && t_eq[1]) && (t_eq[2] && t_eq[3])) &&
                                 ((t_eq[4] && t_eq[5]) && t_eq[6]);
                    sub_ok     = stlb_sub_valid_q[req_set][w][req_sub];
                    way_hit[w] = (stlb_valid_q[req_set][w] && sub_ok) && (asid_ok && tag_ok);
                end

                // 2. Sv39 2MB/1GB 大页/巨页旁路表并行比对（3 位分段平衡树）
                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                    logic [2:0] a_eq;
                    logic [5:0] t_eq;
                    logic       hi_ok;
                    logic       lo_ok;
                    logic       asid_ok;
                    logic       tag_ok;
                    a_eq[0]   = (sp_asid_q[s][2:0] == satp_asid_i[2:0]);
                    a_eq[1]   = (sp_asid_q[s][5:3] == satp_asid_i[5:3]);
                    a_eq[2]   = (sp_asid_q[s][7:6] == satp_asid_i[7:6]);
                    asid_ok   = sp_global_q[s] || (a_eq[0] && a_eq[1] && a_eq[2]);
                    t_eq[0]   = (sp_tag_q[s][2:0]   == req_va_i[23:21]);
                    t_eq[1]   = (sp_tag_q[s][5:3]   == req_va_i[26:24]);
                    t_eq[2]   = (sp_tag_q[s][8:6]   == req_va_i[29:27]);
                    t_eq[3]   = (sp_tag_q[s][11:9]  == req_va_i[32:30]);
                    t_eq[4]   = (sp_tag_q[s][14:12] == req_va_i[35:33]);
                    t_eq[5]   = (sp_tag_q[s][17:15] == req_va_i[38:36]);
                    hi_ok     = t_eq[3] && t_eq[4] && t_eq[5];
                    lo_ok     = (sp_pg_size_q[s] == mmu_pkg::PG_1G) || (t_eq[0] && t_eq[1] && t_eq[2]);
                    tag_ok    = hi_ok && lo_ok;
                    sp_hit[s] = sp_valid_q[s] && asid_ok && tag_ok;
                end
            end
        end
    endgenerate

    always_comb begin
        // 主阵列 4 路与大页旁路表均采用独热平衡或树归约
        comb_main_hit  = |way_hit;
        comb_sp_hit    = |sp_hit;
        comb_hit_way   = {way_hit[3] | way_hit[2], way_hit[3] | way_hit[1]};

        main_tag_or    = '0;
        main_asid_or   = '0;
        main_global_or = 1'b0;
        main_coal_or   = 1'b0;
        main_sub_or    = 4'b0000;
        main_ppn_or    = '0;
        main_perm_or   = 6'd0;
        for (int w = 0; w < WAYS; w++) begin
            if (way_hit[w]) begin
                main_tag_or    = main_tag_or    | stlb_tag_q[req_set][w];
                main_asid_or   = main_asid_or   | stlb_asid_q[req_set][w];
                main_global_or = main_global_or | stlb_global_q[req_set][w];
                main_coal_or   = main_coal_or   | stlb_is_coalesced_q[req_set][w];
                main_sub_or    = main_sub_or    | stlb_sub_valid_q[req_set][w];
                main_ppn_or    = main_ppn_or    | stlb_ppn_q[req_set][w];
                main_perm_or   = main_perm_or   | stlb_perm_q[req_set][w];
            end
        end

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

        if (comb_main_hit) begin
            comb_tag          = {main_tag_or, req_set};
            comb_asid         = main_asid_or;
            comb_global       = main_global_or;
            comb_pg_size      = mmu_pkg::PG_4K;
            comb_is_coalesced = main_coal_or;
            comb_sub_valid    = main_sub_or;
            comb_ppn          = main_ppn_or;
            comb_perm         = main_perm_or;
        end else if (comb_sp_hit) begin
            comb_tag          = {sp_tag_or, {SP_TAG_LO{1'b0}}};
            comb_asid         = sp_asid_or;
            comb_global       = sp_global_or;
            comb_pg_size      = sp_pg_size_or;
            comb_is_coalesced = 1'b0;
            comb_sub_valid    = 4'b1111;
            comb_ppn          = sp_ppn_or;
            comb_perm         = sp_perm_or;
        end else begin
            comb_tag          = req_va_i[VA_EFF_W-1:14];
            comb_asid         = '0;
            comb_global       = 1'b0;
            comb_pg_size      = mmu_pkg::PG_4K;
            comb_is_coalesced = 1'b0;
            comb_sub_valid    = 4'b0000;
            comb_ppn          = '0;
            comb_perm         = 6'd0;
        end
    end

    // ------------------------------------------------------------------------
    // 回填去重与替换路选择逻辑
    // ------------------------------------------------------------------------
    logic [SET_BITS-1:0]      refill_set;
    logic [TAG_BITS-1:0]      refill_tag_hi;
    logic                     eff_refill_coalesced;
    logic [3:0]               eff_refill_sub_valid;
    logic [WAYS-1:0]          refill_way_kill;
    logic [3:0]               refill_way_next_sub [WAYS];
    logic [1:0]               refill_victim_way;
    logic [3:0]               way_inv_vec;
    logic [SUPER_ENTRIES-1:0] sp_dedup_kill;
    logic [SUPER_ENTRIES-1:0] sp_sfence_va_match;
    logic                     sp_found_free;
    logic [SP_PTR_W-1:0]      sp_victim_idx;
    logic [WAYS-1:0]          sweep_kill_mat [SETS];

    // 预计算顺序扫组冲刷的本地掩码（常量组号并行比对）
    always_comb begin
        for (int st = 0; st < SETS; st++) begin
            logic set_match;
            set_match = (sfence_sweep_set_q == SET_BITS'(st));
            for (int w = 0; w < WAYS; w++) begin
                logic asid_eq0, asid_eq1, asid_eq2, sweep_kill;
                asid_eq0   = (stlb_asid_q[st][w][2:0]        == sfence_sweep_asid_q[2:0]);
                asid_eq1   = (stlb_asid_q[st][w][5:3]        == sfence_sweep_asid_q[5:3]);
                asid_eq2   = (stlb_asid_q[st][w][ASID_W-1:6] == sfence_sweep_asid_q[ASID_W-1:6]);
                sweep_kill = (!sfence_sweep_asid_en_q) ||
                             (!stlb_global_q[st][w] && asid_eq0 && asid_eq1 && asid_eq2);
                sweep_kill_mat[st][w] = set_match && stlb_valid_q[st][w] && sweep_kill;
            end
        end
    end

    assign refill_set           = refill_tag_i[SET_BITS-1:0];
    assign refill_tag_hi        = refill_tag_i[TAG_L1_W-1:SET_BITS];
    assign eff_refill_coalesced = (ENABLE_TLB_COALESCING != 0) ? refill_is_coalesced_i : 1'b0;
    assign eff_refill_sub_valid = (refill_pg_size_i == mmu_pkg::PG_4K) ? refill_sub_valid_i : 4'b1111;

    generate
        if (SV32_MODE) begin : g_dedup_sv32
            always_comb begin
                // 1. Sv32 主阵列回填第 2 拍去重
                for (int w = 0; w < WAYS; w++) begin
                    logic       asid_ov;
                    logic       tag_ov;
                    logic [3:0] rem_sub;
                    logic [2:0] a_eq;

                    asid_ov                = 1'b0;
                    tag_ov                 = 1'b0;
                    rem_sub                = rf_way_sub_q[w];
                    a_eq                   = 3'd0;
                    refill_way_kill[w]     = 1'b0;
                    refill_way_next_sub[w] = rf_way_sub_q[w];

                    if (rf_way_valid_q[w]) begin
                        a_eq[0] = (rf_way_asid_q[w][2:0] == rf_asid_q[2:0]);
                        a_eq[1] = (rf_way_asid_q[w][5:3] == rf_asid_q[5:3]);
                        a_eq[2] = (rf_way_asid_q[w][8:6] == rf_asid_q[8:6]);
                        asid_ov = rf_way_global_q[w] || rf_global_q || (a_eq[0] && a_eq[1] && a_eq[2]);
                        tag_ov  = (rf_way_tag_q[w] == rf_tag_hi_q);
                        if (asid_ov && tag_ov) begin
                            rem_sub = rf_way_sub_q[w] & (~rf_sub_q);
                            refill_way_next_sub[w] = rem_sub;
                            if (rem_sub == 4'b0000) begin
                                refill_way_kill[w] = 1'b1;
                            end
                        end
                    end
                end

                // 2. Sv32 4MB 大页旁路表去重与 sfence VA 匹配
                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                    logic asid_ov;
                    logic va_ov;

                    asid_ov          = 1'b0;
                    va_ov            = 1'b0;
                    sp_dedup_kill[s] = 1'b0;

                    if (sp_valid_q[s]) begin
                        asid_ov = sp_global_q[s] || refill_global_i || (sp_asid_q[s] == refill_asid_i);
                        va_ov   = (sp_tag_q[s] == refill_tag_i[17:8]);
                        if (asid_ov && va_ov) begin
                            sp_dedup_kill[s] = 1'b1;
                        end
                    end

                    sp_sfence_va_match[s] = (sp_tag_q[s] == sfence_va_i[31:22]);
                end
            end
        end else begin : g_dedup_sv39
            always_comb begin
                // 1. Sv39 主阵列回填第 2 拍：基于已锁存的 4 路元数据并行去重与选路
                for (int w = 0; w < WAYS; w++) begin
                    logic       asid_ov;
                    logic       tag_ov;
                    logic [3:0] rem_sub;
                    logic [6:0] t_eq;
                    logic [2:0] a_eq;

                    asid_ov                = 1'b0;
                    tag_ov                 = 1'b0;
                    rem_sub                = rf_way_sub_q[w];
                    t_eq                   = 7'd0;
                    a_eq                   = 3'd0;
                    refill_way_kill[w]     = 1'b0;
                    refill_way_next_sub[w] = rf_way_sub_q[w];

                    if (rf_way_valid_q[w]) begin
                        a_eq[0] = (rf_way_asid_q[w][2:0] == rf_asid_q[2:0]);
                        a_eq[1] = (rf_way_asid_q[w][5:3] == rf_asid_q[5:3]);
                        a_eq[2] = (rf_way_asid_q[w][7:6] == rf_asid_q[7:6]);
                        asid_ov = rf_way_global_q[w] || rf_global_q || (a_eq[0] && a_eq[1] && a_eq[2]);
                        t_eq[0] = (rf_way_tag_q[w][2:0]   == rf_tag_hi_q[2:0]);
                        t_eq[1] = (rf_way_tag_q[w][5:3]   == rf_tag_hi_q[5:3]);
                        t_eq[2] = (rf_way_tag_q[w][8:6]   == rf_tag_hi_q[8:6]);
                        t_eq[3] = (rf_way_tag_q[w][11:9]  == rf_tag_hi_q[11:9]);
                        t_eq[4] = (rf_way_tag_q[w][14:12] == rf_tag_hi_q[14:12]);
                        t_eq[5] = (rf_way_tag_q[w][17:15] == rf_tag_hi_q[17:15]);
                        t_eq[6] = (TAG_BITS > 18) ? (rf_way_tag_q[w][TAG_BITS-1:18] == rf_tag_hi_q[TAG_BITS-1:18]) : 1'b1;
                        tag_ov  = ((t_eq[0] && t_eq[1]) && (t_eq[2] && t_eq[3])) &&
                                  ((t_eq[4] && t_eq[5]) && t_eq[6]);
                        if (asid_ov && tag_ov) begin
                            rem_sub = rf_way_sub_q[w] & (~rf_sub_q);
                            refill_way_next_sub[w] = rem_sub;
                            if (rem_sub == 4'b0000) begin
                                refill_way_kill[w] = 1'b1;
                            end
                        end
                    end
                end

                // 2. Sv39 2MB/1GB 大页/巨页旁路表去重与 sfence VA 匹配
                for (int s = 0; s < SUPER_ENTRIES; s++) begin
                    logic asid_ov;
                    logic va_ov;

                    asid_ov          = 1'b0;
                    va_ov            = 1'b0;
                    sp_dedup_kill[s] = 1'b0;

                    if (sp_valid_q[s]) begin
                        asid_ov = sp_global_q[s] || refill_global_i || (sp_asid_q[s] == refill_asid_i);
                        if ((sp_pg_size_q[s] == mmu_pkg::PG_1G) || (refill_pg_size_i == mmu_pkg::PG_1G)) begin
                            va_ov = (sp_tag_q[s][17:9] == refill_tag_i[24:16]);
                        end else begin
                            va_ov = (sp_tag_q[s] == refill_tag_i[24:7]);
                        end
                        if (asid_ov && va_ov) begin
                            sp_dedup_kill[s] = 1'b1;
                        end
                    end

                    if (sp_pg_size_q[s] == mmu_pkg::PG_1G) begin
                        sp_sfence_va_match[s] = (sp_tag_q[s][17:9] == sfence_va_i[38:30]);
                    end else begin
                        sp_sfence_va_match[s] = (sp_tag_q[s] == sfence_va_i[38:21]);
                    end
                end
            end
        end
    endgenerate

    always_comb begin
        // 牺牲路选择仅依赖已锁存的 4 路有效位与 PLRU
        way_inv_vec = {
            !rf_way_valid_q[3],
            !rf_way_valid_q[2],
            !rf_way_valid_q[1],
            !rf_way_valid_q[0]
        };
        if (way_inv_vec[0]) begin
            refill_victim_way = 2'd0;
        end else if (way_inv_vec[1]) begin
            refill_victim_way = 2'd1;
        end else if (way_inv_vec[2]) begin
            refill_victim_way = 2'd2;
        end else if (way_inv_vec[3]) begin
            refill_victim_way = 2'd3;
        end else begin
            refill_victim_way = plru_pick_victim(rf_plru_q);
        end

        // 大页表牺牲槽位选择与 sp_dedup_kill 解耦，仅依据 sp_valid_q 做浅层编码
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
    // 时序主逻辑：同步查表响应、PLRU 更新、回填与 sfence.vma 冲刷
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            resp_valid_q           <= 1'b0;
            resp_hit_q             <= 1'b0;
            resp_tag_q             <= '0;
            resp_asid_q            <= '0;
            resp_global_q          <= 1'b0;
            resp_pg_size_q         <= mmu_pkg::PG_4K;
            resp_is_coalesced_q    <= 1'b0;
            resp_sub_valid_q       <= 4'b0000;
            resp_ppn_q             <= '0;
            resp_perm_q            <= 6'd0;

            sfence_busy_q          <= 1'b0;
            sfence_sweep_q         <= 1'b0;
            sfence_sweep_asid_en_q <= 1'b0;
            sfence_sweep_asid_q    <= '0;
            sfence_sweep_set_q     <= '0;
            sfence_va_pending_q    <= 1'b0;
            sf_va_set_q            <= '0;
            sf_va_tag_q            <= '0;
            sf_va_sub_q            <= 2'd0;
            sf_va_asid_en_q        <= 1'b0;
            sf_va_asid_q           <= '0;
            for (int w = 0; w < WAYS; w++) begin
                sf_way_valid_q[w]  <= 1'b0;
                sf_way_tag_q[w]    <= '0;
                sf_way_asid_q[w]   <= '0;
                sf_way_global_q[w] <= 1'b0;
                sf_way_sub_q[w]    <= 4'b0000;
            end
            rf_pending_q           <= 1'b0;
            rf_set_q               <= '0;
            rf_tag_hi_q            <= '0;
            rf_asid_q              <= '0;
            rf_global_q            <= 1'b0;
            rf_coal_q              <= 1'b0;
            rf_sub_q               <= 4'b0000;
            rf_ppn_q               <= '0;
            rf_perm_q              <= 6'd0;
            rf_plru_q              <= 3'b000;
            for (int w = 0; w < WAYS; w++) begin
                rf_way_valid_q[w]  <= 1'b0;
                rf_way_tag_q[w]    <= '0;
                rf_way_asid_q[w]   <= '0;
                rf_way_global_q[w] <= 1'b0;
                rf_way_sub_q[w]    <= 4'b0000;
            end
            plru_upd_valid_q       <= 1'b0;
            plru_upd_set_q         <= '0;
            plru_upd_way_q         <= 2'd0;
            plru_upd_old_q         <= 3'b000;
            sp_repl_ptr_q          <= '0;

            for (int st = 0; st < SETS; st++) begin
                plru_q[st] <= 3'b000;
                for (int w = 0; w < WAYS; w++) begin
                    stlb_valid_q[st][w]     <= 1'b0;
                    stlb_sub_valid_q[st][w] <= 4'b0000;
                end
            end

            for (int s = 0; s < SUPER_ENTRIES; s++) begin
                sp_valid_q[s]   <= 1'b0;
                sp_tag_q[s]     <= '0;
                sp_asid_q[s]    <= '0;
                sp_global_q[s]  <= 1'b0;
                sp_pg_size_q[s] <= mmu_pkg::PG_2M;
                sp_ppn_q[s]     <= '0;
                sp_perm_q[s]    <= 6'd0;
            end
        end else begin
            // 默认拉低响应脉冲与延迟 PLRU 写使能
            resp_valid_q     <= 1'b0;
            plru_upd_valid_q <= 1'b0;

            // 1. 优先处理新的 sfence.vma 请求（同步取消待写入的回填流水级）
            if (sfence_valid_i) begin
                rf_pending_q <= 1'b0;
                if (sfence_va_valid_i) begin
                    // 按 VA 冲刷第 1 拍：锁存目标组 4 路元数据 + 立即清除大页旁路表，下拍完成 4 路比对与写回
                    logic [SET_BITS-1:0] sf_set;
                    sf_set                 = sfence_va_i[14 + SET_BITS - 1 : 14];
                    sfence_busy_q         <= 1'b1;
                    sfence_va_pending_q   <= 1'b1;
                    sf_va_set_q           <= sf_set;
                    sf_va_tag_q           <= sfence_va_i[VA_EFF_W - 1 : 14 + SET_BITS];
                    sf_va_sub_q           <= sfence_va_i[13:12];
                    sf_va_asid_en_q       <= sfence_asid_valid_i;
                    sf_va_asid_q          <= sfence_asid_i;
                    for (int w = 0; w < WAYS; w++) begin
                        sf_way_valid_q[w]  <= stlb_valid_q[sf_set][w];
                        sf_way_tag_q[w]    <= stlb_tag_q[sf_set][w];
                        sf_way_asid_q[w]   <= stlb_asid_q[sf_set][w];
                        sf_way_global_q[w] <= stlb_global_q[sf_set][w];
                        sf_way_sub_q[w]    <= stlb_sub_valid_q[sf_set][w];
                    end

                    for (int s = 0; s < SUPER_ENTRIES; s++) begin
                        if (sp_valid_q[s]) begin
                            logic asid_match;
                            asid_match = (!sfence_asid_valid_i) ||
                                         (!sp_global_q[s] && (sp_asid_q[s] == sfence_asid_i));
                            if (asid_match && sp_sfence_va_match[s]) begin
                                sp_valid_q[s] <= 1'b0;
                            end
                        end
                    end
                end else begin
                    // 全局或按 ASID 冲刷：立即清除大页旁路表，并启动主阵列顺序扫组
                    for (int s = 0; s < SUPER_ENTRIES; s++) begin
                        if (sp_valid_q[s]) begin
                            if (!sfence_asid_valid_i || (!sp_global_q[s] && (sp_asid_q[s] == sfence_asid_i))) begin
                                sp_valid_q[s] <= 1'b0;
                            end
                        end
                    end
                    sfence_busy_q          <= 1'b1;
                    sfence_sweep_q         <= 1'b1;
                    sfence_sweep_asid_en_q <= sfence_asid_valid_i;
                    sfence_sweep_asid_q    <= sfence_asid_i;
                    sfence_sweep_set_q     <= '0;
                end
            end else if (sfence_va_pending_q) begin
                // 按 VA 冲刷第 2 拍：对锁存的 4 路并行比对标签/ASID 并写回目标组
                sfence_va_pending_q <= 1'b0;
                sfence_busy_q       <= sfence_sweep_q;
                for (int w = 0; w < WAYS; w++) begin
                    if (sf_way_valid_q[w]) begin
                        logic asid_match;
                        logic tag_match;
                        logic [3:0] masked_sub;
                        asid_match = (!sf_va_asid_en_q) ||
                                     (!sf_way_global_q[w] && (sf_way_asid_q[w] == sf_va_asid_q));
                        tag_match  = (sf_way_tag_q[w] == sf_va_tag_q);
                        if (asid_match && tag_match) begin
                            masked_sub = sf_way_sub_q[w] & ~(4'b0001 << sf_va_sub_q);
                            stlb_sub_valid_q[sf_va_set_q][w] <= masked_sub;
                            if (masked_sub == 4'b0000) begin
                                stlb_valid_q[sf_va_set_q][w] <= 1'b0;
                            end
                        end
                    end
                end
            end else if (sfence_sweep_q) begin
                // 2. 顺序扫组冲刷：按预计算本地掩码无条件更新
                for (int st = 0; st < SETS; st++) begin
                    for (int w = 0; w < WAYS; w++) begin
                        stlb_valid_q[st][w]     <= sweep_kill_mat[st][w] ? 1'b0 : stlb_valid_q[st][w];
                        stlb_sub_valid_q[st][w] <= sweep_kill_mat[st][w] ? 4'b0000 : stlb_sub_valid_q[st][w];
                    end
                end

                if (sfence_sweep_set_q == SET_BITS'(SETS - 1)) begin
                    sfence_sweep_q <= 1'b0;
                    sfence_busy_q  <= 1'b0;
                end else begin
                    sfence_sweep_set_q <= sfence_sweep_set_q + SET_BITS'(1);
                end
            end else begin
                // 3. 正常运行态：处理查表与回填
                if (req_valid_i) begin
                    resp_valid_q        <= 1'b1;
                    resp_hit_q          <= comb_main_hit || comb_sp_hit;
                    resp_tag_q          <= comb_tag;
                    resp_asid_q         <= comb_asid;
                    resp_global_q       <= comb_global;
                    resp_pg_size_q      <= comb_pg_size;
                    resp_is_coalesced_q <= comb_is_coalesced;
                    resp_sub_valid_q    <= comb_sub_valid;
                    resp_ppn_q          <= comb_ppn;
                    resp_perm_q         <= comb_perm;

                    if (comb_main_hit) begin
                        plru_upd_valid_q <= 1'b1;
                        plru_upd_set_q   <= req_set;
                        plru_upd_way_q   <= comb_hit_way;
                        plru_upd_old_q   <= plru_q[req_set];
                    end
                end

                // 延迟 1 拍回写命中组的 PLRU，避免与 64-to-1 查表路径串联
                if (plru_upd_valid_q) begin
                    plru_q[plru_upd_set_q] <= plru_update_mru(plru_upd_old_q, plru_upd_way_q);
                end

                // 主阵列回填第 2 拍：写入去重结果与新表项
                if (rf_pending_q) begin
                    rf_pending_q <= 1'b0;
                    for (int w = 0; w < WAYS; w++) begin
                        if (refill_way_kill[w]) begin
                            stlb_valid_q[rf_set_q][w]     <= 1'b0;
                            stlb_sub_valid_q[rf_set_q][w] <= 4'b0000;
                        end else begin
                            stlb_sub_valid_q[rf_set_q][w] <= refill_way_next_sub[w];
                        end
                    end

                    stlb_valid_q[rf_set_q][refill_victim_way]     <= 1'b1;
                    stlb_sub_valid_q[rf_set_q][refill_victim_way] <= rf_sub_q;
                    plru_q[rf_set_q] <= plru_update_mru(rf_plru_q, refill_victim_way);
                end

                if (refill_valid_i) begin
                    if (refill_pg_size_i == mmu_pkg::PG_4K) begin
                        // 主阵列回填第 1 拍：锁存目标组 4 路元数据与新表项参数
                        rf_pending_q <= 1'b1;
                        rf_set_q     <= refill_set;
                        rf_tag_hi_q  <= refill_tag_hi;
                        rf_asid_q    <= refill_asid_i;
                        rf_global_q  <= refill_global_i;
                        rf_coal_q    <= eff_refill_coalesced;
                        rf_sub_q     <= eff_refill_sub_valid;
                        rf_ppn_q     <= refill_ppn_i;
                        rf_perm_q    <= refill_perm_i;
                        rf_plru_q    <= plru_q[refill_set];
                        for (int w = 0; w < WAYS; w++) begin
                            rf_way_valid_q[w]  <= stlb_valid_q[refill_set][w];
                            rf_way_tag_q[w]    <= stlb_tag_q[refill_set][w];
                            rf_way_asid_q[w]   <= stlb_asid_q[refill_set][w];
                            rf_way_global_q[w] <= stlb_global_q[refill_set][w];
                            rf_way_sub_q[w]    <= stlb_sub_valid_q[refill_set][w];
                        end
                    end else begin
                        // 大页/巨页旁路表去重并写入
                        for (int s = 0; s < SUPER_ENTRIES; s++) begin
                            if (sp_dedup_kill[s]) begin
                                sp_valid_q[s] <= 1'b0;
                            end
                        end

                        sp_valid_q[sp_victim_idx]   <= 1'b1;
                        sp_tag_q[sp_victim_idx]     <= refill_tag_i[TAG_L1_W-1:SP_TAG_LO];
                        sp_asid_q[sp_victim_idx]    <= refill_asid_i;
                        sp_global_q[sp_victim_idx]  <= refill_global_i;
                        sp_pg_size_q[sp_victim_idx] <= refill_pg_size_i;
                        sp_ppn_q[sp_victim_idx]     <= refill_ppn_i;
                        sp_perm_q[sp_victim_idx]    <= refill_perm_i;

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
        end
    end

    // ------------------------------------------------------------------------
    // 主阵列负载存储（无异步复位，便于综合为分布式 LUTRAM 并消除复位扇出）
    // 有效位 stlb_valid_q 复位清零，确保未写入表项永不命中
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!sfence_valid_i && !sfence_va_pending_q && !sfence_sweep_q && rf_pending_q) begin
            stlb_tag_q[rf_set_q][refill_victim_way]          <= rf_tag_hi_q;
            stlb_asid_q[rf_set_q][refill_victim_way]         <= rf_asid_q;
            stlb_global_q[rf_set_q][refill_victim_way]       <= rf_global_q;
            stlb_is_coalesced_q[rf_set_q][refill_victim_way] <= rf_coal_q;
            stlb_ppn_q[rf_set_q][refill_victim_way]          <= rf_ppn_q;
            stlb_perm_q[rf_set_q][refill_victim_way]         <= rf_perm_q;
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
