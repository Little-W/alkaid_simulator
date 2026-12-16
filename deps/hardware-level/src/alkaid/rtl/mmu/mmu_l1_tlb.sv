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
// ============================================================================

`default_nettype none
`include "mmu_pkg.svh"

module mmu_l1_tlb #(
    parameter int ENTRIES               = 16,                       // 全相联表项数量（合并后最多覆盖 4*ENTRIES 个 4KB 页）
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
    // TLB 表项存储阵列
    // ------------------------------------------------------------------------
    logic               valid_q        [ENTRIES];
    logic [TAG_W-1:0]   tag_q          [ENTRIES];
    logic [ASID_W-1:0]  asid_q         [ENTRIES];
    logic               global_q       [ENTRIES];
    logic [1:0]         pg_size_q      [ENTRIES];
    logic               is_coalesced_q [ENTRIES];
    logic [3:0]         sub_valid_q    [ENTRIES];
    logic [PPN_W-1:0]   ppn_q          [ENTRIES];
    logic [5:0]         perm_q         [ENTRIES];

    // 轮转替换指针（无空表项时作为替换牺牲者）
    logic [PTR_W-1:0] repl_ptr_q;

    // ------------------------------------------------------------------------
    // 并行全相联查表逻辑（组合路径）
    // ------------------------------------------------------------------------
    logic [ENTRIES-1:0]  entry_hit;
    logic                hit_any;
    logic [PA_EFF_W-1:0] hit_pa;
    logic [5:0]          hit_perm;
    logic [1:0]          hit_pg_size;
    logic                hit_is_coalesced;

    generate
        if (SV32_MODE) begin : g_lookup_sv32
            // Sv32 3 级平衡 6-LUT 全相联比对：9-bit ASID + 18-bit Tag (VPN[1]=10b, VPN[0][9:2]=8b) + 4KB/4MB
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic a_eq0, a_eq1, a_eq2;
                    logic h_eq0, h_eq1, h_eq2;
                    logic l_eq0, l_eq1, l_eq2;
                    logic sub_hit;
                    logic grp_a, grp_h, grp_l;

                    a_eq0   = (asid_q[i][2:0] == satp_asid_i[2:0]);
                    a_eq1   = (asid_q[i][5:3] == satp_asid_i[5:3]);
                    a_eq2   = (asid_q[i][8:6] == satp_asid_i[8:6]);

                    // VPN[1]: tag[17:8] == lookup_va_i[31:22]
                    h_eq0   = (tag_q[i][10:8]  == lookup_va_i[24:22]);
                    h_eq1   = (tag_q[i][13:11] == lookup_va_i[27:25]);
                    h_eq2   = (tag_q[i][17:14] == lookup_va_i[31:28]);

                    // VPN[0][9:2]: tag[7:0] == lookup_va_i[21:14]
                    l_eq0   = (tag_q[i][2:0] == lookup_va_i[16:14]);
                    l_eq1   = (tag_q[i][5:3] == lookup_va_i[19:17]);
                    l_eq2   = (tag_q[i][7:6] == lookup_va_i[21:20]);
                    sub_hit = sub_valid_q[i][lookup_va_i[13:12]];

                    grp_a = valid_q[i] && (global_q[i] || (a_eq0 && a_eq1 && a_eq2));
                    grp_h = ((pg_size_q[i] == mmu_pkg::PG_4K) || (pg_size_q[i] == mmu_pkg::PG_4M)) &&
                            h_eq0 && h_eq1 && h_eq2;
                    grp_l = (pg_size_q[i] == mmu_pkg::PG_4M) || (l_eq0 && l_eq1 && l_eq2 && sub_hit);

                    entry_hit[i] = grp_a && grp_h && grp_l;
                end
            end
        end else begin : g_lookup_sv39
            // Sv39 3 级平衡 6-LUT 全相联比对：L1 3-bit 叶子比较 -> L2 四组 <=6 输入折叠 -> L3 4 输入归约
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic a_eq0, a_eq1, a_eq2;
                    logic h_eq0, h_eq1, h_eq2;
                    logic m_eq0, m_eq1, m_eq2;
                    logic l_eq0, l_eq1, l_eq2;
                    logic sub_hit;
                    logic grp_a, grp_h, grp_m, grp_l;

                    a_eq0   = (asid_q[i][2:0] == satp_asid_i[2:0]);
                    a_eq1   = (asid_q[i][5:3] == satp_asid_i[5:3]);
                    a_eq2   = (asid_q[i][7:6] == satp_asid_i[7:6]);

                    h_eq0   = (tag_q[i][18:16] == lookup_va_i[32:30]);
                    h_eq1   = (tag_q[i][21:19] == lookup_va_i[35:33]);
                    h_eq2   = (tag_q[i][24:22] == lookup_va_i[38:36]);

                    m_eq0   = (tag_q[i][9:7]   == lookup_va_i[23:21]);
                    m_eq1   = (tag_q[i][12:10] == lookup_va_i[26:24]);
                    m_eq2   = (tag_q[i][15:13] == lookup_va_i[29:27]);

                    l_eq0   = (tag_q[i][2:0] == lookup_va_i[16:14]);
                    l_eq1   = (tag_q[i][5:3] == lookup_va_i[19:17]);
                    l_eq2   = (tag_q[i][6]   == lookup_va_i[20]);
                    sub_hit = sub_valid_q[i][lookup_va_i[13:12]];

                    // 4 组并行 <=6 输入折叠（有效位/ASID/页大小掩码与子页匹配各自单级 LUT6 完成）
                    grp_a = valid_q[i] && (global_q[i] || (a_eq0 && a_eq1 && a_eq2));
                    grp_h = (pg_size_q[i] != 2'b11) && h_eq0 && h_eq1 && h_eq2;
                    grp_m = (pg_size_q[i] == mmu_pkg::PG_1G) || (m_eq0 && m_eq1 && m_eq2);
                    grp_l = (pg_size_q[i] != mmu_pkg::PG_4K) || (l_eq0 && l_eq1 && l_eq2 && sub_hit);

                    entry_hit[i] = grp_a && grp_h && grp_m && grp_l;
                end
            end
        end
    endgenerate

    // 命中表项数据显式 3x6 平衡独热与-或树（每组 3 路=6 输入=单级 LUT6，6 组再做单级 6 输入 OR，总计仅 2 级 LUT6）
    localparam int NUM_GRPS = (ENTRIES + 2) / 3;

    logic [PPN_W-1:0] grp_hit_ppn      [NUM_GRPS];
    logic [5:0]       grp_hit_perm     [NUM_GRPS];
    logic [1:0]       grp_hit_pg_size  [NUM_GRPS];
    logic             grp_hit_coal     [NUM_GRPS];
    logic [PPN_W-1:0] hit_ppn;

    generate
        for (genvar g = 0; g < NUM_GRPS; g = g + 1) begin : g_hit_or_lvl1
            localparam int I0 = g * 3 + 0;
            localparam int I1 = g * 3 + 1;
            localparam int I2 = g * 3 + 2;

            logic [PPN_W-1:0] p0, p1, p2;
            logic [5:0]       m0, m1, m2;
            logic [1:0]       s0, s1, s2;
            logic             c0, c1, c2;

            assign p0 = (I0 < ENTRIES) ? ({PPN_W{entry_hit[I0]}} & ppn_q[I0])    : '0;
            assign p1 = (I1 < ENTRIES) ? ({PPN_W{entry_hit[I1]}} & ppn_q[I1])    : '0;
            assign p2 = (I2 < ENTRIES) ? ({PPN_W{entry_hit[I2]}} & ppn_q[I2])    : '0;

            assign m0 = (I0 < ENTRIES) ? ({6{entry_hit[I0]}}  & perm_q[I0])      : 6'd0;
            assign m1 = (I1 < ENTRIES) ? ({6{entry_hit[I1]}}  & perm_q[I1])      : 6'd0;
            assign m2 = (I2 < ENTRIES) ? ({6{entry_hit[I2]}}  & perm_q[I2])      : 6'd0;

            assign s0 = (I0 < ENTRIES) ? ({2{entry_hit[I0]}}  & pg_size_q[I0])   : 2'd0;
            assign s1 = (I1 < ENTRIES) ? ({2{entry_hit[I1]}}  & pg_size_q[I1])   : 2'd0;
            assign s2 = (I2 < ENTRIES) ? ({2{entry_hit[I2]}}  & pg_size_q[I2])   : 2'd0;

            assign c0 = (I0 < ENTRIES) ? (entry_hit[I0] & is_coalesced_q[I0])    : 1'b0;
            assign c1 = (I1 < ENTRIES) ? (entry_hit[I1] & is_coalesced_q[I1])    : 1'b0;
            assign c2 = (I2 < ENTRIES) ? (entry_hit[I2] & is_coalesced_q[I2])    : 1'b0;

            assign grp_hit_ppn[g]     = (p0 | p1) | p2;
            assign grp_hit_perm[g]    = (m0 | m1) | m2;
            assign grp_hit_pg_size[g] = (s0 | s1) | s2;
            assign grp_hit_coal[g]    = (c0 | c1) | c2;
        end
    endgenerate

    // 显式平衡归约各分组命中结果（6 路 OR 映射到单级 6-LUT）
    generate
        if (NUM_GRPS == 6) begin : g_hit_or_lvl2_6
            assign hit_ppn          = ((grp_hit_ppn[0]     | grp_hit_ppn[1])     | (grp_hit_ppn[2]     | grp_hit_ppn[3]))     | (grp_hit_ppn[4]     | grp_hit_ppn[5]);
            assign hit_perm         = ((grp_hit_perm[0]    | grp_hit_perm[1])    | (grp_hit_perm[2]    | grp_hit_perm[3]))    | (grp_hit_perm[4]    | grp_hit_perm[5]);
            assign hit_pg_size      = ((grp_hit_pg_size[0] | grp_hit_pg_size[1]) | (grp_hit_pg_size[2] | grp_hit_pg_size[3])) | (grp_hit_pg_size[4] | grp_hit_pg_size[5]);
            assign hit_is_coalesced = ((grp_hit_coal[0]    | grp_hit_coal[1])    | (grp_hit_coal[2]    | grp_hit_coal[3]))    | (grp_hit_coal[4]    | grp_hit_coal[5]);
        end else begin : g_hit_or_lvl2_gen
            always_comb begin
                hit_ppn          = '0;
                hit_perm         = 6'd0;
                hit_pg_size      = 2'd0;
                hit_is_coalesced = 1'b0;
                for (int g = 0; g < NUM_GRPS; g++) begin
                    hit_ppn          = hit_ppn          | grp_hit_ppn[g];
                    hit_perm         = hit_perm         | grp_hit_perm[g];
                    hit_pg_size      = hit_pg_size      | grp_hit_pg_size[g];
                    hit_is_coalesced = hit_is_coalesced | grp_hit_coal[g];
                end
            end
        end
    endgenerate

    // 显式分组归约命中标志
    logic [NUM_GRPS-1:0] grp_hit_any;
    generate
        for (genvar g = 0; g < NUM_GRPS; g = g + 1) begin : g_hit_any_lvl1
            localparam int J0 = g * 3 + 0;
            localparam int J1 = g * 3 + 1;
            localparam int J2 = g * 3 + 2;
            logic h0, h1, h2;
            assign h0 = (J0 < ENTRIES) ? entry_hit[J0] : 1'b0;
            assign h1 = (J1 < ENTRIES) ? entry_hit[J1] : 1'b0;
            assign h2 = (J2 < ENTRIES) ? entry_hit[J2] : 1'b0;
            assign grp_hit_any[g] = (h0 | h1) | h2;
        end
    endgenerate

    assign hit_any = lookup_valid_i && (|grp_hit_any);

    generate
        if (SV32_MODE) begin : g_pa_sv32
            assign hit_pa = mmu_pkg::assemble_pa_sv32(hit_ppn, lookup_va_i[21:0], hit_pg_size, hit_is_coalesced);
        end else begin : g_pa_sv39
            assign hit_pa = mmu_pkg::assemble_pa(hit_ppn, lookup_va_i[29:0], hit_pg_size, hit_is_coalesced);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 回填去重与替换槽位选择逻辑
    // ------------------------------------------------------------------------
    logic               eff_refill_coalesced;
    logic [3:0]         eff_refill_sub_valid;
    logic [ENTRIES-1:0] dedup_kill_entry;
    logic [3:0]         dedup_next_sub [ENTRIES];
    logic               found_free;
    logic [PTR_W-1:0]   victim_idx;

    assign eff_refill_coalesced = (ENABLE_TLB_COALESCING != 0) ? refill_is_coalesced_i : 1'b0;
    assign eff_refill_sub_valid = (refill_pg_size_i == mmu_pkg::PG_4K) ? refill_sub_valid_i : 4'b1111;

    generate
        if (SV32_MODE) begin : g_dedup_sv32
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic asid_ov;
                    logic va_ov;
                    logic [3:0] rem_sub;

                    asid_ov             = 1'b0;
                    va_ov               = 1'b0;
                    rem_sub             = sub_valid_q[i];
                    dedup_kill_entry[i] = 1'b0;
                    dedup_next_sub[i]   = sub_valid_q[i];

                    if (valid_q[i]) begin
                        asid_ov = global_q[i] || refill_global_i || (asid_q[i] == refill_asid_i);

                        if ((pg_size_q[i] == mmu_pkg::PG_4M) || (refill_pg_size_i == mmu_pkg::PG_4M)) begin
                            va_ov = (tag_q[i][17:8] == refill_tag_i[17:8]);
                        end else begin
                            va_ov = (tag_q[i] == refill_tag_i);
                        end

                        if (asid_ov && va_ov) begin
                            if ((pg_size_q[i] == mmu_pkg::PG_4K) && (refill_pg_size_i == mmu_pkg::PG_4K)) begin
                                rem_sub           = sub_valid_q[i] & (~eff_refill_sub_valid);
                                dedup_next_sub[i] = rem_sub;
                                if (rem_sub == 4'b0000) begin
                                    dedup_kill_entry[i] = 1'b1;
                                end
                            end else begin
                                dedup_kill_entry[i] = 1'b1;
                                dedup_next_sub[i]   = 4'b0000;
                            end
                        end
                    end
                end
            end
        end else begin : g_dedup_sv39
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    logic asid_ov;
                    logic va_ov;
                    logic [3:0] rem_sub;

                    asid_ov             = 1'b0;
                    va_ov               = 1'b0;
                    rem_sub             = sub_valid_q[i];
                    dedup_kill_entry[i] = 1'b0;
                    dedup_next_sub[i]   = sub_valid_q[i];

                    if (valid_q[i]) begin
                        asid_ov = global_q[i] || refill_global_i || (asid_q[i] == refill_asid_i);

                        if ((pg_size_q[i] == mmu_pkg::PG_1G) || (refill_pg_size_i == mmu_pkg::PG_1G)) begin
                            va_ov = (tag_q[i][24:16] == refill_tag_i[24:16]);
                        end else if ((pg_size_q[i] == mmu_pkg::PG_2M) || (refill_pg_size_i == mmu_pkg::PG_2M)) begin
                            va_ov = (tag_q[i][24:7] == refill_tag_i[24:7]);
                        end else begin
                            va_ov = (tag_q[i] == refill_tag_i);
                        end

                        if (asid_ov && va_ov) begin
                            if ((pg_size_q[i] == mmu_pkg::PG_4K) && (refill_pg_size_i == mmu_pkg::PG_4K)) begin
                                // 同标签 4KB 表项仅清除重叠子页位，保留非重叠子页以支持多表项共存
                                rem_sub           = sub_valid_q[i] & (~eff_refill_sub_valid);
                                dedup_next_sub[i] = rem_sub;
                                if (rem_sub == 4'b0000) begin
                                    dedup_kill_entry[i] = 1'b1;
                                end
                            end else begin
                                dedup_kill_entry[i] = 1'b1;
                                dedup_next_sub[i]   = 4'b0000;
                            end
                        end
                    end
                end
            end
        end
    endgenerate

    // sfence.vma 按 VA 冲刷匹配判定（generate 隔离 Sv32 / Sv39 位宽切片）
    logic [ENTRIES-1:0] sfence_va_match;

    generate
        if (SV32_MODE) begin : g_sfence_match_sv32
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    case (pg_size_q[i])
                        mmu_pkg::PG_4K: sfence_va_match[i] = (tag_q[i] == sfence_va_i[31:14]);
                        mmu_pkg::PG_4M: sfence_va_match[i] = (tag_q[i][17:8] == sfence_va_i[31:22]);
                        default:        sfence_va_match[i] = 1'b0;
                    endcase
                end
            end
        end else begin : g_sfence_match_sv39
            always_comb begin
                for (int i = 0; i < ENTRIES; i++) begin
                    case (pg_size_q[i])
                        mmu_pkg::PG_4K: sfence_va_match[i] = (tag_q[i] == sfence_va_i[38:14]);
                        mmu_pkg::PG_2M: sfence_va_match[i] = (tag_q[i][24:7] == sfence_va_i[38:21]);
                        mmu_pkg::PG_1G: sfence_va_match[i] = (tag_q[i][24:16] == sfence_va_i[38:30]);
                        default:        sfence_va_match[i] = 1'b0;
                    endcase
                end
            end
        end
    endgenerate

    // 空闲槽位平衡 4x4 树编码器：与 dedup_kill_entry 完全解耦，仅依赖 valid_q
    // dedup_kill_entry 在时序块中并行清除重叠表项，无空槽位时直接使用 repl_ptr_q
    logic [NUM_GRPS-1:0] grp_has_free;
    logic [1:0]          grp_free_lo [NUM_GRPS];

    always_comb begin
        logic [PTR_W-1:0] free_idx;
        for (int g = 0; g < NUM_GRPS; g++) begin
            logic [3:0] g_free;
            g_free = 4'b0000;
            for (int k = 0; k < 4; k++) begin
                if ((g * 4 + k) < ENTRIES) begin
                    g_free[k] = !valid_q[g * 4 + k];
                end
            end
            grp_has_free[g] = |g_free;
            if (g_free[0]) begin
                grp_free_lo[g] = 2'd0;
            end else if (g_free[1]) begin
                grp_free_lo[g] = 2'd1;
            end else if (g_free[2]) begin
                grp_free_lo[g] = 2'd2;
            end else begin
                grp_free_lo[g] = 2'd3;
            end
        end

        found_free = |grp_has_free;
        free_idx   = '0;
        for (int g = NUM_GRPS - 1; g >= 0; g--) begin
            if (grp_has_free[g]) begin
                free_idx = PTR_W'((g * 4) + int'(grp_free_lo[g]));
            end
        end

        victim_idx = found_free ? free_idx : repl_ptr_q;
    end

    // ------------------------------------------------------------------------
    // 时序更新逻辑：sfence.vma 冲刷优先于回填
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            repl_ptr_q <= '0;
            for (int i = 0; i < ENTRIES; i++) begin
                valid_q[i]        <= 1'b0;
                tag_q[i]          <= '0;
                asid_q[i]         <= '0;
                global_q[i]       <= 1'b0;
                pg_size_q[i]      <= mmu_pkg::PG_4K;
                is_coalesced_q[i] <= 1'b0;
                sub_valid_q[i]    <= 4'b0000;
                ppn_q[i]          <= '0;
                perm_q[i]         <= 6'd0;
            end
        end else if (sfence_valid_i) begin
            // 4 种 sfence.vma 精确冲刷模式
            for (int i = 0; i < ENTRIES; i++) begin
                if (valid_q[i]) begin
                    if (!sfence_va_valid_i && !sfence_asid_valid_i) begin
                        // 模式 0: 全局冲刷（包括全局页）
                        valid_q[i]     <= 1'b0;
                        sub_valid_q[i] <= 4'b0000;
                    end else if (!sfence_va_valid_i && sfence_asid_valid_i) begin
                        // 模式 1: 按 ASID 冲刷（保留全局页）
                        if (!global_q[i] && (asid_q[i] == sfence_asid_i)) begin
                            valid_q[i]     <= 1'b0;
                            sub_valid_q[i] <= 4'b0000;
                        end
                    end else begin
                        // 模式 2 (仅按 VA，含全局页) / 模式 3 (按 VA + ASID，不含全局页)
                        logic asid_match;
                        asid_match = (!sfence_asid_valid_i) || (!global_q[i] && (asid_q[i] == sfence_asid_i));

                        if (asid_match && sfence_va_match[i]) begin
                            if (pg_size_q[i] == mmu_pkg::PG_4K) begin
                                logic [3:0] masked_sub;
                                masked_sub = sub_valid_q[i] & ~(4'b0001 << sfence_va_i[13:12]);
                                sub_valid_q[i] <= masked_sub;
                                if (masked_sub == 4'b0000) begin
                                    valid_q[i] <= 1'b0;
                                end
                            end else begin
                                valid_q[i]     <= 1'b0;
                                sub_valid_q[i] <= 4'b0000;
                            end
                        end
                    end
                end
            end
        end else if (refill_valid_i) begin
            // 先对现有重叠表项执行去重/子页位清除
            for (int i = 0; i < ENTRIES; i++) begin
                if (dedup_kill_entry[i]) begin
                    valid_q[i]     <= 1'b0;
                    sub_valid_q[i] <= 4'b0000;
                end else begin
                    sub_valid_q[i] <= dedup_next_sub[i];
                end
            end

            // 写入目标替换槽位
            valid_q[victim_idx]        <= 1'b1;
            tag_q[victim_idx]          <= refill_tag_i;
            asid_q[victim_idx]         <= refill_asid_i;
            global_q[victim_idx]       <= refill_global_i;
            pg_size_q[victim_idx]      <= refill_pg_size_i;
            is_coalesced_q[victim_idx] <= eff_refill_coalesced;
            sub_valid_q[victim_idx]    <= eff_refill_sub_valid;
            ppn_q[victim_idx]          <= refill_ppn_i;
            perm_q[victim_idx]         <= refill_perm_i;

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
    // 输出端口连续赋值
    // ------------------------------------------------------------------------
    assign lookup_hit_o          = hit_any;
    assign lookup_pa_o           = hit_pa;
    assign lookup_perm_o         = hit_perm;
    assign lookup_pg_size_o      = hit_pg_size;
    assign lookup_is_coalesced_o = hit_is_coalesced;

endmodule

`default_nettype wire
