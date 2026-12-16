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
// 文件名: mmu_pkg.svh
// 描述  : Alkaid RISC-V Sv39 / Sv32 多页并行合并 MMU 公共常量、位域定义与权限检查函数包
//         - Sv39 (XLEN=64 默认): 支持 4KB 单页、16KB 4页合并簇、2MB 大页与 1GB 巨页
//         - Sv32 (XLEN=32 / ALKAID_ENABLE_MMU_SV32): 支持 4KB 单页、16KB 4页合并簇与 4MB 大页
// ============================================================================

`ifndef ALKAID_MMU_PKG_SVH
`define ALKAID_MMU_PKG_SVH

package mmu_pkg;

    // ------------------------------------------------------------------------
    // 编译期默认分页模式选择（支持通过模块参数 SV32_MODE 覆盖）
    //   - 定义 ALKAID_ENABLE_MMU_SV32 或 XLEN==32 时默认启用 Sv32
    //   - 默认（含 XLEN==64 / ALKAID_ENABLE_MMU_SV39）保持 Sv39
    // ------------------------------------------------------------------------
`ifdef ALKAID_ENABLE_MMU_SV32
    localparam bit MMU_DEFAULT_SV32 = 1'b1;
`elsif XLEN
    localparam bit MMU_DEFAULT_SV32 = (`XLEN == 32) ? 1'b1 : 1'b0;
`else
    localparam bit MMU_DEFAULT_SV32 = 1'b0;
`endif

    // ------------------------------------------------------------------------
    // 特权级编码（与 RISC-V 特权规范一致）
    // ------------------------------------------------------------------------
    localparam logic [1:0] PRIV_U = 2'b00; // 用户态 (User Mode)
    localparam logic [1:0] PRIV_S = 2'b01; // 监管态 (Supervisor Mode)
    localparam logic [1:0] PRIV_M = 2'b11; // 机器态 (Machine Mode)

    // ------------------------------------------------------------------------
    // 访存类型编码
    // ------------------------------------------------------------------------
    localparam logic [1:0] ACC_FETCH = 2'b00; // 取指访问
    localparam logic [1:0] ACC_LOAD  = 2'b01; // 读访问 (Load)
    localparam logic [1:0] ACC_STORE = 2'b10; // 写访问 (Store)
    localparam logic [1:0] ACC_AMO   = 2'b11; // 原子读改写 (AMO: 需同时满足 R+W+D)

    // ------------------------------------------------------------------------
    // TLB 页大小编码
    // ------------------------------------------------------------------------
    localparam logic [1:0] PG_4K = 2'b00; // 4KB 单页 或 16KB 4页合并簇
    localparam logic [1:0] PG_2M = 2'b01; // Sv39: 2MB 大页 (Megapage, L1 叶表项)
    localparam logic [1:0] PG_4M = 2'b01; // Sv32: 4MB 大页 (Megapage, L1 叶表项)
    localparam logic [1:0] PG_1G = 2'b10; // Sv39: 1GB 巨页 (Gigapage, L2 叶表项)

    // ------------------------------------------------------------------------
    // SATP 寄存器常量 (RV64 Sv39 / RV32 Sv32)
    // ------------------------------------------------------------------------
    localparam logic [3:0] SATP_MODE_SV39 = 4'd8; // RV64 Sv39 三级页表分页模式 (satp[63:60])
    localparam logic       SATP_MODE_SV32 = 1'b1; // RV32 Sv32 二级页表分页模式 (satp[31])

    // ------------------------------------------------------------------------
    // PTE 标志位索引（Sv32 与 Sv39 低 8 位完全一致）
    // ------------------------------------------------------------------------
    localparam int PTE_V = 0; // Valid: 表项有效
    localparam int PTE_R = 1; // Read: 可读
    localparam int PTE_W = 2; // Write: 可写
    localparam int PTE_X = 3; // Execute: 可执行
    localparam int PTE_U = 4; // User: 用户态可访问
    localparam int PTE_G = 5; // Global: 全局映射（跨 ASID 共享）
    localparam int PTE_A = 6; // Accessed: 已访问位
    localparam int PTE_D = 7; // Dirty: 已修改位

    // ------------------------------------------------------------------------
    // TLB 权限向量 perm[5:0] = {D, A, U, X, W, R} 位索引
    // ------------------------------------------------------------------------
    localparam int PERM_R = 0;
    localparam int PERM_W = 1;
    localparam int PERM_X = 2;
    localparam int PERM_U = 3;
    localparam int PERM_A = 4;
    localparam int PERM_D = 5;

    // ------------------------------------------------------------------------
    // 同步异常原因码 (mcause / scause)
    // ------------------------------------------------------------------------
    localparam logic [3:0] CAUSE_INST_ACCESS_FAULT  = 4'd1;  // 取指访问故障
    localparam logic [3:0] CAUSE_LOAD_ACCESS_FAULT  = 4'd5;  // 读访问故障
    localparam logic [3:0] CAUSE_STORE_ACCESS_FAULT = 4'd7;  // 写/AMO 访问故障
    localparam logic [3:0] CAUSE_INST_PAGE_FAULT    = 4'd12; // 取指页故障
    localparam logic [3:0] CAUSE_LOAD_PAGE_FAULT    = 4'd13; // 读页故障
    localparam logic [3:0] CAUSE_STORE_PAGE_FAULT   = 4'd15; // 写/AMO 页故障

    // ------------------------------------------------------------------------
    // Sv39 规范虚拟地址检查: VA[63:39] 必须等于 VA[38] 的符号扩展
    // 输入为 va_hi = VA[63:38]（26 位）
    // ------------------------------------------------------------------------
    function automatic logic is_canonical_va(input logic [25:0] va_hi);
        return (va_hi[25:1] == {25{va_hi[0]}});
    endfunction

    // ------------------------------------------------------------------------
    // 从 64 位 Sv39 PTE 提取 6 位权限向量 {D, A, U, X, W, R}
    // ------------------------------------------------------------------------
    function automatic logic [5:0] pte_to_perm(input logic [63:0] pte);
        return {pte[PTE_D], pte[PTE_A], pte[PTE_U], pte[PTE_X], pte[PTE_W], pte[PTE_R]};
    endfunction

    // ------------------------------------------------------------------------
    // 从 32 位 Sv32 PTE 提取 6 位权限向量 {D, A, U, X, W, R}
    // ------------------------------------------------------------------------
    function automatic logic [5:0] pte32_to_perm(input logic [31:0] pte);
        return {pte[PTE_D], pte[PTE_A], pte[PTE_U], pte[PTE_X], pte[PTE_W], pte[PTE_R]};
    endfunction

    // ------------------------------------------------------------------------
    // Sv39 PTE 基本格式合法性检查:
    //   1) V == 1
    //   2) 保留位 PTE[63:54] == 0
    //   3) 不允许 R == 0 && W == 1
    // ------------------------------------------------------------------------
    function automatic logic is_pte_valid_format(input logic [63:0] pte);
        logic rsvd_zero;
        logic rw_legal;
        rsvd_zero = (pte[63:54] == 10'd0);
        rw_legal  = !(pte[PTE_R] == 1'b0 && pte[PTE_W] == 1'b1);
        return pte[PTE_V] && rsvd_zero && rw_legal;
    endfunction

    // ------------------------------------------------------------------------
    // Sv32 PTE 基本格式合法性检查:
    //   1) V == 1
    //   2) 不允许 R == 0 && W == 1 (Sv32 无高位保留位)
    // ------------------------------------------------------------------------
    function automatic logic is_pte32_valid_format(input logic [31:0] pte);
        logic rw_legal;
        rw_legal = !(pte[PTE_R] == 1'b0 && pte[PTE_W] == 1'b1);
        return pte[PTE_V] && rw_legal;
    endfunction

    // ------------------------------------------------------------------------
    // 判断是否为合法 Sv39 叶表项 (R == 1 || X == 1)
    // ------------------------------------------------------------------------
    function automatic logic is_pte_leaf(input logic [63:0] pte);
        return is_pte_valid_format(pte) && (pte[PTE_R] || pte[PTE_X]);
    endfunction

    // ------------------------------------------------------------------------
    // 判断是否为合法 Sv32 叶表项 (R == 1 || X == 1)
    // ------------------------------------------------------------------------
    function automatic logic is_pte32_leaf(input logic [31:0] pte);
        return is_pte32_valid_format(pte) && (pte[PTE_R] || pte[PTE_X]);
    endfunction

    // ------------------------------------------------------------------------
    // 判断是否为合法 Sv39 指针表项 (非叶表项: R == 0 && W == 0 && X == 0)
    // ------------------------------------------------------------------------
    function automatic logic is_pte_pointer(input logic [63:0] pte);
        return is_pte_valid_format(pte) && !pte[PTE_R] && !pte[PTE_W] && !pte[PTE_X];
    endfunction

    // ------------------------------------------------------------------------
    // 判断是否为合法 Sv32 指针表项 (非叶表项: R == 0 && W == 0 && X == 0)
    // ------------------------------------------------------------------------
    function automatic logic is_pte32_pointer(input logic [31:0] pte);
        return is_pte32_valid_format(pte) && !pte[PTE_R] && !pte[PTE_W] && !pte[PTE_X];
    endfunction

    // ------------------------------------------------------------------------
    // Sv39 / Sv32 权限与 A/D 位检查
    // 返回 1'b1 表示允许访问，1'b0 表示触发对应类型的页故障
    // ------------------------------------------------------------------------
    function automatic logic check_perm(
        input logic [5:0] perm,
        input logic [1:0] eff_priv,
        input logic [1:0] acc_type,
        input logic       sum,
        input logic       mxr
    );
        logic p_r, p_w, p_x, p_u, p_a, p_d;
        logic priv_ok;
        logic type_ok;

        p_r = perm[PERM_R];
        p_w = perm[PERM_W];
        p_x = perm[PERM_X];
        p_u = perm[PERM_U];
        p_a = perm[PERM_A];
        p_d = perm[PERM_D];

        // 1. 软件 A/D 策略: A 位必须为 1
        if (!p_a) begin
            return 1'b0;
        end

        // 2. 特权级与 U/SUM 权限检查
        if (eff_priv == PRIV_U) begin
            priv_ok = p_u;
        end else if (eff_priv == PRIV_S) begin
            if (acc_type == ACC_FETCH) begin
                // S 态严禁执行 U 态页面（与 SUM 无关）
                priv_ok = !p_u;
            end else begin
                // S 态访问 U 态数据页必须置位 mstatus.SUM
                priv_ok = (!p_u) || sum;
            end
        end else begin
            // M 态直通不会进入此函数，兜底放行
            priv_ok = 1'b1;
        end

        // 3. 访问类型与 R/W/X/D/MXR 检查
        case (acc_type)
            ACC_FETCH: type_ok = p_x;
            ACC_LOAD:  type_ok = p_r || (mxr && p_x);
            ACC_STORE: type_ok = p_w && p_d;
            ACC_AMO:   type_ok = (p_r || (mxr && p_x)) && p_w && p_d;
            default:   type_ok = 1'b0;
        endcase

        return priv_ok && type_ok;
    endfunction

    // ------------------------------------------------------------------------
    // 根据访存类型返回对应的页故障异常码
    // ------------------------------------------------------------------------
    function automatic logic [3:0] page_fault_cause(input logic [1:0] acc_type);
        case (acc_type)
            ACC_FETCH: return CAUSE_INST_PAGE_FAULT;
            ACC_LOAD:  return CAUSE_LOAD_PAGE_FAULT;
            ACC_STORE: return CAUSE_STORE_PAGE_FAULT;
            ACC_AMO:   return CAUSE_STORE_PAGE_FAULT;
            default:   return CAUSE_LOAD_PAGE_FAULT;
        endcase
    endfunction

    // ------------------------------------------------------------------------
    // 根据访存类型返回对应的物理访问故障异常码
    // ------------------------------------------------------------------------
    function automatic logic [3:0] access_fault_cause(input logic [1:0] acc_type);
        case (acc_type)
            ACC_FETCH: return CAUSE_INST_ACCESS_FAULT;
            ACC_LOAD:  return CAUSE_LOAD_ACCESS_FAULT;
            ACC_STORE: return CAUSE_STORE_ACCESS_FAULT;
            ACC_AMO:   return CAUSE_STORE_ACCESS_FAULT;
            default:   return CAUSE_LOAD_ACCESS_FAULT;
        endcase
    endfunction

    // ------------------------------------------------------------------------
    // Sv39: 56 位物理地址拼接（支持 4KB 合并页、4KB 非对齐单页、2MB 大页、1GB 巨页）
    // 输入 va_lo = VA[29:0]（30 位，覆盖 1GB 巨页偏移）
    // ------------------------------------------------------------------------
    function automatic logic [55:0] assemble_pa(
        input logic [43:0] ppn,
        input logic [29:0] va_lo,
        input logic [1:0]  pg_size,
        input logic        is_coalesced
    );
        case (pg_size)
            PG_4K: begin
                if (is_coalesced) begin
                    return {ppn[43:2], va_lo[13:12], va_lo[11:0]};
                end else begin
                    return {ppn[43:0], va_lo[11:0]};
                end
            end
            PG_2M:   return {ppn[43:9],  va_lo[20:12], va_lo[11:0]};
            PG_1G:   return {ppn[43:18], va_lo[29:12], va_lo[11:0]};
            default: return {ppn[43:0],  va_lo[11:0]};
        endcase
    endfunction

    // ------------------------------------------------------------------------
    // Sv32: 34 位物理地址拼接（支持 4KB 合并页、4KB 非对齐单页、4MB 大页）
    // 输入 ppn = 22 位 {PPN[1] (12b), PPN[0] (10b)}，va_lo = VA[21:0]（22 位）
    // ------------------------------------------------------------------------
    function automatic logic [33:0] assemble_pa_sv32(
        input logic [21:0] ppn,
        input logic [21:0] va_lo,
        input logic [1:0]  pg_size,
        input logic        is_coalesced
    );
        case (pg_size)
            PG_4K: begin
                if (is_coalesced) begin
                    return {ppn[21:2], va_lo[13:12], va_lo[11:0]};
                end else begin
                    return {ppn[21:0], va_lo[11:0]};
                end
            end
            PG_4M:   return {ppn[21:10], va_lo[21:12], va_lo[11:0]};
            default: return {ppn[21:0],  va_lo[11:0]};
        endcase
    endfunction

endpackage

`endif // ALKAID_MMU_PKG_SVH
