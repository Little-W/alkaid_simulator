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
// 文件名: mmu_l1_tlb.sv
// 描述  : Sv39 / Sv32 全相联 L1 TLB（支持 4 页并行合并与非对齐单页兜底）
//         - 0 额外周期组合查表，适配 VIPT ICache/DCache 并行查询
//         - Sv39 (SV32_MODE=0): 27-bit VPN, 8-bit ASID, 44-bit PPN, 4KB/2MB/1GB
//         - Sv32 (SV32_MODE=1): 20-bit VPN, 9-bit ASID, 22-bit PPN, 4KB/4MB
//         - 支持同标签非连续 4KB 页互斥 sub_valid 多表项共存，回填严格去重防多命中
//         - 支持全部 4 种 sfence.vma 精确冲刷模式（含合并表项子页位图精确清零）
//         - 面积优化：sfence 与 refill 去重共享维护比较器，数据域免异步复位
// ============================================================================

`default_nettype none
`include "mmu_pkg.svh"

module mmu_l1_tlb #(
    parameter int ENTRIES               = 4,                        // 全相联表项数量（合并后最多覆盖 4*ENTRIES 个 4KB 页）
    parameter int ENABLE_TLB_COALESCING = 1,                        // 1: 启用 4 页合并; 0: 退化为标准单页表项
    parameter bit SV32_MODE             = mmu_pkg::MMU_DEFAULT_SV32,// 0: Sv39 (默认); 1: Sv32
    parameter int VA_EFF_W              = SV32_MODE ? 32 : 39,      // 有效虚拟地址位宽
    parameter int PA_EFF_W              = SV32_MODE ? 34 : 56,      // 有效物理地址位宽
    parameter int TAG_W                 = SV32_MODE ? 18 : 25,      // 标签位宽 VA[VA_EFF_W-1:14]
    parameter int PPN_W                 = SV32_MODE ? 22 : 44,      // 物理页号位宽
    parameter int ASID_W                = SV32_MODE ? 9  : 8        // ASID 位宽
) (
    input  wire                clk,                     // 系统时钟（仅上升沿触发）
    input  wire                rst_n,                   // 低有效异步复位

    // ------------------------------------------------------------------------
    // 组合查表端口（0 额外周期）
    // ------------------------------------------------------------------------
    input  wire                lookup_valid_i,          // 查表请求有效
    input  wire [VA_EFF_W-1:0] lookup_va_i,             // 有效虚拟地址 VA[VA_EFF_W-1:0]
    input  wire [ASID_W-1:0]   satp_asid_i,             // 当前 satp.ASID
    output wire                lookup_hit_o,            // TLB 命中标志
    output wire [PA_EFF_W-1:0] lookup_pa_o,             // 拼接后的物理地址
    output wire [5:0]          lookup_perm_o,           // 命中表项权限 {D, A, U, X, W, R}
    output wire [1:0]          lookup_pg_size_o,        // 命中表项页大小编码
    output wire                lookup_is_coalesced_o,   // 命中表项是否为 4 页合并项

    // ------------------------------------------------------------------------
    // 回填端口（来自 L2 STLB 或 PTW）
    // ------------------------------------------------------------------------
    input  wire                refill_valid_i,          // 回填有效
    input  wire [TAG_W-1:0]    refill_tag_i,            // 回填标签 VA[VA_EFF_W-1:14]
    input  wire [ASID_W-1:0]   refill_asid_i,           // 回填 ASID
    input  wire                refill_global_i,         // 回填全局页标志 G
    input  wire [1:0]          refill_pg_size_i,        // 回填页大小编码
    input  wire                refill_is_coalesced_i,   // 回填合并标志
    input  wire [3:0]          refill_sub_valid_i,      // 回填 4 位子页有效位图
    input  wire [PPN_W-1:0]    refill_ppn_i,            // 回填物理页号
    input  wire [5:0]          refill_perm_i,           // 回填 6 位权限 {D, A, U, X, W, R}

    // ------------------------------------------------------------------------
    // sfence.vma 精确冲刷端口（单拍并行完成）
    // ------------------------------------------------------------------------
    input  wire                sfence_valid_i,          // 冲刷请求有效
    input  wire                sfence_va_valid_i,       // rs1 != 0（按虚拟地址冲刷）
    input  wire [VA_EFF_W-1:0] sfence_va_i,             // 冲刷目标虚拟地址
    input  wire                sfence_asid_valid_i,     // rs2 != 0（按 ASID 冲刷）
    input  wire [ASID_W-1:0]   sfence_asid_i            // 冲刷目标 ASID
);

    localparam int PTR_W = (ENTRIES > 1) ? $clog2(ENTRIES) : 1;

    // 显式吸收 sfence_va_i 页内偏移低 12 位
    logic [11:0] unused_sfence_va_lo;
    assign unused_sfence_va_lo = sfence_va_i[11:0];

    // ------------------------------------------------------------------------
    // TLB 表项存储阵列（仅 valid_q / sub_valid_q / repl_ptr_q 异步复位）
    // ------------------------------------------------------------------------
    logic [ENTRIES-1:0] valid_q;
    logic [3:0]         sub_valid_q    [ENTRIES];
    logic [TAG_W-1:0]   tag_q          [ENTRIES];
    logic [ASID_W-1:0]  asid_q         [ENTRIES];
    logic               global_q       [ENTRIES];
    logic [1:0]         pg_size_q      [ENTRIES];
    logic               is_coalesced_q [ENTRIES];
    logic [PPN_W-1:0]   ppn_q          [ENTRIES];
    logic [5:0]         perm_q         [ENTRIES];

    // 轮转替换指针（无空表项时作为替换牺牲者）
    logic [PTR_W-1:0] repl_ptr_q;

    // ------------------------------------------------------------------------
    // 并行全相联查表逻辑（组合路径）
    // ------------------------------------------------------------------------
    logic [ENTRIES-1:0]  entry_hit;
    logic                hit_any;
    logic [PPN_W-1:0]    hit_ppn;
    logic [PA_EFF_W-1:0] hit_pa;
    logic [5:0]          hit_perm;
    logic [1:0]          hit_pg_size;
    logic                hit_is_coalesced;

    generate
        if (SV32_MODE) begin : g_lookup_sv32
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic asid_ok;
                    logic hi_ok;
                    logic lo_ok;
                    logic sub_ok;

                    asid_ok = global_q[i] || (asid_q[i] == satp_asid_i);
                    hi_ok   = (tag_q[i][17:8] == lookup_va_i[31:22]);
                    lo_ok   = (tag_q[i][7:0]  == lookup_va_i[21:14]);
                    sub_ok  = sub_valid_q[i][lookup_va_i[13:12]];

                    entry_hit[i] = valid_q[i] && asid_ok && hi_ok &&
                                   ((pg_size_q[i] == mmu_pkg::PG_4M) ||
                                    ((pg_size_q[i] == mmu_pkg::PG_4K) && lo_ok && sub_ok));
                end
            end
        end else begin : g_lookup_sv39
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic asid_ok;
                    logic hi_ok;
                    logic mid_ok;
                    logic lo_ok;
                    logic sub_ok;

                    asid_ok = global_q[i] || (asid_q[i] == satp_asid_i);
                    hi_ok   = (tag_q[i][24:16] == lookup_va_i[38:30]);
                    mid_ok  = (tag_q[i][15:7]  == lookup_va_i[29:21]);
                    lo_ok   = (tag_q[i][6:0]   == lookup_va_i[20:14]);
                    sub_ok  = sub_valid_q[i][lookup_va_i[13:12]];

                    entry_hit[i] = valid_q[i] && asid_ok && (pg_size_q[i] != 2'b11) && hi_ok &&
                                   ((pg_size_q[i] == mmu_pkg::PG_1G) || mid_ok) &&
                                   ((pg_size_q[i] != mmu_pkg::PG_4K) || (lo_ok && sub_ok));
                end
            end
        end
    endgenerate

    // 独热与-或树归约命中数据
    always_comb begin
        hit_ppn          = '0;
        hit_perm         = 6'd0;
        hit_pg_size      = 2'd0;
        hit_is_coalesced = 1'b0;
        for (int i = 0; i < ENTRIES; i++) begin
            if (entry_hit[i]) begin
                hit_ppn          = hit_ppn          | ppn_q[i];
                hit_perm         = hit_perm         | perm_q[i];
                hit_pg_size      = hit_pg_size      | pg_size_q[i];
                hit_is_coalesced = hit_is_coalesced | is_coalesced_q[i];
            end
        end
    end

    assign hit_any = lookup_valid_i && (|entry_hit);

    generate
        if (SV32_MODE) begin : g_pa_sv32
            assign hit_pa = mmu_pkg::assemble_pa_sv32(hit_ppn, lookup_va_i[21:0], hit_pg_size, hit_is_coalesced);
        end else begin : g_pa_sv39
            assign hit_pa = mmu_pkg::assemble_pa(hit_ppn, lookup_va_i[29:0], hit_pg_size, hit_is_coalesced);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 共享维护比较器（sfence.vma 与 refill 去重互斥，复用同一组标签/ASID 比较器）
    // ------------------------------------------------------------------------
    logic               eff_refill_coalesced;
    logic [3:0]         eff_refill_sub_valid;
    logic [TAG_W-1:0]   maint_tag;
    logic [ASID_W-1:0]  maint_asid;
    logic [3:0]         maint_sub_mask;

    logic [ENTRIES-1:0] maint_kill;
    logic [3:0]         maint_next_sub [ENTRIES];

    assign eff_refill_coalesced = (ENABLE_TLB_COALESCING != 0) ? refill_is_coalesced_i : 1'b0;
    assign eff_refill_sub_valid = (refill_pg_size_i == mmu_pkg::PG_4K) ? refill_sub_valid_i : 4'b1111;

    assign maint_tag      = sfence_valid_i ? sfence_va_i[VA_EFF_W-1:14] : refill_tag_i;
    assign maint_asid     = sfence_valid_i ? sfence_asid_i              : refill_asid_i;
    assign maint_sub_mask = sfence_valid_i ? (4'b0001 << sfence_va_i[13:12]) : eff_refill_sub_valid;

    generate
        if (SV32_MODE) begin : g_maint_sv32
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic asid_eq;
                    logic hi_eq;
                    logic lo_eq;
                    logic asid_hit;
                    logic va_hit;
                    logic [3:0] rem_sub;

                    asid_eq           = (asid_q[i] == maint_asid);
                    hi_eq             = (tag_q[i][17:8] == maint_tag[17:8]);
                    lo_eq             = (tag_q[i][7:0]  == maint_tag[7:0]);
                    asid_hit          = 1'b0;
                    va_hit            = 1'b0;
                    rem_sub           = sub_valid_q[i];
                    maint_kill[i]     = 1'b0;
                    maint_next_sub[i] = sub_valid_q[i];

                    if (valid_q[i]) begin
                        if (sfence_valid_i) begin
                            if (!sfence_va_valid_i && !sfence_asid_valid_i) begin
                                maint_kill[i]     = 1'b1;
                                maint_next_sub[i] = 4'b0000;
                            end else if (!sfence_va_valid_i && sfence_asid_valid_i) begin
                                if (!global_q[i] && asid_eq) begin
                                    maint_kill[i]     = 1'b1;
                                    maint_next_sub[i] = 4'b0000;
                                end
                            end else begin
                                asid_hit = (!sfence_asid_valid_i) || (!global_q[i] && asid_eq);
                                va_hit   = (pg_size_q[i] == mmu_pkg::PG_4M) ? hi_eq :
                                           (pg_size_q[i] == mmu_pkg::PG_4K) ? (hi_eq && lo_eq) : 1'b0;
                                if (asid_hit && va_hit) begin
                                    if (pg_size_q[i] == mmu_pkg::PG_4K) begin
                                        rem_sub           = sub_valid_q[i] & (~maint_sub_mask);
                                        maint_next_sub[i] = rem_sub;
                                        if (rem_sub == 4'b0000) begin
                                            maint_kill[i] = 1'b1;
                                        end
                                    end else begin
                                        maint_kill[i]     = 1'b1;
                                        maint_next_sub[i] = 4'b0000;
                                    end
                                end
                            end
                        end else if (refill_valid_i) begin
                            asid_hit = global_q[i] || refill_global_i || asid_eq;
                            va_hit   = ((pg_size_q[i] == mmu_pkg::PG_4M) || (refill_pg_size_i == mmu_pkg::PG_4M)) ?
                                       hi_eq : (hi_eq && lo_eq);
                            if (asid_hit && va_hit) begin
                                if ((pg_size_q[i] == mmu_pkg::PG_4K) && (refill_pg_size_i == mmu_pkg::PG_4K)) begin
                                    rem_sub           = sub_valid_q[i] & (~maint_sub_mask);
                                    maint_next_sub[i] = rem_sub;
                                    if (rem_sub == 4'b0000) begin
                                        maint_kill[i] = 1'b1;
                                    end
                                end else begin
                                    maint_kill[i]     = 1'b1;
                                    maint_next_sub[i] = 4'b0000;
                                end
                            end
                        end
                    end
                end
            end
        end else begin : g_maint_sv39
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic asid_eq;
                    logic hi_eq;
                    logic mid_eq;
                    logic lo_eq;
                    logic asid_hit;
                    logic va_hit;
                    logic [3:0] rem_sub;

                    asid_eq           = (asid_q[i] == maint_asid);
                    hi_eq             = (tag_q[i][24:16] == maint_tag[24:16]);
                    mid_eq            = (tag_q[i][15:7]  == maint_tag[15:7]);
                    lo_eq             = (tag_q[i][6:0]   == maint_tag[6:0]);
                    asid_hit          = 1'b0;
                    va_hit            = 1'b0;
                    rem_sub           = sub_valid_q[i];
                    maint_kill[i]     = 1'b0;
                    maint_next_sub[i] = sub_valid_q[i];

                    if (valid_q[i]) begin
                        if (sfence_valid_i) begin
                            if (!sfence_va_valid_i && !sfence_asid_valid_i) begin
                                maint_kill[i]     = 1'b1;
                                maint_next_sub[i] = 4'b0000;
                            end else if (!sfence_va_valid_i && sfence_asid_valid_i) begin
                                if (!global_q[i] && asid_eq) begin
                                    maint_kill[i]     = 1'b1;
                                    maint_next_sub[i] = 4'b0000;
                                end
                            end else begin
                                asid_hit = (!sfence_asid_valid_i) || (!global_q[i] && asid_eq);
                                va_hit   = (pg_size_q[i] == mmu_pkg::PG_1G) ? hi_eq :
                                           (pg_size_q[i] == mmu_pkg::PG_2M) ? (hi_eq && mid_eq) :
                                           (pg_size_q[i] == mmu_pkg::PG_4K) ? (hi_eq && mid_eq && lo_eq) : 1'b0;
                                if (asid_hit && va_hit) begin
                                    if (pg_size_q[i] == mmu_pkg::PG_4K) begin
                                        rem_sub           = sub_valid_q[i] & (~maint_sub_mask);
                                        maint_next_sub[i] = rem_sub;
                                        if (rem_sub == 4'b0000) begin
                                            maint_kill[i] = 1'b1;
                                        end
                                    end else begin
                                        maint_kill[i]     = 1'b1;
                                        maint_next_sub[i] = 4'b0000;
                                    end
                                end
                            end
                        end else if (refill_valid_i) begin
                            asid_hit = global_q[i] || refill_global_i || asid_eq;
                            if ((pg_size_q[i] == mmu_pkg::PG_1G) || (refill_pg_size_i == mmu_pkg::PG_1G)) begin
                                va_hit = hi_eq;
                            end else if ((pg_size_q[i] == mmu_pkg::PG_2M) || (refill_pg_size_i == mmu_pkg::PG_2M)) begin
                                va_hit = hi_eq && mid_eq;
                            end else begin
                                va_hit = hi_eq && mid_eq && lo_eq;
                            end
                            if (asid_hit && va_hit) begin
                                if ((pg_size_q[i] == mmu_pkg::PG_4K) && (refill_pg_size_i == mmu_pkg::PG_4K)) begin
                                    rem_sub           = sub_valid_q[i] & (~maint_sub_mask);
                                    maint_next_sub[i] = rem_sub;
                                    if (rem_sub == 4'b0000) begin
                                        maint_kill[i] = 1'b1;
                                    end
                                end else begin
                                    maint_kill[i]     = 1'b1;
                                    maint_next_sub[i] = 4'b0000;
                                end
                            end
                        end
                    end
                end
            end
        end
    endgenerate

    // 空闲槽位优先编码器（优先使用空槽位，否则使用轮转指针）
    logic             found_free;
    logic [PTR_W-1:0] victim_idx;

    always_comb begin
        found_free = 1'b0;
        victim_idx = repl_ptr_q;
        for (int i = ENTRIES - 1; i >= 0; i--) begin
            if (!valid_q[i]) begin
                found_free = 1'b1;
                victim_idx = PTR_W'(i);
            end
        end
    end

    // ------------------------------------------------------------------------
    // 时序控制逻辑：valid_q / sub_valid_q / repl_ptr_q（带异步复位）
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_q    <= '0;
            repl_ptr_q <= '0;
            for (int i = 0; i < ENTRIES; i++) begin
                sub_valid_q[i] <= 4'b0000;
            end
        end else if (sfence_valid_i) begin
            for (int i = 0; i < ENTRIES; i++) begin
                if (maint_kill[i]) begin
                    valid_q[i]     <= 1'b0;
                    sub_valid_q[i] <= 4'b0000;
                end else begin
                    sub_valid_q[i] <= maint_next_sub[i];
                end
            end
        end else if (refill_valid_i) begin
            for (int i = 0; i < ENTRIES; i++) begin
                if (maint_kill[i]) begin
                    valid_q[i]     <= 1'b0;
                    sub_valid_q[i] <= 4'b0000;
                end else begin
                    sub_valid_q[i] <= maint_next_sub[i];
                end
            end

            valid_q[victim_idx]     <= 1'b1;
            sub_valid_q[victim_idx] <= eff_refill_sub_valid;

            if (!found_free) begin
                if (repl_ptr_q == PTR_W'(ENTRIES - 1)) begin
                    repl_ptr_q <= '0;
                end else begin
                    repl_ptr_q <= repl_ptr_q + PTR_W'(1);
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // 时序数据阵列（无异步复位，由 valid_q 门控防误命中）
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!sfence_valid_i && refill_valid_i) begin
            tag_q[victim_idx]          <= refill_tag_i;
            asid_q[victim_idx]         <= refill_asid_i;
            global_q[victim_idx]       <= refill_global_i;
            pg_size_q[victim_idx]      <= refill_pg_size_i;
            is_coalesced_q[victim_idx] <= eff_refill_coalesced;
            ppn_q[victim_idx]          <= refill_ppn_i;
            perm_q[victim_idx]         <= refill_perm_i;
        end
    end

    // ------------------------------------------------------------------------
    // 输出端口连续赋值
    // ------------------------------------------------------------------------
    assign lookup_hit_o          = hit_any;
    assign lookup_pa_o           = hit_pa;
    assign lookup_perm_o         = hit_perm;
    assign lookup_pg_size_o      = hit_pg_size;
    assign lookup_is_coalesced_o = hit_is_coalesced;

endmodule

`default_nettype wire
