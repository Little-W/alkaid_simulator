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
// 描述  : Sv39 组相联共享 L2 STLB（默认 64 组 × 4 路 = 256 物理项，合并后最多 1024 个 4KB 页）
//         - 虚拟地址切分: VA[38:20] 19-bit Tag | VA[19:14] 6-bit Set | VA[13:12] 2-bit Sub-Page
//         - 同步 Block RAM 主阵列（每路独立 Simple Dual-Port BRAM，含 sub_valid，无复位）
//         - 有效位 (256-bit) 与 Tree-PLRU (192-bit) 保留在小规模 FF 阵列中，支持全局 sfence 1 拍清零
//         - 内置 8 项全相联大页/巨页旁路表（消除 2MB/1GB 大页在组相联阵列中的组号别名问题）
//         - 支持同组同标签 4 路非连续物理页互斥 sub_valid 共存与回填严格去重
//         - 支持全部 4 种 sfence.vma 模式：全局 1 拍清除；按 VA 2 拍精准清除；按 ASID 流水扫组
// ============================================================================

`default_nettype none
`include "mmu_pkg.svh"

module mmu_l2_stlb #(
    parameter int SETS                  = 64,   // 组数（须为 2 的幂）
    parameter int WAYS                  = 4,    // 路数（默认 4 路，配 3-bit Tree-PLRU）
    parameter int SUPER_ENTRIES         = 8,    // 2MB/1GB 大页/巨页全相联旁路项数
    parameter int ENABLE_TLB_COALESCING = 1     // 1: 启用 4 页合并; 0: 退化为标准单页表项
) (
    input  wire        clk,                     // 系统时钟
    input  wire        rst_n,                   // 低有效异步复位

    // ------------------------------------------------------------------------
    // 同步查表请求端口
    // ------------------------------------------------------------------------
    input  wire        req_valid_i,             // 查表请求有效
    input  wire [38:0] req_va_i,                // 39 位有效虚拟地址 VA[38:0]
    input  wire [7:0]  satp_asid_i,             // 当前 satp.ASID[7:0]

    // ------------------------------------------------------------------------
    // 同步查表响应端口（BRAM 读 + 比对寄存输出，返回完整表项元数据供 L1 TLB 回填）
    // ------------------------------------------------------------------------
    output wire        resp_valid_o,            // 响应有效脉冲
    output wire        resp_hit_o,              // L2 STLB 命中标志
    output wire [24:0] resp_tag_o,              // 命中表项 25-bit L1 标签 VA[38:14]
    output wire [7:0]  resp_asid_o,             // 命中表项 ASID
    output wire        resp_global_o,           // 命中表项全局标志 G
    output wire [1:0]  resp_pg_size_o,          // 命中表项页大小编码
    output wire        resp_is_coalesced_o,     // 命中表项合并标志
    output wire [3:0]  resp_sub_valid_o,        // 命中表项 4 位子页有效位图
    output wire [43:0] resp_ppn_o,              // 命中表项 44 位物理页号
    output wire [5:0]  resp_perm_o,             // 命中表项 6 位权限 {D, A, U, X, W, R}

    // ------------------------------------------------------------------------
    // 回填端口（来自硬件 PTW）
    // ------------------------------------------------------------------------
    input  wire        refill_valid_i,          // 回填有效
    input  wire [24:0] refill_tag_i,            // 25-bit 标签 VA[38:14]（高 19 位为 Tag，低 6 位为 Set）
    input  wire [7:0]  refill_asid_i,           // 回填 ASID
    input  wire        refill_global_i,         // 回填全局标志 G
    input  wire [1:0]  refill_pg_size_i,        // 回填页大小编码
    input  wire        refill_is_coalesced_i,   // 回填合并标志
    input  wire [3:0]  refill_sub_valid_i,      // 回填 4 位子页有效位图
    input  wire [43:0] refill_ppn_i,            // 回填 44 位物理页号
    input  wire [5:0]  refill_perm_i,           // 回填 6 位权限 {D, A, U, X, W, R}

    // ------------------------------------------------------------------------
    // sfence.vma 冲刷端口
    // ------------------------------------------------------------------------
    input  wire        sfence_valid_i,          // 冲刷触发信号
    input  wire        sfence_va_valid_i,       // rs1 != 0
    input  wire [38:0] sfence_va_i,             // 目标虚拟地址 VA[38:0]
    input  wire        sfence_asid_valid_i,     // rs2 != 0
    input  wire [7:0]  sfence_asid_i,           // 目标 ASID
    output wire        sfence_busy_o            // 顺序扫组冲刷忙标志
);

    localparam int SET_BITS = $clog2(SETS);
    localparam int TAG_BITS = 25 - SET_BITS; // 默认 19 bit (VA[38:20])
    localparam int SP_PTR_W = (SUPER_ENTRIES > 1) ? $clog2(SUPER_ENTRIES) : 1;
    // 单条主阵列 BRAM 负载位宽: {tag[TAG_BITS-1:0], asid[7:0], global, is_coalesced, ppn[43:0], perm[5:0], sub_valid[3:0]}
    localparam int ENTRY_W  = TAG_BITS + 8 + 1 + 1 + 44 + 6 + 4; // 默认 83 bit

    // 显式吸收页内偏移低 12 位
    logic [11:0] unused_req_va_lo;
    logic [11:0] unused_sfence_va_lo;
    assign unused_req_va_lo    = req_va_i[11:0];
    assign unused_sfence_va_lo = sfence_va_i[11:0];

    // ------------------------------------------------------------------------
    // 小规模 FF 状态阵列（仅 256-bit valid + 192-bit Tree-PLRU）
    // ------------------------------------------------------------------------
    logic [WAYS-1:0]     stlb_valid_q [SETS];
    logic [2:0]          plru_q       [SETS];

    // ------------------------------------------------------------------------
    // 2MB / 1GB 大页与巨页全相联旁路表（避免大页跨组别名）
    // ------------------------------------------------------------------------
    logic                sp_valid_q   [SUPER_ENTRIES];
    logic [17:0]         sp_tag_q     [SUPER_ENTRIES]; // VA[38:21]
    logic [7:0]          sp_asid_q    [SUPER_ENTRIES];
    logic                sp_global_q  [SUPER_ENTRIES];
    logic [1:0]          sp_pg_size_q [SUPER_ENTRIES];
    logic [43:0]         sp_ppn_q     [SUPER_ENTRIES];
    logic [5:0]          sp_perm_q    [SUPER_ENTRIES];
    logic [SP_PTR_W-1:0] sp_repl_ptr_q;

    // ------------------------------------------------------------------------
    // 同步查表流水寄存器（Stage 0: BRAM 读 -> Stage 1: 比对 -> Stage 2: resp_*_q 输出）
    // ------------------------------------------------------------------------
    logic                lu_valid_q;
    logic [26:0]         lu_vpn_q; // VA[38:12]
    logic [7:0]          lu_asid_q;
    logic [2:0]          lu_plru_q;
    logic [WAYS-1:0]     lu_way_valid_q;

    // 同步查表输出寄存器
    logic                resp_valid_q;
    logic                resp_hit_q;
    logic [24:0]         resp_tag_q;
    logic [7:0]          resp_asid_q;
    logic                resp_global_q;
    logic [1:0]          resp_pg_size_q;
    logic                resp_is_coalesced_q;
    logic [3:0]          resp_sub_valid_q;
    logic [43:0]         resp_ppn_q;
    logic [5:0]          resp_perm_q;

    // ------------------------------------------------------------------------
    // sfence.vma 顺序扫组状态机寄存器（按 ASID 冲刷，1 拍 BRAM 读 + 1 拍比对清除）
    // ------------------------------------------------------------------------
    logic                sfence_busy_q;
    logic                sfence_sweep_q;
    logic                sf_sweep_d1_valid_q;
    logic [SET_BITS-1:0] sf_sweep_d1_set_q;
    logic [7:0]          sfence_sweep_asid_q;
    logic [SET_BITS-1:0] sfence_sweep_set_q;

    // 按 VA 冲刷两拍流水寄存器（首拍 BRAM 读目标组 4 路，次拍并行比对并更新 valid/BRAM sub_valid）
    logic                sfence_va_pending_q;
    logic [SET_BITS-1:0] sf_va_set_q;
    logic [TAG_BITS-1:0] sf_va_tag_q;
    logic [1:0]          sf_va_sub_q;
    logic                sf_va_asid_en_q;
    logic [7:0]          sf_va_asid_q;
    logic [WAYS-1:0]     sf_way_valid_q;

    // 4KB 主阵列回填两拍流水寄存器（首拍 BRAM 读目标组 4 路，次拍完成去重与 BRAM/FF 写回）
    logic                rf_pending_q;
    logic [SET_BITS-1:0] rf_set_q;
    logic [TAG_BITS-1:0] rf_tag_hi_q;
    logic [7:0]          rf_asid_q;
    logic                rf_global_q;
    logic                rf_coal_q;
    logic [3:0]          rf_sub_q;
    logic [43:0]         rf_ppn_q;
    logic [5:0]          rf_perm_q;
    logic [2:0]          rf_plru_q;
    logic [WAYS-1:0]     rf_way_valid_q;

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
    // 每路独立 Simple Dual-Port 同步 Block RAM（无复位，干净推断 RAMB36E1/RAMB18E1）
    // ------------------------------------------------------------------------
    logic                ram_rd_en;
    logic [SET_BITS-1:0] ram_raddr;
    logic [WAYS-1:0]     ram_we;
    logic [SET_BITS-1:0] ram_waddr;
    logic [ENTRY_W-1:0]  ram_wdata   [WAYS];
    logic [ENTRY_W-1:0]  ram_rdata_q [WAYS];

    logic [SET_BITS-1:0] req_set;
    logic [SET_BITS-1:0] refill_set;
    logic [TAG_BITS-1:0] refill_tag_hi;
    logic [SET_BITS-1:0] sfence_va_set;

    assign req_set       = req_va_i[14 + SET_BITS - 1 : 14];
    assign refill_set    = refill_tag_i[SET_BITS-1:0];
    assign refill_tag_hi = refill_tag_i[24:SET_BITS];
    assign sfence_va_set = sfence_va_i[14 + SET_BITS - 1 : 14];

    // BRAM 读端口仲裁（sfence 按 VA > sfence 按 ASID 扫组 > 正常查表 / 4KB 回填）
    always_comb begin
        ram_rd_en = 1'b0;
        ram_raddr = '0;
        if (sfence_valid_i) begin
            if (sfence_va_valid_i) begin
                ram_rd_en = 1'b1;
                ram_raddr = sfence_va_set;
            end
        end else if (sfence_va_pending_q) begin
            ram_rd_en = 1'b0;
            ram_raddr = '0;
        end else if (sfence_sweep_q) begin
            ram_rd_en = 1'b1;
            ram_raddr = sfence_sweep_set_q;
        end else if (!sf_sweep_d1_valid_q) begin
            if (req_valid_i) begin
                ram_rd_en = 1'b1;
                ram_raddr = req_set;
            end else if (refill_valid_i && (refill_pg_size_i == mmu_pkg::PG_4K)) begin
                ram_rd_en = 1'b1;
                ram_raddr = refill_set;
            end
        end
    end

    genvar gw;
    generate
        for (gw = 0; gw < WAYS; gw++) begin : gen_stlb_way_ram
            (* ram_style = "block" *) logic [ENTRY_W-1:0] way_ram [0:SETS-1];
            logic [ENTRY_W-1:0] way_rdata_q;

            always_ff @(posedge clk) begin
                if (ram_rd_en) begin
                    way_rdata_q <= way_ram[ram_raddr];
                end
                if (ram_we[gw]) begin
                    way_ram[ram_waddr] <= ram_wdata[gw];
                end
            end

            assign ram_rdata_q[gw] = way_rdata_q;
        end
    endgenerate

    // 解包各路 BRAM 同步读出数据
    logic [3:0]          rd_sub    [WAYS];
    logic [5:0]          rd_perm   [WAYS];
    logic [43:0]         rd_ppn    [WAYS];
    logic                rd_coal   [WAYS];
    logic                rd_global [WAYS];
    logic [7:0]          rd_asid   [WAYS];
    logic [TAG_BITS-1:0] rd_tag    [WAYS];

    always_comb begin
        for (int w = 0; w < WAYS; w++) begin
            rd_sub[w]    = ram_rdata_q[w][3:0];
            rd_perm[w]   = ram_rdata_q[w][9:4];
            rd_ppn[w]    = ram_rdata_q[w][53:10];
            rd_coal[w]   = ram_rdata_q[w][54];
            rd_global[w] = ram_rdata_q[w][55];
            rd_asid[w]   = ram_rdata_q[w][63:56];
            rd_tag[w]    = ram_rdata_q[w][63 + TAG_BITS : 64];
        end
    end

    // ------------------------------------------------------------------------
    // Stage 1 查表比对逻辑（基于 BRAM 读出寄存器与锁存的 lu_*_q）
    // ------------------------------------------------------------------------
    logic [SET_BITS-1:0]      lu_set;
    logic [TAG_BITS-1:0]      lu_tag;
    logic [1:0]               lu_sub;
    logic [WAYS-1:0]          way_hit;
    logic [SUPER_ENTRIES-1:0] sp_hit;
    logic                     comb_main_hit;
    logic                     comb_sp_hit;
    logic [1:0]               comb_hit_way;
    logic [24:0]              comb_tag;
    logic [7:0]               comb_asid;
    logic                     comb_global;
    logic [1:0]               comb_pg_size;
    logic                     comb_is_coalesced;
    logic [3:0]               comb_sub_valid;
    logic [43:0]              comb_ppn;
    logic [5:0]               comb_perm;

    logic [TAG_BITS-1:0]      main_tag_or;
    logic [7:0]               main_asid_or;
    logic                     main_global_or;
    logic                     main_coal_or;
    logic [3:0]               main_sub_or;
    logic [43:0]              main_ppn_or;
    logic [5:0]               main_perm_or;
    logic [17:0]              sp_tag_or;
    logic [7:0]               sp_asid_or;
    logic                     sp_global_or;
    logic [1:0]               sp_pg_size_or;
    logic [43:0]              sp_ppn_or;
    logic [5:0]               sp_perm_or;

    assign lu_sub = lu_vpn_q[1:0];
    assign lu_set = lu_vpn_q[2 + SET_BITS - 1 : 2];
    assign lu_tag = lu_vpn_q[26 : 2 + SET_BITS];

    always_comb begin
        // 1. 主阵列 4 路并行比对（BRAM 读出仅 4 路，零 64-to-1 复用）
        for (int w = 0; w < WAYS; w++) begin
            logic asid_ok;
            logic tag_ok;
            logic sub_ok;
            asid_ok    = rd_global[w] || (rd_asid[w] == lu_asid_q);
            tag_ok     = (rd_tag[w] == lu_tag);
            sub_ok     = rd_sub[w][lu_sub];
            way_hit[w] = lu_way_valid_q[w] && sub_ok && asid_ok && tag_ok;
        end

        // 2. 大页/巨页旁路表并行比对
        for (int s = 0; s < SUPER_ENTRIES; s++) begin
            logic asid_ok;
            logic hi_ok;
            logic lo_ok;
            logic tag_ok;
            asid_ok   = sp_global_q[s] || (sp_asid_q[s] == lu_asid_q);
            hi_ok     = (sp_tag_q[s][17:9] == lu_vpn_q[26:18]);
            lo_ok     = (sp_pg_size_q[s] == mmu_pkg::PG_1G) || (sp_tag_q[s][8:0] == lu_vpn_q[17:9]);
            tag_ok    = hi_ok && lo_ok;
            sp_hit[s] = sp_valid_q[s] && asid_ok && tag_ok;
        end

        comb_main_hit  = |way_hit;
        comb_sp_hit    = |sp_hit;
        comb_hit_way   = {way_hit[3] | way_hit[2], way_hit[3] | way_hit[1]};

        main_tag_or    = '0;
        main_asid_or   = 8'd0;
        main_global_or = 1'b0;
        main_coal_or   = 1'b0;
        main_sub_or    = 4'b0000;
        main_ppn_or    = 44'd0;
        main_perm_or   = 6'd0;
        for (int w = 0; w < WAYS; w++) begin
            if (way_hit[w]) begin
                main_tag_or    = main_tag_or    | rd_tag[w];
                main_asid_or   = main_asid_or   | rd_asid[w];
                main_global_or = main_global_or | rd_global[w];
                main_coal_or   = main_coal_or   | rd_coal[w];
                main_sub_or    = main_sub_or    | rd_sub[w];
                main_ppn_or    = main_ppn_or    | rd_ppn[w];
                main_perm_or   = main_perm_or   | rd_perm[w];
            end
        end

        sp_tag_or     = 18'd0;
        sp_asid_or    = 8'd0;
        sp_global_or  = 1'b0;
        sp_pg_size_or = 2'd0;
        sp_ppn_or     = 44'd0;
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
            comb_tag          = {main_tag_or, lu_set};
            comb_asid         = main_asid_or;
            comb_global       = main_global_or;
            comb_pg_size      = mmu_pkg::PG_4K;
            comb_is_coalesced = main_coal_or;
            comb_sub_valid    = main_sub_or;
            comb_ppn          = main_ppn_or;
            comb_perm         = main_perm_or;
        end else if (comb_sp_hit) begin
            comb_tag          = {sp_tag_or, 7'd0};
            comb_asid         = sp_asid_or;
            comb_global       = sp_global_or;
            comb_pg_size      = sp_pg_size_or;
            comb_is_coalesced = 1'b0;
            comb_sub_valid    = 4'b1111;
            comb_ppn          = sp_ppn_or;
            comb_perm         = sp_perm_or;
        end else begin
            comb_tag          = lu_vpn_q[26:2];
            comb_asid         = 8'd0;
            comb_global       = 1'b0;
            comb_pg_size      = mmu_pkg::PG_4K;
            comb_is_coalesced = 1'b0;
            comb_sub_valid    = 4'b0000;
            comb_ppn          = 44'd0;
            comb_perm         = 6'd0;
        end
    end

    // ------------------------------------------------------------------------
    // 回填去重、按 VA 冲刷子页更新与 BRAM 写端口控制
    // ------------------------------------------------------------------------
    logic                     eff_refill_coalesced;
    logic [3:0]               eff_refill_sub_valid;
    logic [WAYS-1:0]          refill_way_kill;
    logic [WAYS-1:0]          refill_way_sub_upd;
    logic [3:0]               refill_way_next_sub [WAYS];
    logic [1:0]               refill_victim_way;
    logic [3:0]               way_inv_vec;
    logic [WAYS-1:0]          sf_va_way_kill;
    logic [WAYS-1:0]          sf_va_way_sub_upd;
    logic [3:0]               sf_va_way_next_sub [WAYS];
    logic [SUPER_ENTRIES-1:0] sp_dedup_kill;
    logic                     sp_found_free;
    logic [SP_PTR_W-1:0]      sp_victim_idx;

    assign eff_refill_coalesced = (ENABLE_TLB_COALESCING != 0) ? refill_is_coalesced_i : 1'b0;
    assign eff_refill_sub_valid = (refill_pg_size_i == mmu_pkg::PG_4K) ? refill_sub_valid_i : 4'b1111;

    always_comb begin
        // 1. 主阵列回填第 2 拍：基于 BRAM 读出的 4 路元数据并行去重与选路
        for (int w = 0; w < WAYS; w++) begin
            logic       asid_ov;
            logic       tag_ov;
            logic [3:0] rem_sub;

            asid_ov                = 1'b0;
            tag_ov                 = 1'b0;
            rem_sub                = rd_sub[w];
            refill_way_kill[w]     = 1'b0;
            refill_way_sub_upd[w]  = 1'b0;
            refill_way_next_sub[w] = rd_sub[w];

            if (rf_way_valid_q[w]) begin
                asid_ov = rd_global[w] || rf_global_q || (rd_asid[w] == rf_asid_q);
                tag_ov  = (rd_tag[w] == rf_tag_hi_q);
                if (asid_ov && tag_ov) begin
                    rem_sub                = rd_sub[w] & (~rf_sub_q);
                    refill_way_next_sub[w] = rem_sub;
                    if (rem_sub == 4'b0000) begin
                        refill_way_kill[w] = 1'b1;
                    end else begin
                        refill_way_sub_upd[w] = 1'b1;
                    end
                end
            end
        end

        // 2. 按 VA 冲刷第 2 拍：基于 BRAM 读出的 4 路元数据计算有效位清除或子页位图回写
        for (int w = 0; w < WAYS; w++) begin
            logic       asid_match;
            logic       tag_match;
            logic [3:0] masked_sub;

            asid_match            = 1'b0;
            tag_match             = 1'b0;
            masked_sub            = rd_sub[w];
            sf_va_way_kill[w]     = 1'b0;
            sf_va_way_sub_upd[w]  = 1'b0;
            sf_va_way_next_sub[w] = rd_sub[w];

            if (sf_way_valid_q[w]) begin
                asid_match = (!sf_va_asid_en_q) || (!rd_global[w] && (rd_asid[w] == sf_va_asid_q));
                tag_match  = (rd_tag[w] == sf_va_tag_q);
                if (asid_match && tag_match) begin
                    masked_sub            = rd_sub[w] & ~(4'b0001 << sf_va_sub_q);
                    sf_va_way_next_sub[w] = masked_sub;
                    if (masked_sub == 4'b0000) begin
                        sf_va_way_kill[w] = 1'b1;
                    end else begin
                        sf_va_way_sub_upd[w] = 1'b1;
                    end
                end
            end
        end

        // 牺牲路选择
        way_inv_vec = {
            !rf_way_valid_q[3],
            !rf_way_valid_q[2],
            !rf_way_valid_q[1],
            !rf_way_valid_q[0]
        };
        casez (way_inv_vec)
            4'b???1: refill_victim_way = 2'd0;
            4'b??10: refill_victim_way = 2'd1;
            4'b?100: refill_victim_way = 2'd2;
            4'b1000: refill_victim_way = 2'd3;
            default: refill_victim_way = plru_pick_victim(rf_plru_q);
        endcase

        // 3. 大页/巨页旁路表去重与槽位选择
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

    // BRAM 写端口控制（按 VA 局部子页清除 或 4KB 回填第 2 拍）
    logic               sf_va_wr_active;
    logic               rf_wr_active;
    logic [ENTRY_W-1:0] rf_new_entry;

    assign sf_va_wr_active = !sfence_valid_i && sfence_va_pending_q;
    assign rf_wr_active    = !sfence_valid_i && !sfence_va_pending_q &&
                             !sfence_sweep_q && !sf_sweep_d1_valid_q && rf_pending_q;
    assign rf_new_entry    = {rf_tag_hi_q, rf_asid_q, rf_global_q, rf_coal_q, rf_ppn_q, rf_perm_q, rf_sub_q};
    assign ram_waddr       = sf_va_wr_active ? sf_va_set_q : rf_set_q;

    always_comb begin
        for (int w = 0; w < WAYS; w++) begin
            ram_we[w]    = 1'b0;
            ram_wdata[w] = rf_new_entry;
            if (sf_va_wr_active) begin
                if (sf_va_way_sub_upd[w]) begin
                    ram_we[w]    = 1'b1;
                    ram_wdata[w] = {ram_rdata_q[w][ENTRY_W-1:4], sf_va_way_next_sub[w]};
                end
            end else if (rf_wr_active) begin
                if (refill_victim_way == 2'(w)) begin
                    ram_we[w]    = 1'b1;
                    ram_wdata[w] = rf_new_entry;
                end else if (refill_way_sub_upd[w]) begin
                    ram_we[w]    = 1'b1;
                    ram_wdata[w] = {ram_rdata_q[w][ENTRY_W-1:4], refill_way_next_sub[w]};
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // 时序主逻辑：同步查表流水、PLRU 更新、回填与 sfence.vma 冲刷
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lu_valid_q          <= 1'b0;
            lu_vpn_q            <= 27'd0;
            lu_asid_q           <= 8'd0;
            lu_plru_q           <= 3'b000;
            lu_way_valid_q      <= '0;

            resp_valid_q        <= 1'b0;
            resp_hit_q          <= 1'b0;
            resp_tag_q          <= 25'd0;
            resp_asid_q         <= 8'd0;
            resp_global_q       <= 1'b0;
            resp_pg_size_q      <= mmu_pkg::PG_4K;
            resp_is_coalesced_q <= 1'b0;
            resp_sub_valid_q    <= 4'b0000;
            resp_ppn_q          <= 44'd0;
            resp_perm_q         <= 6'd0;

            sfence_busy_q       <= 1'b0;
            sfence_sweep_q      <= 1'b0;
            sf_sweep_d1_valid_q <= 1'b0;
            sf_sweep_d1_set_q   <= '0;
            sfence_sweep_asid_q <= 8'd0;
            sfence_sweep_set_q  <= '0;

            sfence_va_pending_q <= 1'b0;
            sf_va_set_q         <= '0;
            sf_va_tag_q         <= '0;
            sf_va_sub_q         <= 2'd0;
            sf_va_asid_en_q     <= 1'b0;
            sf_va_asid_q        <= 8'd0;
            sf_way_valid_q      <= '0;

            rf_pending_q        <= 1'b0;
            rf_set_q            <= '0;
            rf_tag_hi_q         <= '0;
            rf_asid_q           <= 8'd0;
            rf_global_q         <= 1'b0;
            rf_coal_q           <= 1'b0;
            rf_sub_q            <= 4'b0000;
            rf_ppn_q            <= 44'd0;
            rf_perm_q           <= 6'd0;
            rf_plru_q           <= 3'b000;
            rf_way_valid_q      <= '0;

            plru_upd_valid_q    <= 1'b0;
            plru_upd_set_q      <= '0;
            plru_upd_way_q      <= 2'd0;
            plru_upd_old_q      <= 3'b000;
            sp_repl_ptr_q       <= '0;

            for (int st = 0; st < SETS; st++) begin
                plru_q[st]       <= 3'b000;
                stlb_valid_q[st] <= '0;
            end

            for (int s = 0; s < SUPER_ENTRIES; s++) begin
                sp_valid_q[s]   <= 1'b0;
                sp_tag_q[s]     <= 18'd0;
                sp_asid_q[s]    <= 8'd0;
                sp_global_q[s]  <= 1'b0;
                sp_pg_size_q[s] <= mmu_pkg::PG_2M;
                sp_ppn_q[s]     <= 44'd0;
                sp_perm_q[s]    <= 6'd0;
            end
        end else begin
            // 默认拉低响应脉冲与延迟 PLRU 写使能
            resp_valid_q     <= 1'b0;
            plru_upd_valid_q <= 1'b0;

            // 1. 优先处理新的 sfence.vma 请求（取消在途查表与回填流水级）
            if (sfence_valid_i) begin
                lu_valid_q          <= 1'b0;
                rf_pending_q        <= 1'b0;
                sfence_sweep_q      <= 1'b0;
                sf_sweep_d1_valid_q <= 1'b0;
                sfence_va_pending_q <= 1'b0;

                if (sfence_va_valid_i) begin
                    // 按 VA 冲刷第 1 拍：BRAM 同步读目标组 4 路 + 立即清除大页旁路表
                    sfence_busy_q       <= 1'b1;
                    sfence_va_pending_q <= 1'b1;
                    sf_va_set_q         <= sfence_va_set;
                    sf_va_tag_q         <= sfence_va_i[38 : 14 + SET_BITS];
                    sf_va_sub_q         <= sfence_va_i[13:12];
                    sf_va_asid_en_q     <= sfence_asid_valid_i;
                    sf_va_asid_q        <= sfence_asid_i;
                    sf_way_valid_q      <= stlb_valid_q[sfence_va_set];

                    for (int s = 0; s < SUPER_ENTRIES; s++) begin
                        if (sp_valid_q[s]) begin
                            logic asid_match;
                            logic va_match;
                            asid_match = (!sfence_asid_valid_i) ||
                                         (!sp_global_q[s] && (sp_asid_q[s] == sfence_asid_i));
                            if (sp_pg_size_q[s] == mmu_pkg::PG_1G) begin
                                va_match = (sp_tag_q[s][17:9] == sfence_va_i[38:30]);
                            end else begin
                                va_match = (sp_tag_q[s] == sfence_va_i[38:21]);
                            end
                            if (asid_match && va_match) begin
                                sp_valid_q[s] <= 1'b0;
                            end
                        end
                    end
                end else if (!sfence_asid_valid_i) begin
                    // 全局冲刷：直接 1 拍清零 256-bit FF 有效位（零 BRAM 扫组开销）
                    sfence_busy_q <= 1'b0;
                    for (int st = 0; st < SETS; st++) begin
                        stlb_valid_q[st] <= '0;
                    end
                    for (int s = 0; s < SUPER_ENTRIES; s++) begin
                        sp_valid_q[s] <= 1'b0;
                    end
                end else begin
                    // 按 ASID 冲刷：立即清除大页旁路表，并启动主阵列流水扫组（BRAM 读 1 组/拍）
                    for (int s = 0; s < SUPER_ENTRIES; s++) begin
                        if (sp_valid_q[s] && !sp_global_q[s] && (sp_asid_q[s] == sfence_asid_i)) begin
                            sp_valid_q[s] <= 1'b0;
                        end
                    end
                    sfence_busy_q       <= 1'b1;
                    sfence_sweep_q      <= 1'b1;
                    sf_sweep_d1_valid_q <= 1'b0;
                    sfence_sweep_asid_q <= sfence_asid_i;
                    sfence_sweep_set_q  <= '0;
                end
            end else if (sfence_va_pending_q) begin
                // 按 VA 冲刷第 2 拍：清除子页全部失效的路，局部子页更新由 ram_we 同步写回 BRAM
                sfence_va_pending_q <= 1'b0;
                sfence_busy_q       <= 1'b0;
                for (int w = 0; w < WAYS; w++) begin
                    if (sf_va_way_kill[w]) begin
                        stlb_valid_q[sf_va_set_q][w] <= 1'b0;
                    end
                end
            end else if (sfence_sweep_q || sf_sweep_d1_valid_q) begin
                // 2. 按 ASID 流水扫组冲刷：Stage 1 对上一拍 BRAM 读出的 4 路比对清除
                if (sf_sweep_d1_valid_q) begin
                    for (int w = 0; w < WAYS; w++) begin
                        if (stlb_valid_q[sf_sweep_d1_set_q][w] &&
                            !rd_global[w] && (rd_asid[w] == sfence_sweep_asid_q)) begin
                            stlb_valid_q[sf_sweep_d1_set_q][w] <= 1'b0;
                        end
                    end
                end

                // Stage 0 推进下一组 BRAM 读地址
                if (sfence_sweep_q) begin
                    sf_sweep_d1_valid_q <= 1'b1;
                    sf_sweep_d1_set_q   <= sfence_sweep_set_q;
                    if (sfence_sweep_set_q == SET_BITS'(SETS - 1)) begin
                        sfence_sweep_q <= 1'b0;
                    end else begin
                        sfence_sweep_set_q <= sfence_sweep_set_q + SET_BITS'(1);
                    end
                end else begin
                    sf_sweep_d1_valid_q <= 1'b0;
                    sfence_busy_q       <= 1'b0;
                end
            end else begin
                // 3. 正常运行态：查表流水、PLRU 更新与回填
                // Stage 1: 处理上一拍 BRAM 读出的查表比对并寄存输出
                if (lu_valid_q) begin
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
                        plru_upd_set_q   <= lu_set;
                        plru_upd_way_q   <= comb_hit_way;
                        plru_upd_old_q   <= lu_plru_q;
                    end
                end

                // Stage 0: 接收新查表请求（同步触发 BRAM 读）
                if (req_valid_i) begin
                    lu_valid_q     <= 1'b1;
                    lu_vpn_q       <= req_va_i[38:12];
                    lu_asid_q      <= satp_asid_i;
                    lu_plru_q      <= plru_q[req_set];
                    lu_way_valid_q <= stlb_valid_q[req_set];
                end else begin
                    lu_valid_q <= 1'b0;
                end

                // 延迟 1 拍回写命中组的 PLRU
                if (plru_upd_valid_q) begin
                    plru_q[plru_upd_set_q] <= plru_update_mru(plru_upd_old_q, plru_upd_way_q);
                end

                // 主阵列回填第 2 拍：更新 valid 与 PLRU（BRAM 负载与去重子页由 ram_we 同步写入）
                if (rf_pending_q) begin
                    rf_pending_q <= 1'b0;
                    for (int w = 0; w < WAYS; w++) begin
                        if (refill_way_kill[w]) begin
                            stlb_valid_q[rf_set_q][w] <= 1'b0;
                        end
                    end

                    stlb_valid_q[rf_set_q][refill_victim_way] <= 1'b1;
                    plru_q[rf_set_q] <= plru_update_mru(rf_plru_q, refill_victim_way);
                end

                // 接收回填请求
                if (refill_valid_i) begin
                    if (refill_pg_size_i == mmu_pkg::PG_4K) begin
                        // 主阵列回填第 1 拍：BRAM 同步读目标组 4 路，锁存新表项参数与 valid
                        rf_pending_q   <= 1'b1;
                        rf_set_q       <= refill_set;
                        rf_tag_hi_q    <= refill_tag_hi;
                        rf_asid_q      <= refill_asid_i;
                        rf_global_q    <= refill_global_i;
                        rf_coal_q      <= eff_refill_coalesced;
                        rf_sub_q       <= eff_refill_sub_valid;
                        rf_ppn_q       <= refill_ppn_i;
                        rf_perm_q      <= refill_perm_i;
                        rf_plru_q      <= plru_q[refill_set];
                        rf_way_valid_q <= stlb_valid_q[refill_set];
                    end else begin
                        // 大页/巨页旁路表去重并写入
                        for (int s = 0; s < SUPER_ENTRIES; s++) begin
                            if (sp_dedup_kill[s]) begin
                                sp_valid_q[s] <= 1'b0;
                            end
                        end

                        sp_valid_q[sp_victim_idx]   <= 1'b1;
                        sp_tag_q[sp_victim_idx]     <= refill_tag_i[24:7];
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
    // 输出端口连续赋值（全部直接来自 FF）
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
