// ============================================================================
// 文件名: tb_mmu_unit.cpp
// 描述  : Alkaid Sv39 多页并行合并 TLB & PTW 独立 Verilator C++ 定向测试平台
//         内置 64-bit AXI4 Read Slave 稀疏页表内存模型与全套功能/A-B 性能验证
// ============================================================================

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <unordered_map>
#include <vector>

#include "Vmmu_top.h"
#include "verilated.h"

#ifndef COALESCING_MODE
#define COALESCING_MODE 1
#endif

// ----------------------------------------------------------------------------
// Sv39 常量定义
// ----------------------------------------------------------------------------
static constexpr uint8_t PRIV_U = 0;
static constexpr uint8_t PRIV_S = 1;
static constexpr uint8_t PRIV_M = 3;

static constexpr uint8_t ACC_FETCH = 0;
static constexpr uint8_t ACC_LOAD  = 1;
static constexpr uint8_t ACC_STORE = 2;
static constexpr uint8_t ACC_AMO   = 3;

static constexpr uint64_t PTE_V = (1ULL << 0);
static constexpr uint64_t PTE_R = (1ULL << 1);
static constexpr uint64_t PTE_W = (1ULL << 2);
static constexpr uint64_t PTE_X = (1ULL << 3);
static constexpr uint64_t PTE_U = (1ULL << 4);
static constexpr uint64_t PTE_G = (1ULL << 5);
static constexpr uint64_t PTE_A = (1ULL << 6);
static constexpr uint64_t PTE_D = (1ULL << 7);

static constexpr uint8_t CAUSE_LOAD_ACCESS_FAULT  = 5;
static constexpr uint8_t CAUSE_INST_PAGE_FAULT    = 12;
static constexpr uint8_t CAUSE_LOAD_PAGE_FAULT    = 13;
static constexpr uint8_t CAUSE_STORE_PAGE_FAULT   = 15;

static inline uint64_t make_satp(uint8_t mode, uint16_t asid, uint64_t ppn) {
    return ((uint64_t)(mode & 0xF) << 60) |
           ((uint64_t)(asid & 0xFFFF) << 44) |
           (ppn & ((1ULL << 44) - 1));
}

static inline uint64_t make_pte(uint64_t ppn, uint64_t flags, uint64_t rsvd = 0) {
    return ((rsvd & 0x3FFULL) << 54) |
           ((ppn & ((1ULL << 44) - 1)) << 10) |
           (flags & 0x3FFULL);
}

// ----------------------------------------------------------------------------
// 64-bit AXI4 Read Slave 内存与页表构造器
// ----------------------------------------------------------------------------
struct AxiMem {
    std::unordered_map<uint64_t, uint64_t> mem; // addr (8-byte aligned) -> 64-bit data
    std::unordered_map<uint64_t, uint8_t>  err; // addr -> non-zero rresp (SLVERR=2)

    bool     active      = false;
    uint64_t araddr      = 0;
    uint8_t  arlen       = 0;
    uint8_t  beat        = 0;
    int      latency_cnt = 0;
    int      read_lat    = 1;

    // 统计信息
    uint64_t total_ar_reqs  = 0;
    uint64_t total_4beat_ar = 0;
    uint64_t total_r_beats  = 0;

    void clear() {
        mem.clear();
        err.clear();
        active = false;
        total_ar_reqs = 0;
        total_4beat_ar = 0;
        total_r_beats = 0;
    }

    void write64(uint64_t pa, uint64_t val) {
        mem[pa & ~7ULL] = val;
    }

    void inject_err(uint64_t pa, uint8_t rresp = 2) {
        err[pa & ~7ULL] = rresp;
    }

    uint64_t read64(uint64_t pa) const {
        auto it = mem.find(pa & ~7ULL);
        return (it == mem.end()) ? 0ULL : it->second;
    }

    uint8_t read_err(uint64_t pa) const {
        auto it = err.find(pa & ~7ULL);
        return (it == err.end()) ? 0 : it->second;
    }

    // 映射 1GB 巨页 (L2 叶表项)
    void map_1g(uint64_t root_ppn, uint64_t va, uint64_t ppn, uint64_t flags) {
        uint64_t vpn2 = (va >> 30) & 0x1FFULL;
        write64((root_ppn << 12) + vpn2 * 8ULL, make_pte(ppn, flags));
    }

    // 映射 2MB 大页 (L1 叶表项)
    void map_2m(uint64_t root_ppn, uint64_t l1_ppn, uint64_t va, uint64_t ppn, uint64_t flags) {
        uint64_t vpn2 = (va >> 30) & 0x1FFULL;
        uint64_t vpn1 = (va >> 21) & 0x1FFULL;
        write64((root_ppn << 12) + vpn2 * 8ULL, make_pte(l1_ppn, PTE_V));
        write64((l1_ppn << 12) + vpn1 * 8ULL, make_pte(ppn, flags));
    }

    // 映射 4KB 页 (L0 叶表项)
    void map_4k(uint64_t root_ppn, uint64_t l1_ppn, uint64_t l0_ppn,
                uint64_t va, uint64_t ppn, uint64_t flags, uint64_t rsvd = 0) {
        uint64_t vpn2 = (va >> 30) & 0x1FFULL;
        uint64_t vpn1 = (va >> 21) & 0x1FFULL;
        uint64_t vpn0 = (va >> 12) & 0x1FFULL;
        write64((root_ppn << 12) + vpn2 * 8ULL, make_pte(l1_ppn, PTE_V));
        write64((l1_ppn << 12) + vpn1 * 8ULL, make_pte(l0_ppn, PTE_V));
        write64((l0_ppn << 12) + vpn0 * 8ULL, make_pte(ppn, flags, rsvd));
    }
};

// ----------------------------------------------------------------------------
// 性能计数器快照
// ----------------------------------------------------------------------------
struct PerfCounters {
    uint64_t itlb_hit        = 0;
    uint64_t itlb_miss       = 0;
    uint64_t dtlb_hit        = 0;
    uint64_t dtlb_miss       = 0;
    uint64_t stlb_hit        = 0;
    uint64_t stlb_miss       = 0;
    uint64_t ptw_req         = 0;
    uint64_t coalesced_fills = 0;

    void reset() {
        itlb_hit = itlb_miss = dtlb_hit = dtlb_miss = 0;
        stlb_hit = stlb_miss = ptw_req = coalesced_fills = 0;
    }
};

struct TransResult {
    bool     fault       = false;
    uint8_t  fault_cause = 0;
    uint64_t pa          = 0;
    int      cycles      = 0;
};

// ----------------------------------------------------------------------------
// 仿真驱动器封装
// ----------------------------------------------------------------------------
struct MmuHarness {
    Vmmu_top*    dut = nullptr;
    AxiMem       axi;
    PerfCounters perf;
    uint64_t     cycle = 0;
    int          fail_count = 0;

    MmuHarness() {
        dut = new Vmmu_top();
        reset();
    }

    ~MmuHarness() {
        delete dut;
    }

    void clear_inputs() {
        dut->cur_priv_i          = PRIV_S;
        dut->satp_i              = 0;
        dut->mstatus_mprv_i      = 0;
        dut->mstatus_mpp_i       = PRIV_S;
        dut->mstatus_sum_i       = 0;
        dut->mstatus_mxr_i       = 0;
        dut->sfence_valid_i      = 0;
        dut->sfence_va_valid_i   = 0;
        dut->sfence_va_i         = 0;
        dut->sfence_asid_valid_i = 0;
        dut->sfence_asid_i       = 0;
        dut->ifu_req_valid_i     = 0;
        dut->ifu_req_va_i        = 0;
        dut->lsu_req_valid_i     = 0;
        dut->lsu_req_va_i        = 0;
        dut->lsu_req_acc_type_i  = ACC_LOAD;
        dut->m_axi_arready_i     = 0;
        dut->m_axi_rid_i         = 0;
        dut->m_axi_rdata_i       = 0;
        dut->m_axi_rresp_i       = 0;
        dut->m_axi_rlast_i       = 0;
        dut->m_axi_rvalid_i      = 0;
    }

    void reset() {
        clear_inputs();
        dut->clk   = 0;
        dut->rst_n = 0;
        for (int i = 0; i < 4; i++) {
            dut->clk = 1; dut->eval();
            dut->clk = 0; dut->eval();
        }
        dut->rst_n = 1;
        dut->eval();
        axi.active = false;
        perf.reset();
        cycle = 0;
    }

    // 推进 1 个时钟周期（含 AXI4 从设备响应与性能计数采样）
    void tick() {
        // 先评估组合逻辑
        dut->m_axi_arready_i = axi.active ? 0 : 1;
        if (axi.active && axi.latency_cnt == 0) {
            uint64_t beat_addr = axi.araddr + (uint64_t)axi.beat * 8ULL;
            dut->m_axi_rvalid_i = 1;
            dut->m_axi_rdata_i  = axi.read64(beat_addr);
            dut->m_axi_rresp_i  = axi.read_err(beat_addr);
            dut->m_axi_rlast_i  = (axi.beat == axi.arlen) ? 1 : 0;
            dut->m_axi_rid_i    = 0;
        } else {
            dut->m_axi_rvalid_i = 0;
            dut->m_axi_rdata_i  = 0;
            dut->m_axi_rresp_i  = 0;
            dut->m_axi_rlast_i  = 0;
        }
        dut->eval();

        // 在时钟上升沿前采样 AXI 握手和性能计数器脉冲
        bool ar_hs = dut->m_axi_arvalid_o && dut->m_axi_arready_i;
        bool r_hs  = dut->m_axi_rvalid_i  && dut->m_axi_rready_o;
        uint64_t sampled_araddr  = dut->m_axi_araddr_o;
        uint8_t  sampled_arlen   = dut->m_axi_arlen_o;
        uint8_t  sampled_arsize  = dut->m_axi_arsize_o;
        uint8_t  sampled_arburst = dut->m_axi_arburst_o;

        if (dut->perf_itlb_hit_o)        perf.itlb_hit++;
        if (dut->perf_itlb_miss_o)       perf.itlb_miss++;
        if (dut->perf_dtlb_hit_o)        perf.dtlb_hit++;
        if (dut->perf_dtlb_miss_o)       perf.dtlb_miss++;
        if (dut->perf_stlb_hit_o)        perf.stlb_hit++;
        if (dut->perf_stlb_miss_o)       perf.stlb_miss++;
        if (dut->perf_ptw_req_o)         perf.ptw_req++;
        if (dut->perf_coalesced_fills_o) perf.coalesced_fills++;

        // 上升沿
        dut->clk = 1;
        dut->eval();

        // 更新 AXI Slave 状态
        if (ar_hs) {
            if (sampled_arsize != 3 || sampled_arburst != 1) {
                std::fprintf(stderr, "[AXI_ERR] Unexpected arsize=%u arburst=%u\n",
                             sampled_arsize, sampled_arburst);
                fail_count++;
            }
            if (sampled_arlen == 3 && (sampled_araddr & 0x1FULL) != 0) {
                std::fprintf(stderr, "[AXI_ERR] 4-beat burst not 32B aligned: 0x%lx\n",
                             (unsigned long)sampled_araddr);
                fail_count++;
            }
            axi.active      = true;
            axi.araddr      = sampled_araddr;
            axi.arlen       = sampled_arlen;
            axi.beat        = 0;
            axi.latency_cnt = axi.read_lat;
            axi.total_ar_reqs++;
            if (sampled_arlen == 3) axi.total_4beat_ar++;
        } else if (axi.active) {
            if (axi.latency_cnt > 0) {
                axi.latency_cnt--;
            } else if (r_hs) {
                axi.total_r_beats++;
                if (axi.beat == axi.arlen) {
                    axi.active = false;
                } else {
                    axi.beat++;
                }
            }
        }

        // 下降沿
        dut->clk = 0;
        dut->eval();
        cycle++;
    }

    // 执行一次 sfence.vma 并等待扫组完成
    void do_sfence(bool va_valid, uint64_t va, bool asid_valid, uint8_t asid) {
        dut->sfence_valid_i      = 1;
        dut->sfence_va_valid_i   = va_valid ? 1 : 0;
        dut->sfence_va_i         = va;
        dut->sfence_asid_valid_i = asid_valid ? 1 : 0;
        dut->sfence_asid_i       = asid;
        tick();
        dut->sfence_valid_i      = 0;
        dut->sfence_va_valid_i   = 0;
        dut->sfence_asid_valid_i = 0;

        int guard = 0;
        while (dut->sfence_busy_o && guard < 200) {
            tick();
            guard++;
        }
        if (guard >= 200) {
            std::fprintf(stderr, "[ERR] sfence_busy_o timeout!\n");
            fail_count++;
        }
    }

    // 发起单次 LSU 地址转换直到 resp_valid_o 拉高
    TransResult lsu_translate(uint64_t va, uint8_t acc_type) {
        TransResult res;
        dut->lsu_req_valid_i    = 1;
        dut->lsu_req_va_i       = va;
        dut->lsu_req_acc_type_i = acc_type;
        dut->eval();

        int guard = 0;
        while (!dut->lsu_resp_valid_o && guard < 100) {
            tick();
            guard++;
        }
        res.cycles      = guard;
        res.fault       = dut->lsu_resp_fault_o != 0;
        res.fault_cause = dut->lsu_resp_fault_cause_o;
        res.pa          = dut->lsu_resp_pa_o;
        if (guard >= 100) {
            std::fprintf(stderr, "[ERR] LSU translate timeout for VA=0x%lx\n", (unsigned long)va);
            fail_count++;
        }
        // 消耗 1 拍以记录 hit 脉冲并撤销请求
        tick();
        dut->lsu_req_valid_i = 0;
        dut->eval();
        return res;
    }

    // 发起单次 IFU 地址转换直到 resp_valid_o 拉高
    TransResult ifu_translate(uint64_t va) {
        TransResult res;
        dut->ifu_req_valid_i = 1;
        dut->ifu_req_va_i    = va;
        dut->eval();

        int guard = 0;
        while (!dut->ifu_resp_valid_o && guard < 100) {
            tick();
            guard++;
        }
        res.cycles      = guard;
        res.fault       = dut->ifu_resp_fault_o != 0;
        res.fault_cause = dut->ifu_resp_fault_cause_o;
        res.pa          = dut->ifu_resp_pa_o;
        if (guard >= 100) {
            std::fprintf(stderr, "[ERR] IFU translate timeout for VA=0x%lx\n", (unsigned long)va);
            fail_count++;
        }
        tick();
        dut->ifu_req_valid_i = 0;
        dut->eval();
        return res;
    }

    void check(bool cond, const char* msg) {
        if (!cond) {
            std::fprintf(stderr, "  [FAIL] %s\n", msg);
            fail_count++;
        }
    }
};

// ----------------------------------------------------------------------------
// 定向测试集（COALESCING_MODE == 1 运行全套功能测试 + A/B 基准）
// ----------------------------------------------------------------------------
static void run_directed_tests(MmuHarness& h) {
    const uint64_t ROOT_PPN = 0x80000ULL;
    const uint64_t L1_PPN   = 0x80001ULL;
    const uint64_t L0_PPN   = 0x80002ULL;
    const uint64_t RWAD     = PTE_V | PTE_R | PTE_W | PTE_A | PTE_D;
    const uint64_t RXAD     = PTE_V | PTE_R | PTE_X | PTE_A | PTE_D;

    // ========================================================================
    // T1: 4 页自动合并 + L1/L2 合并表项保留验证
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->cur_priv_i = PRIV_S;
        h.dut->satp_i     = make_satp(8, 1, ROOT_PPN);

        // 映射 16KB 对齐连续 4 页: VA 0x0000_0000 .. 0x0000_3FFF -> PPN 0x90000..0x90003
        for (uint64_t k = 0; k < 4; k++) {
            h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, k << 12, 0x90000ULL + k, RWAD);
        }
        // 另映射 16 个不同 16KB 簇用于驱逐 L1 DTLB (16 项)
        for (uint64_t c = 1; c <= 16; c++) {
            h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, c << 14, 0x91000ULL + (c << 2), RWAD);
        }

        h.perf.reset();
        auto r0 = h.lsu_translate(0x00000123ULL, ACC_LOAD);
        h.check(!r0.fault && r0.pa == 0x90000123ULL, "T1.1 page0 PA mismatch");
        h.check(h.perf.ptw_req == 1 && h.perf.coalesced_fills == 1, "T1.1 expected 1 PTW + 1 coalesced fill");
        h.check(h.axi.total_4beat_ar == 1, "T1.1 expected 1 L0 4-beat AXI burst");

        // 同簇后 3 页全部 0 周期 L1 命中，零新增 PTW
        auto r1 = h.lsu_translate(0x00001456ULL, ACC_LOAD);
        auto r2 = h.lsu_translate(0x00002789ULL, ACC_STORE);
        auto r3 = h.lsu_translate(0x00003ABCULL, ACC_LOAD);
        h.check(!r1.fault && r1.pa == 0x90001456ULL && r1.cycles == 0, "T1.2 page1 0-cycle L1 hit");
        h.check(!r2.fault && r2.pa == 0x90002789ULL && r2.cycles == 0, "T1.2 page2 0-cycle L1 hit");
        h.check(!r3.fault && r3.pa == 0x90003ABCULL && r3.cycles == 0, "T1.2 page3 0-cycle L1 hit");
        h.check(h.perf.ptw_req == 1 && h.perf.dtlb_hit == 3, "T1.2 expected still 1 PTW and 3 L1 hits");

        // 驱逐 L1 DTLB 后访问 page2 -> 命中 L2 STLB (0 新增 PTW)，且回填完整合并项使 page3 随后 0 周期命中 L1
        for (uint64_t c = 1; c <= 16; c++) {
            (void)h.lsu_translate(c << 14, ACC_LOAD);
        }
        uint64_t ptw_before = h.perf.ptw_req;
        uint64_t stlb_hit_before = h.perf.stlb_hit;
        auto r2_l2 = h.lsu_translate(0x00002111ULL, ACC_LOAD);
        auto r3_l1 = h.lsu_translate(0x00003222ULL, ACC_LOAD);
        h.check(!r2_l2.fault && r2_l2.pa == 0x90002111ULL, "T1.3 L2 STLB hit PA");
        h.check(h.perf.ptw_req == ptw_before && h.perf.stlb_hit == stlb_hit_before + 1, "T1.3 L2 STLB hit 0 PTW");
        h.check(!r3_l1.fault && r3_l1.pa == 0x90003222ULL && r3_l1.cycles == 0, "T1.3 L2->L1 coalesced refill hit");
        std::printf("[PASS] T1: 4-Page Automatic Coalescing & L2->L1 Coalesced Refill\n");
    }

    // ========================================================================
    // T2: 部分合并（2 页连续，第 3 页无效，第 4 页权限不同）
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->cur_priv_i = PRIV_S;
        h.dut->satp_i     = make_satp(8, 1, ROOT_PPN);

        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00004000ULL, 0x90004ULL, RWAD); // sub 0: RWAD
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00005000ULL, 0x90005ULL, RWAD); // sub 1: RWAD (连续)
        // sub 2 (0x6000): V=0 无效
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00007000ULL, 0x90007ULL, PTE_V | PTE_R | PTE_A); // sub 3: 仅 R

        h.perf.reset();
        auto r0 = h.lsu_translate(0x00004010ULL, ACC_LOAD);
        auto r1 = h.lsu_translate(0x00005020ULL, ACC_LOAD);
        h.check(!r0.fault && r0.pa == 0x90004010ULL, "T2.1 sub0 PA");
        h.check(!r1.fault && r1.pa == 0x90005020ULL && r1.cycles == 0, "T2.1 sub1 coalesced 0-cycle hit");
        h.check(h.perf.ptw_req == 1 && h.perf.coalesced_fills == 1, "T2.1 1 PTW partial coalesce");

        auto r2 = h.lsu_translate(0x00006030ULL, ACC_LOAD);
        h.check(r2.fault && r2.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T2.2 sub2 invalid page fault");

        auto r3 = h.lsu_translate(0x00007040ULL, ACC_LOAD);
        h.check(!r3.fault && r3.pa == 0x90007040ULL, "T2.3 sub3 RO page load ok");
        auto r3_st = h.lsu_translate(0x00007040ULL, ACC_STORE);
        h.check(r3_st.fault && r3_st.fault_cause == CAUSE_STORE_PAGE_FAULT && r3_st.cycles == 0,
                "T2.3 sub3 RO store fault 0-cycle");

        // 确认 sub0/sub1 未被 sub3 覆盖，依然 0 周期命中
        auto r0_again = h.lsu_translate(0x00004088ULL, ACC_STORE);
        h.check(!r0_again.fault && r0_again.pa == 0x90004088ULL && r0_again.cycles == 0, "T2.4 sub0 preserved");
        std::printf("[PASS] T2: Partial Coalescing (2 contiguous + 1 invalid + 1 diff perm)\n");
    }

    // ========================================================================
    // T3: 同组同标签 4 路非连续物理页共存（L1 与 L2 均零多命中冲突）
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->cur_priv_i = PRIV_S;
        h.dut->satp_i     = make_satp(8, 1, ROOT_PPN);

        const uint64_t ppns[4] = {0xA0003ULL, 0xB0012ULL, 0xC0021ULL, 0xD0030ULL};
        for (uint64_t k = 0; k < 4; k++) {
            h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00008000ULL + (k << 12), ppns[k], RWAD);
        }
        // 16 个驱逐页（不同组，驱逐 L1 但不驱逐 L2 的 Set 2）
        for (uint64_t c = 0; c < 16; c++) {
            uint64_t ev_va = 0x00040000ULL + (c << 14); // Set 16..31
            h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, ev_va, 0xE0000ULL + (c << 2), RWAD);
        }

        h.perf.reset();
        for (uint64_t k = 0; k < 4; k++) {
            auto r = h.lsu_translate(0x00008000ULL + (k << 12) + 0x55ULL, ACC_LOAD);
            h.check(!r.fault && r.pa == ((ppns[k] << 12) | 0x55ULL), "T3.1 initial non-contig fill");
        }
        h.check(h.perf.ptw_req == 4 && h.perf.coalesced_fills == 0, "T3.1 4 PTWs, 0 coalesced");

        // 4 个子页在 L1 中全部 0 周期命中
        for (uint64_t k = 0; k < 4; k++) {
            auto r = h.lsu_translate(0x00008000ULL + (k << 12) + 0xAAULL, ACC_LOAD);
            h.check(!r.fault && r.pa == ((ppns[k] << 12) | 0xAAULL) && r.cycles == 0, "T3.2 L1 4-way coexistence hit");
        }

        // 驱逐 L1 后，验证 L2 STLB 同组 4 路全部命中且 0 新增 PTW
        for (uint64_t c = 0; c < 16; c++) {
            (void)h.lsu_translate(0x00040000ULL + (c << 14), ACC_LOAD);
        }
        uint64_t ptw_before = h.perf.ptw_req;
        uint64_t stlb_before = h.perf.stlb_hit;
        for (uint64_t k = 0; k < 4; k++) {
            auto r = h.lsu_translate(0x00008000ULL + (k << 12) + 0xCCULL, ACC_LOAD);
            h.check(!r.fault && r.pa == ((ppns[k] << 12) | 0xCCULL), "T3.3 L2 4-way coexistence PA");
        }
        h.check(h.perf.ptw_req == ptw_before && h.perf.stlb_hit == stlb_before + 4,
                "T3.3 all 4 non-contig ways hit in L2 STLB");
        std::printf("[PASS] T3: Same-Set Same-Tag 4-Way Non-Contiguous Coexistence (L1 & L2)\n");
    }

    // ========================================================================
    // T4: 非对齐 4KB 单页兜底 (PPN[1:0] != VPN[1:0])
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->cur_priv_i = PRIV_S;
        h.dut->satp_i     = make_satp(8, 1, ROOT_PPN);

        // VPN[1:0] == 2'b00，但 PPN[1:0] == 2'b11（非自然对齐）
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00010000ULL, 0x95003ULL, RWAD);
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00011000ULL, 0x95004ULL, RWAD);

        h.perf.reset();
        auto r0 = h.lsu_translate(0x00010777ULL, ACC_LOAD);
        h.check(!r0.fault && r0.pa == 0x95003777ULL, "T4.1 unaligned 4KB PA");
        h.check(h.perf.ptw_req == 1 && h.perf.coalesced_fills == 0, "T4.1 no coalescing on unaligned");

        // 兄弟页不能误命中
        auto r1 = h.lsu_translate(0x00011888ULL, ACC_LOAD);
        h.check(!r1.fault && r1.pa == 0x95004888ULL && h.perf.ptw_req == 2, "T4.2 sibling did not false-hit");
        std::printf("[PASS] T4: Unaligned 4KB Single-Page Fallback\n");
    }

    // ========================================================================
    // T5: 2MB 大页与 1GB 巨页翻译 + 未对齐大页故障
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->cur_priv_i = PRIV_S;
        h.dut->satp_i     = make_satp(8, 1, ROOT_PPN);

        // 合法 2MB 大页: VA 0x0020_0000 -> PPN 0x80200 (PPN[8:0]==0)
        h.axi.map_2m(ROOT_PPN, L1_PPN, 0x00200000ULL, 0x80200ULL, RWAD);
        // 合法 1GB 巨页: VA 0x4000_0000 -> PPN 0xC0000 (PPN[17:0]==0)
        h.axi.map_1g(ROOT_PPN, 0x40000000ULL, 0xC0000ULL, RWAD);
        // 非法未对齐 2MB 大页: PPN[8:0]=1
        h.axi.map_2m(ROOT_PPN, L1_PPN, 0x00400000ULL, 0x80401ULL, RWAD);
        // 非法未对齐 1GB 巨页: PPN[17:0]=1
        h.axi.map_1g(ROOT_PPN, 0x80000000ULL, 0x40001ULL, RWAD);

        h.perf.reset();
        auto m0 = h.lsu_translate(0x00200123ULL, ACC_LOAD);
        auto m1 = h.lsu_translate(0x003F5678ULL, ACC_LOAD); // 跨 2MB 内不同 VA[19:14] 组
        h.check(!m0.fault && m0.pa == 0x80200123ULL, "T5.1 2MB base PA");
        h.check(!m1.fault && m1.pa == 0x803F5678ULL && m1.cycles == 0, "T5.1 2MB offset L1 hit");
        h.check(h.perf.ptw_req == 1, "T5.1 only 1 PTW for 2MB");

        auto g0 = h.lsu_translate(0x40000456ULL, ACC_LOAD);
        auto g1 = h.lsu_translate(0x7ABC1234ULL, ACC_LOAD); // 跨 1GB 内高位偏移
        h.check(!g0.fault && g0.pa == 0xC0000456ULL, "T5.2 1GB base PA");
        h.check(!g1.fault && g1.pa == 0xFABC1234ULL && g1.cycles == 0, "T5.2 1GB offset L1 hit");
        h.check(h.perf.ptw_req == 2, "T5.2 only 1 PTW for 1GB");

        auto bad2m = h.lsu_translate(0x00400000ULL, ACC_LOAD);
        auto bad1g = h.lsu_translate(0x80000000ULL, ACC_LOAD);
        h.check(bad2m.fault && bad2m.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T5.3 misaligned 2MB fault");
        h.check(bad1g.fault && bad1g.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T5.3 misaligned 1GB fault");
        std::printf("[PASS] T5: 2MB Megapage & 1GB Gigapage + Misaligned Superpage Faults\n");
    }

    // ========================================================================
    // T6: ASID 隔离与全部 4 种 sfence.vma 精确冲刷模式
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->cur_priv_i = PRIV_S;

        const uint64_t ROOT1 = 0x81000ULL, L1_1 = 0x81001ULL, L0_1 = 0x81002ULL;
        const uint64_t ROOT2 = 0x82000ULL, L1_2 = 0x82001ULL, L0_2 = 0x82002ULL;

        // ASID 1: 4 页合并簇 VA 0x0..0x3FFF -> PPN 0x91000..0x91003; Global 页 VA 0x10000 -> PPN 0x99000
        for (uint64_t k = 0; k < 4; k++) {
            h.axi.map_4k(ROOT1, L1_1, L0_1, k << 12, 0x91000ULL + k, RWAD);
        }
        h.axi.map_4k(ROOT1, L1_1, L0_1, 0x10000ULL, 0x99000ULL, RWAD | PTE_G);

        // ASID 2: 同 VA 0x0..0x3FFF -> PPN 0x92000..0x92003
        for (uint64_t k = 0; k < 4; k++) {
            h.axi.map_4k(ROOT2, L1_2, L0_2, k << 12, 0x92000ULL + k, RWAD);
        }

        h.perf.reset();
        // 填充 ASID 1（用户页 + 全局页）与 ASID 2
        h.dut->satp_i = make_satp(8, 1, ROOT1);
        auto a1 = h.lsu_translate(0x00000000ULL, ACC_LOAD);
        auto ag = h.lsu_translate(0x00010000ULL, ACC_LOAD);
        h.check(!a1.fault && a1.pa == 0x91000000ULL, "T6.1 ASID1 fill");
        h.check(!ag.fault && ag.pa == 0x99000000ULL, "T6.1 Global fill");

        h.dut->satp_i = make_satp(8, 2, ROOT2);
        auto a2 = h.lsu_translate(0x00000000ULL, ACC_LOAD);
        h.check(!a2.fault && a2.pa == 0x92000000ULL, "T6.1 ASID2 fill");
        // ASID 2 下访问 Global 页应 0 周期命中（跨 ASID 共享）
        auto ag2 = h.lsu_translate(0x00010000ULL, ACC_LOAD);
        h.check(!ag2.fault && ag2.pa == 0x99000000ULL && ag2.cycles == 0, "T6.1 Global hit under ASID2");

        // 模式 3: sfence.vma va=0x1000, asid=1 -> 仅清 ASID1 的 sub-page 1，保留 sub-page 0 与 ASID2
        h.axi.map_4k(ROOT1, L1_1, L0_1, 0x00001000ULL, 0x9A001ULL, RWAD); // 修改页表验证重走 PTW
        h.do_sfence(true, 0x00001000ULL, true, 1);

        h.dut->satp_i = make_satp(8, 1, ROOT1);
        auto a1_p0 = h.lsu_translate(0x00000000ULL, ACC_LOAD);
        h.check(!a1_p0.fault && a1_p0.pa == 0x91000000ULL && a1_p0.cycles == 0, "T6.2 mode3 keeps sibling sub0");
        auto a1_p1 = h.lsu_translate(0x00001000ULL, ACC_LOAD);
        h.check(!a1_p1.fault && a1_p1.pa == 0x9A001000ULL && a1_p1.cycles > 0, "T6.2 mode3 invalidated sub1");

        h.dut->satp_i = make_satp(8, 2, ROOT2);
        auto a2_p1 = h.lsu_translate(0x00001000ULL, ACC_LOAD);
        h.check(!a2_p1.fault && a2_p1.pa == 0x92001000ULL && a2_p1.cycles == 0, "T6.2 mode3 keeps ASID2");

        // 模式 1: sfence.vma 0, asid=2 -> 清 ASID2，保留 ASID1 和 Global
        h.do_sfence(false, 0, true, 2);
        auto ag2_after = h.lsu_translate(0x00010000ULL, ACC_LOAD);
        h.check(!ag2_after.fault && ag2_after.pa == 0x99000000ULL && ag2_after.cycles == 0, "T6.3 mode1 keeps Global");
        uint64_t ptw_pre = h.perf.ptw_req;
        auto a2_refill = h.lsu_translate(0x00000000ULL, ACC_LOAD);
        h.check(!a2_refill.fault && h.perf.ptw_req == ptw_pre + 1, "T6.3 mode1 flushed ASID2");

        // 模式 2: sfence.vma va=0x10000, asid=0 -> 清除含 Global 在内的目标 VA
        h.axi.map_4k(ROOT1, L1_1, L0_1, 0x10000ULL, 0x9B000ULL, RWAD | PTE_G);
        h.do_sfence(true, 0x00010000ULL, false, 0);
        h.dut->satp_i = make_satp(8, 1, ROOT1);
        auto ag_new = h.lsu_translate(0x00010000ULL, ACC_LOAD);
        h.check(!ag_new.fault && ag_new.pa == 0x9B000000ULL && ag_new.cycles > 0, "T6.4 mode2 flushed Global VA");

        // 模式 0: sfence.vma 0, 0 -> 全局清零
        h.do_sfence(false, 0, false, 0);
        ptw_pre = h.perf.ptw_req;
        auto ag_after_all = h.lsu_translate(0x00010000ULL, ACC_LOAD);
        h.check(!ag_after_all.fault && h.perf.ptw_req == ptw_pre + 1, "T6.5 mode0 flushed all");
        std::printf("[PASS] T6: ASID Isolation & All 4 sfence.vma Modes\n");
    }

    // ========================================================================
    // T7: 权限检查 (SUM, MXR, MPRV+MPP, AMO R+W+D, A/D 故障, 非规范 VA, 非法 PTE, AXI 错误)
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->satp_i = make_satp(8, 1, ROOT_PPN);

        // 页 0x0000: S-only RWAD
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x0000ULL, 0xA1000ULL, RWAD);
        // 页 0x1000: U-page RXAD+W
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x1000ULL, 0xA1001ULL, RWAD | PTE_X | PTE_U);
        // 页 0x2000: X-only (R=0, X=1, A=1)
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x2000ULL, 0xA1002ULL, PTE_V | PTE_X | PTE_A);
        // 页 0x3000: R+W+A, D=0
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x3000ULL, 0xA1003ULL, PTE_V | PTE_R | PTE_W | PTE_A);
        // 页 0x4000: A=0
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x4000ULL, 0xA1004ULL, PTE_V | PTE_R | PTE_W);
        // 页 0x5000: R=0, W=1 (非法组合)
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x5000ULL, 0xA1005ULL, PTE_V | PTE_W | PTE_A | PTE_D);
        // 页 0x6000: 保留位非零
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x6000ULL, 0xA1006ULL, RWAD, 1ULL);
        // 页 0x7000: R-only (无 W，测 AMO 故障)
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x7000ULL, 0xA1007ULL, PTE_V | PTE_R | PTE_A | PTE_D);
        // 页 0x8000: AXI 总线错误 (SLVERR)
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x8000ULL, 0xA1008ULL, RWAD);
        h.axi.inject_err((L0_PPN << 12) + 8ULL * 8ULL, 2);

        // 1) M-mode bypass (MPRV=0)
        h.dut->cur_priv_i     = PRIV_M;
        h.dut->mstatus_mprv_i = 0;
        auto bm = h.lsu_translate(0x12345678ULL, ACC_LOAD);
        h.check(!bm.fault && bm.pa == 0x12345678ULL && bm.cycles == 0, "T7.1 M-mode bypass");

        // 2) M-mode with MPRV=1, MPP=S -> LSU translates, IFU bypasses
        h.dut->mstatus_mprv_i = 1;
        h.dut->mstatus_mpp_i  = PRIV_S;
        auto mprv_lsu = h.lsu_translate(0x00000010ULL, ACC_LOAD);
        auto mprv_ifu = h.ifu_translate(0x00000010ULL);
        h.check(!mprv_lsu.fault && mprv_lsu.pa == 0xA1000010ULL, "T7.2 MPRV=1 LSU translates");
        h.check(!mprv_ifu.fault && mprv_ifu.pa == 0x00000010ULL && mprv_ifu.cycles == 0, "T7.2 MPRV=1 IFU bypasses");
        h.dut->mstatus_mprv_i = 0;

        // 3) SUM 检查 & S-mode 执行 U 页禁止
        h.dut->cur_priv_i    = PRIV_S;
        h.dut->mstatus_sum_i = 0;
        auto s_u_no_sum = h.lsu_translate(0x1000ULL, ACC_LOAD);
        h.check(s_u_no_sum.fault && s_u_no_sum.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T7.3 SUM=0 S load U fault");
        h.dut->mstatus_sum_i = 1;
        auto s_u_sum = h.lsu_translate(0x1000ULL, ACC_LOAD);
        h.check(!s_u_sum.fault && s_u_sum.pa == 0xA1001000ULL, "T7.3 SUM=1 S load U pass");
        auto s_u_exec = h.ifu_translate(0x1000ULL);
        h.check(s_u_exec.fault && s_u_exec.fault_cause == CAUSE_INST_PAGE_FAULT, "T7.3 S exec U always fault");
        h.dut->mstatus_sum_i = 0;

        // 4) MXR 检查
        h.dut->mstatus_mxr_i = 0;
        auto mxr0 = h.lsu_translate(0x2000ULL, ACC_LOAD);
        h.check(mxr0.fault && mxr0.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T7.4 MXR=0 load X-only fault");
        h.dut->mstatus_mxr_i = 1;
        auto mxr1 = h.lsu_translate(0x2000ULL, ACC_LOAD);
        h.check(!mxr1.fault && mxr1.pa == 0xA1002000ULL, "T7.4 MXR=1 load X-only pass");
        h.dut->mstatus_mxr_i = 0;

        // 5) AMO R+W+D 检查与 A/D 故障
        auto d0_ld  = h.lsu_translate(0x3000ULL, ACC_LOAD);
        auto d0_st  = h.lsu_translate(0x3000ULL, ACC_STORE);
        auto d0_amo = h.lsu_translate(0x3000ULL, ACC_AMO);
        h.check(!d0_ld.fault && d0_ld.pa == 0xA1003000ULL, "T7.5 D=0 load pass");
        h.check(d0_st.fault && d0_st.fault_cause == CAUSE_STORE_PAGE_FAULT, "T7.5 D=0 store fault");
        h.check(d0_amo.fault && d0_amo.fault_cause == CAUSE_STORE_PAGE_FAULT, "T7.5 D=0 AMO fault");

        auto ro_amo = h.lsu_translate(0x7000ULL, ACC_AMO);
        h.check(ro_amo.fault && ro_amo.fault_cause == CAUSE_STORE_PAGE_FAULT, "T7.5 W=0 AMO fault");
        auto ok_amo = h.lsu_translate(0x0000ULL, ACC_AMO);
        h.check(!ok_amo.fault && ok_amo.pa == 0xA1000000ULL, "T7.5 R+W+A+D AMO pass");

        auto a0_ld = h.lsu_translate(0x4000ULL, ACC_LOAD);
        h.check(a0_ld.fault && a0_ld.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T7.5 A=0 load fault");

        // 6) 非法 PTE、保留位、非规范 VA、AXI Access Fault
        auto bad_rw   = h.lsu_translate(0x5000ULL, ACC_LOAD);
        auto bad_rsvd = h.lsu_translate(0x6000ULL, ACC_LOAD);
        auto non_can  = h.lsu_translate(0x0000008000000000ULL, ACC_LOAD);
        auto axi_err  = h.lsu_translate(0x8000ULL, ACC_LOAD);
        h.check(bad_rw.fault && bad_rw.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T7.6 R=0,W=1 fault");
        h.check(bad_rsvd.fault && bad_rsvd.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T7.6 rsvd!=0 fault");
        h.check(non_can.fault && non_can.fault_cause == CAUSE_LOAD_PAGE_FAULT && non_can.cycles == 0,
                "T7.6 non-canonical VA 0-cycle fault");
        h.check(axi_err.fault && axi_err.fault_cause == CAUSE_LOAD_ACCESS_FAULT, "T7.6 AXI SLVERR access fault");

        // 7) U-mode 权限检查
        h.dut->cur_priv_i = PRIV_U;
        auto u_s = h.lsu_translate(0x0000ULL, ACC_LOAD);
        auto u_u = h.lsu_translate(0x1000ULL, ACC_LOAD);
        h.check(u_s.fault && u_s.fault_cause == CAUSE_LOAD_PAGE_FAULT, "T7.7 U-mode access S-page fault");
        h.check(!u_u.fault && u_u.pa == 0xA1001000ULL, "T7.7 U-mode access U-page pass");
        std::printf("[PASS] T7: SUM, MXR, MPRV+MPP, AMO R+W+D, A/D, Non-Canonical VA, Illegal PTE & AXI Fault\n");
    }

    // ========================================================================
    // T8: IFU 与 LSU 并发冷缺失仲裁（LSU 优先于 IFU，两者均正确完成）
    // ========================================================================
    {
        h.reset();
        h.axi.clear();
        h.dut->cur_priv_i = PRIV_S;
        h.dut->satp_i     = make_satp(8, 1, ROOT_PPN);

        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00020000ULL, 0xB1000ULL, RXAD);
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, 0x00024000ULL, 0xB2000ULL, RWAD);

        h.dut->ifu_req_valid_i    = 1;
        h.dut->ifu_req_va_i       = 0x00020004ULL;
        h.dut->lsu_req_valid_i    = 1;
        h.dut->lsu_req_va_i       = 0x00024008ULL;
        h.dut->lsu_req_acc_type_i = ACC_LOAD;
        h.dut->eval();

        bool lsu_done = false, ifu_done = false;
        int  lsu_cyc = -1, ifu_cyc = -1;
        for (int t = 0; t < 80 && !(lsu_done && ifu_done); t++) {
            if (!lsu_done && h.dut->lsu_resp_valid_o) {
                h.check(!h.dut->lsu_resp_fault_o && h.dut->lsu_resp_pa_o == 0xB2000008ULL, "T8 LSU PA");
                lsu_done = true;
                lsu_cyc  = t;
                h.dut->lsu_req_valid_i = 0;
            }
            if (!ifu_done && h.dut->ifu_resp_valid_o) {
                h.check(!h.dut->ifu_resp_fault_o && h.dut->ifu_resp_pa_o == 0xB1000004ULL, "T8 IFU PA");
                ifu_done = true;
                ifu_cyc  = t;
                h.dut->ifu_req_valid_i = 0;
            }
            h.tick();
        }
        h.check(lsu_done && ifu_done && lsu_cyc < ifu_cyc, "T8 LSU resolved before IFU");
        std::printf("[PASS] T8: Concurrent IFU/LSU Miss Arbitration (LSU@%d cyc, IFU@%d cyc)\n",
                    lsu_cyc, ifu_cyc);
    }
}

// ----------------------------------------------------------------------------
// T9: Phase 5 A/B 顺序大数组遍历基准（256 个连续 4KB 页 = 1 MB）
// ----------------------------------------------------------------------------
static void run_ab_benchmark(MmuHarness& h) {
    const uint64_t ROOT_PPN = 0x80000ULL;
    const uint64_t L1_PPN   = 0x80001ULL;
    const uint64_t L0_PPN   = 0x80002ULL;
    const uint64_t RWAD     = PTE_V | PTE_R | PTE_W | PTE_A | PTE_D;
    const uint64_t NUM_PAGES = 256;

    h.reset();
    h.axi.clear();
    h.dut->cur_priv_i = PRIV_S;
    h.dut->satp_i     = make_satp(8, 1, ROOT_PPN);

    for (uint64_t p = 0; p < NUM_PAGES; p++) {
        h.axi.map_4k(ROOT_PPN, L1_PPN, L0_PPN, p << 12, 0x90000ULL + p, RWAD);
    }

    h.perf.reset();
    uint64_t start_cyc = h.cycle;
    for (uint64_t p = 0; p < NUM_PAGES; p++) {
        uint64_t va = (p << 12) | 0x40ULL;
        auto r = h.lsu_translate(va, ACC_LOAD);
        if (r.fault || r.pa != (((0x90000ULL + p) << 12) | 0x40ULL)) {
            std::fprintf(stderr, "[FAIL] T9 page %lu PA mismatch!\n", (unsigned long)p);
            h.fail_count++;
            break;
        }
    }
    uint64_t total_cyc = h.cycle - start_cyc;

    std::printf("[BENCH] ENABLE_TLB_COALESCING=%d | Pages=%lu | DTLB_Hit=%lu | DTLB_Miss=%lu | "
                "STLB_Hit=%lu | PTW_Req=%lu | Coalesced_Fills=%lu | AXI_AR=%lu | Cycles=%lu\n",
                COALESCING_MODE,
                (unsigned long)NUM_PAGES,
                (unsigned long)h.perf.dtlb_hit,
                (unsigned long)h.perf.dtlb_miss,
                (unsigned long)h.perf.stlb_hit,
                (unsigned long)h.perf.ptw_req,
                (unsigned long)h.perf.coalesced_fills,
                (unsigned long)h.axi.total_ar_reqs,
                (unsigned long)total_cyc);

    if (COALESCING_MODE == 1) {
        h.check(h.perf.ptw_req == 64 && h.perf.dtlb_hit == 192 && h.perf.coalesced_fills == 64,
                "T9 COALESCING=1 expected 64 PTWs (75% reduction)");
    } else {
        h.check(h.perf.ptw_req == 256 && h.perf.dtlb_hit == 0 && h.perf.coalesced_fills == 0,
                "T9 COALESCING=0 expected 256 PTWs baseline");
    }
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    MmuHarness h;

    if (COALESCING_MODE == 1) {
        run_directed_tests(h);
    }
    run_ab_benchmark(h);

    if (h.fail_count == 0) {
        std::printf("\n>>> ALL TESTS PASSED (ENABLE_TLB_COALESCING=%d, 0 failures) <<<\n", COALESCING_MODE);
        return 0;
    } else {
        std::fprintf(stderr, "\n>>> FAILED: %d check(s) failed (ENABLE_TLB_COALESCING=%d) <<<\n",
                     h.fail_count, COALESCING_MODE);
        return 1;
    }
}
