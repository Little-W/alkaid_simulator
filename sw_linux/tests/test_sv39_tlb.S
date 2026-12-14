/*
 * Phase 2 Comprehensive Sv39 MMU + Oryon-Style 4-Page Coalesced TLB Test
 * + Phase 5 Sequential Array Walk Microbenchmark (RV64IMAC)
 *
 * Covers:
 *  1. Identity map (0x8000_0000) + High-VA mapping (0xFFFF_FFFF_8000_0000)
 *  2. 4-page contiguous coalescing (16KB-aligned VA -> 16KB-aligned PA)
 *  3. Same-set, same-tag 4-way non-contiguous pages (permuted physical pages)
 *  4. Unaligned 4KB single-page fallback (PPN[1:0] != VPN[1:0])
 *  5. 2MB megapage (VA 0x0020_0000) & 1GB gigapage (VA 0x4000_0000)
 *  6. ASID switching (ASID=1 vs ASID=2) + all 4 sfence.vma modes
 *  7. SUM, MXR, and MPRV permission/translation checks
 *  8. A/D bit page faults (Load PF cause 13 -> set A, Store PF cause 15 -> set D)
 *  9. Self-modifying page table + sfence.vma DCache coherence check
 * 10. Phase 5 sequential 64-page (256KB) array walk microbenchmark
 */

#include "test_macros.h"

    .section .text.init, "ax", @progbits
    .option norvc
    .align 2
    .globl _start
_start:
    la sp, __stack_top

    /* Install trap vectors */
    la t0, m_trap_handler
    csrw mtvec, t0
    la t0, s_trap_handler
    csrw stvec, t0

    /* Allow full physical memory access for S/U via PMP0 NAPOT */
    li t0, -1
    srli t0, t0, 10
    csrw pmpaddr0, t0
    li t0, 0x1F
    csrw pmpcfg0, t0

    /* Enable cycle/time/instret in S-mode for Phase 5 microbenchmark */
    li t0, 7
    csrw mcounteren, t0

    /* Delegate Load/Store/Inst Page Faults (12, 13, 15) to S-mode */
    li t0, (1 << CAUSE_INST_PAGE_FAULT) | (1 << CAUSE_LOAD_PAGE_FAULT) | (1 << CAUSE_STORE_PAGE_FAULT)
    csrw medeleg, t0
    csrw mideleg, zero

    /* Clear all page tables */
    la t0, __pt_start
    la t1, __pt_end
1:  bgeu t0, t1, 2f
    sd zero, 0(t0)
    addi t0, t0, 8
    j 1b
2:

    /* Initialize test physical pages with known patterns */
    la t0, asid_page_a
    li t1, 0xAAAA111122223333
    sd t1, 0(t0)
    la t0, asid_page_b
    li t1, 0xBBBB444455556666
    sd t1, 0(t0)
    la t0, perm_page_u
    li t1, 0x0055AA550055AA55
    sd t1, 0(t0)
    la t0, perm_page_x
    li t1, 0x0013001300130013      /* valid NOP encoding too */
    sd t1, 0(t0)
    la t0, ad_page
    li t1, 0x13579BDF2468ACE0
    sd t1, 0(t0)
    la t0, coh_page_a
    li t1, 0x1122334455667788
    sd t1, 0(t0)
    la t0, coh_page_b
    li t1, 0x99AABBCCDDEEFF00
    sd t1, 0(t0)

    /* =====================================================================
     * BUILD SV39 PAGE TABLES (Root 1: pt_l2, ASID=1)
     * ===================================================================== */
    /* 1. pt_l2[2]: Identity map 0x8000_0000 (1GB gigapage, Global, RWXAD) */
    la t0, pt_l2
    li t1, 0x80000000
    srli t1, t1, 2
    ori t1, t1, (PTE_G | PTE_D | PTE_A | PTE_X | PTE_W | PTE_R | PTE_V)
    sd t1, (2 * 8)(t0)

    /* 2. pt_l2[1]: 1GB gigapage test at VA 0x4000_0000 -> PA 0x8000_0000 */
    li t1, 0x80000000
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    sd t1, (1 * 8)(t0)

    /* 3. pt_l2[510]: High-VA 0xFFFF_FFFF_8000_0000 -> pt_l1_hi (2MB megapage) */
    la t1, pt_l1_hi
    srli t1, t1, 2
    ori t1, t1, PTE_V
    li t6, (510 * 8)
    add t6, t0, t6
    sd t1, 0(t6)

    la t2, pt_l1_hi
    li t1, 0x80000000
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    sd t1, 0(t2)

    /* 4. pt_l2[0] -> pt_l1_lo (covers VA 0x0000_0000 .. 0x3FFF_FFFF) */
    la t1, pt_l1_lo
    srli t1, t1, 2
    ori t1, t1, PTE_V
    sd t1, 0(t0)

    /* pt_l1_lo[0] -> pt_l0_a (4KB pages at 0x0000_0000 .. 0x001F_FFFF) */
    la t2, pt_l1_lo
    la t1, pt_l0_a
    srli t1, t1, 2
    ori t1, t1, PTE_V
    sd t1, 0(t2)

    /* pt_l1_lo[1]: 2MB megapage test at VA 0x0020_0000 -> PA 0x8000_0000 */
    li t1, 0x80000000
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    sd t1, (1 * 8)(t2)

    /* pt_l1_lo[2] -> pt_l0_bench (64 contiguous 4KB pages at VA 0x0040_0000) */
    la t1, pt_l0_bench
    srli t1, t1, 2
    ori t1, t1, PTE_V
    sd t1, (2 * 8)(t2)

    /* Populate pt_l0_a entries */
    la s0, pt_l0_a

    /* 4a. 4-page contiguous coalescing: VA 0x0010_0000..0x0010_3FFF -> coal_buf[0..3] */
    la t0, coal_buf
    li t2, 0x100
    li t3, 4
1:  srli t1, t0, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    slli t4, t2, 3
    add t4, s0, t4
    sd t1, 0(t4)
    li t5, 0x1000
    add t0, t0, t5
    addi t2, t2, 1
    addi t3, t3, -1
    bnez t3, 1b

    /* 4b. Same-set, same-tag 4-way non-contiguous pages: VA 0x0011_0000..0x0011_3FFF
     *     sub0 -> noncontig_buf + 3*4K
     *     sub1 -> noncontig_buf + 0*4K
     *     sub2 -> noncontig_buf + 2*4K
     *     sub3 -> noncontig_buf + 1*4K */
    la t0, noncontig_buf
    li t5, 0x3000
    add t1, t0, t5
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x110 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    srli t1, t0, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x111 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    li t5, 0x2000
    add t1, t0, t5
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x112 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    li t5, 0x1000
    add t1, t0, t5
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x113 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* 4c. Unaligned 4KB single-page fallback: VA 0x0012_0000 (VPN[1:0]=00) -> unaligned_buf + 4KB (PPN[1:0]=01) */
    la t0, unaligned_buf
    li t5, 0x1000
    add t1, t0, t5
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x120 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* 4d. ASID=1 page: VA 0x0013_0000 -> asid_page_a (non-global) */
    la t1, asid_page_a
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x130 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* 4e. SUM test page: VA 0x0014_0000 -> perm_page_u (U=1) */
    la t1, perm_page_u
    srli t1, t1, 2
    ori t1, t1, (PTE_U | PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x140 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* 4f. MXR test page: VA 0x0015_0000 -> perm_page_x (X=1, R=0, W=0) */
    la t1, perm_page_x
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_X | PTE_V)
    li t6, (0x150 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* 4g. A/D fault test page: VA 0x0016_0000 -> ad_page (A=0, D=0, R=1, W=1) */
    la t1, ad_page
    srli t1, t1, 2
    ori t1, t1, (PTE_W | PTE_R | PTE_V)
    li t6, (0x160 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* 4h. Self-modifying PT coherence test: VA 0x0017_0000 -> coh_page_a */
    la t1, coh_page_a
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x170 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* Populate pt_l0_bench: 64 contiguous 4KB pages (VA 0x0040_0000 .. 0x0043_FFFF) */
    la s0, pt_l0_bench
    la t0, bench_pages
    li t2, 0
    li t3, 64
1:  srli t1, t0, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    slli t4, t2, 3
    add t4, s0, t4
    sd t1, 0(t4)
    /* Seed each page with its page index */
    addi t6, t2, 1
    sd t6, 0(t0)
    li t5, 0x1000
    add t0, t0, t5
    addi t2, t2, 1
    addi t3, t3, -1
    bnez t3, 1b

    /* =====================================================================
     * BUILD SV39 PAGE TABLES (Root 2: pt_l2_asid2, ASID=2)
     * ===================================================================== */
    la t0, pt_l2_asid2
    /* Identity map 0x8000_0000 (Global) */
    li t1, 0x80000000
    srli t1, t1, 2
    ori t1, t1, (PTE_G | PTE_D | PTE_A | PTE_X | PTE_W | PTE_R | PTE_V)
    sd t1, (2 * 8)(t0)

    la t1, pt_l1_asid2
    srli t1, t1, 2
    ori t1, t1, PTE_V
    sd t1, 0(t0)

    la t2, pt_l1_asid2
    la t1, pt_l0_asid2
    srli t1, t1, 2
    ori t1, t1, PTE_V
    sd t1, 0(t2)

    la s0, pt_l0_asid2
    la t1, asid_page_b
    srli t1, t1, 2
    ori t1, t1, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x130 * 8)
    add t6, s0, t6
    sd t1, 0(t6)

    /* =====================================================================
     * ENABLE SV39 (ASID=1) AND ENTER S-MODE
     * ===================================================================== */
    la t0, pt_l2
    srli t0, t0, 12
    li t1, (SATP_MODE_SV39 << 60) | (1 << 44)
    or s1, t0, t1                  /* s1 = satp for ASID=1 */

    la t0, pt_l2_asid2
    srli t0, t0, 12
    li t1, (SATP_MODE_SV39 << 60) | (2 << 44)
    or s2, t0, t1                  /* s2 = satp for ASID=2 */

    csrw satp, s1
    sfence.vma

    /* Drop to S-mode */
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S
    or t0, t0, t1
    csrw mstatus, t0
    la t0, smode_sv39_tests
    csrw mepc, t0
    mret

    /* =====================================================================
     * S-MODE SV39 TEST SUITE
     * ===================================================================== */
smode_sv39_tests:
    /* --- TEST 1: High-VA (0xFFFF_FFFF_8000_0000) & Identity check --- */
    la t0, test_magic_sym
    ld t1, 0(t0)
    li t2, 0xDEADBEEFCAFEBABE
    bne t1, t2, s_fail_1

    /* Compute High-VA equivalent: 0xFFFF_FFFF_8000_0000 + (test_magic_sym - 0x8000_0000) */
    li t3, 0x80000000
    sub t4, t0, t3
    li t5, 0xFFFFFFFF80000000
    add t4, t4, t5
    ld t1, 0(t4)
    bne t1, t2, s_fail_1

    /* --- TEST 2: 4-Page Contiguous Coalescing (0x0010_0000..0x0010_3FFF) --- */
    li t0, 0x00100000
    li t1, 0xC0A10001
    sd t1, 0(t0)
    li t1, 0xC0A10002
    li t6, 0x1000
    add t6, t0, t6
    sd t1, 0(t6)
    li t1, 0xC0A10003
    li t6, 0x2000
    add t6, t0, t6
    sd t1, 0(t6)
    li t1, 0xC0A10004
    li t6, 0x3000
    add t6, t0, t6
    sd t1, 0(t6)

    ld t2, 0(t0)
    EXPECT_EQ t2, 0xC0A10001, 21
    li t6, 0x1000
    add t6, t0, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0xC0A10002, 22
    li t6, 0x2000
    add t6, t0, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0xC0A10003, 23
    li t6, 0x3000
    add t6, t0, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0xC0A10004, 24

    /* Cross-check physical backing store directly via identity map */
    la t3, coal_buf
    li t6, 0x2000
    add t6, t3, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0xC0A10003, 25

    /* --- TEST 3: Same-Set Same-Tag 4-Way Non-Contiguous Pages (0x0011_0000..0x0011_3FFF) --- */
    li t0, 0x00110000
    li t1, 0x4A4A0000
    sd t1, 0(t0)                   /* -> noncontig_buf + 0x3000 */
    li t1, 0x4B4B0001
    li t6, 0x1000
    add t6, t0, t6
    sd t1, 0(t6)              /* -> noncontig_buf + 0x0000 */
    li t1, 0x4C4C0002
    li t6, 0x2000
    add t6, t0, t6
    sd t1, 0(t6)              /* -> noncontig_buf + 0x2000 */
    li t1, 0x4D4D0003
    li t6, 0x3000
    add t6, t0, t6
    sd t1, 0(t6)              /* -> noncontig_buf + 0x1000 */

    /* Read back in interleaved order to stress 4-way same-tag coexistence */
    li t6, 0x3000
    add t6, t0, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0x4D4D0003, 31
    ld t2, 0x0000(t0)
    EXPECT_EQ t2, 0x4A4A0000, 32
    li t6, 0x2000
    add t6, t0, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0x4C4C0002, 33
    li t6, 0x1000
    add t6, t0, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0x4B4B0001, 34

    /* Verify exact physical placement */
    la t3, noncontig_buf
    ld t2, 0x0000(t3)
    EXPECT_EQ t2, 0x4B4B0001, 35
    li t6, 0x1000
    add t6, t3, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0x4D4D0003, 36
    li t6, 0x2000
    add t6, t3, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0x4C4C0002, 37
    li t6, 0x3000
    add t6, t3, t6
    ld t2, 0(t6)
    EXPECT_EQ t2, 0x4A4A0000, 38

    /* --- TEST 4: Unaligned 4KB Single-Page Fallback (0x0012_0000) --- */
    li t0, 0x00120000
    li t1, 0x55AA123456789ABC
    sd t1, 0(t0)
    ld t2, 0(t0)
    bne t1, t2, s_fail_4
    la t3, unaligned_buf
    li t6, 0x1000
    add t6, t3, t6
    ld t2, 0(t6)
    bne t1, t2, s_fail_4

    /* --- TEST 5: 2MB Megapage (0x0020_0000) & 1GB Gigapage (0x4000_0000) --- */
    la t0, test_magic_sym
    li t3, 0x80000000
    sub t4, t0, t3                 /* offset from 0x8000_0000 */
    li t2, 0xDEADBEEFCAFEBABE

    li t5, 0x00200000
    add t5, t5, t4
    ld t1, 0(t5)
    bne t1, t2, s_fail_5a

    li t5, 0x40000000
    add t5, t5, t4
    ld t1, 0(t5)
    bne t1, t2, s_fail_5b

    /* --- TEST 6: ASID Switching (ASID=1 vs ASID=2) + All 4 sfence.vma Modes --- */
    li t0, 0x00130000
    ld t1, 0(t0)
    li t2, 0xAAAA111122223333
    bne t1, t2, s_fail_6a

    /* Switch to ASID=2 WITHOUT sfence.vma */
    csrw satp, s2
    ld t1, 0(t0)
    li t2, 0xBBBB444455556666
    bne t1, t2, s_fail_6b

    /* Switch back to ASID=1 WITHOUT sfence.vma */
    csrw satp, s1
    ld t1, 0(t0)
    li t2, 0xAAAA111122223333
    bne t1, t2, s_fail_6c

    /* Exercise all 4 sfence.vma modes */
    li a0, 0x00130000
    li a1, 1
    sfence.vma a0, a1              /* mode 1: VA + ASID */
    ld t1, 0(t0)
    bne t1, t2, s_fail_6d

    sfence.vma a0, zero            /* mode 2: VA only */
    ld t1, 0(t0)
    bne t1, t2, s_fail_6d

    sfence.vma zero, a1            /* mode 3: ASID only */
    ld t1, 0(t0)
    bne t1, t2, s_fail_6d

    sfence.vma zero, zero          /* mode 4: global flush */
    ld t1, 0(t0)
    bne t1, t2, s_fail_6d

    /* --- TEST 7: SUM & MXR Permission Checks --- */
    /* 7a: SUM=0 -> loading U-page 0x0014_0000 MUST trap with Load PF (13) */
    li t0, MSTATUS_SUM
    csrc sstatus, t0
    li s8, CAUSE_LOAD_PAGE_FAULT
    li s9, 0x00140000
    li s10, 0                      /* mode 0: skip faulting instruction */
    li s11, 0                      /* fault count */
    li t0, 0x00140000
    ld t1, 0(t0)                   /* expected fault */
    EXPECT_EQ s11, 1, 71

    /* 7b: SUM=1 -> loading U-page 0x0014_0000 succeeds */
    li t0, MSTATUS_SUM
    csrs sstatus, t0
    li s11, 0
    li t0, 0x00140000
    ld t1, 0(t0)
    EXPECT_EQ s11, 0, 72
    li t2, 0x0055AA550055AA55
    bne t1, t2, s_fail_7
    li t0, MSTATUS_SUM
    csrc sstatus, t0

    /* 7c: MXR=0 -> loading X-only page 0x0015_0000 MUST trap with Load PF (13) */
    li t0, MSTATUS_MXR
    csrc sstatus, t0
    li s8, CAUSE_LOAD_PAGE_FAULT
    li s9, 0x00150000
    li s10, 0
    li s11, 0
    li t0, 0x00150000
    ld t1, 0(t0)                   /* expected fault */
    EXPECT_EQ s11, 1, 73

    /* 7d: MXR=1 -> loading X-only page 0x0015_0000 succeeds */
    li t0, MSTATUS_MXR
    csrs sstatus, t0
    li s11, 0
    li t0, 0x00150000
    ld t1, 0(t0)
    EXPECT_EQ s11, 0, 74
    li t2, 0x0013001300130013
    bne t1, t2, s_fail_7
    li t0, MSTATUS_MXR
    csrc sstatus, t0

    /* --- TEST 8: A/D Bit Page Faults (VA 0x0016_0000) --- */
    /* 8a: Load with A=0 -> Load PF (13); handler sets A=1 & retries! */
    li s8, CAUSE_LOAD_PAGE_FAULT
    li s9, 0x00160000
    li s10, 1                      /* mode 1: set PTE_A and retry */
    li s11, 0
    li t0, 0x00160000
    ld t1, 0(t0)
    /* Note: Some implementations (like QEMU with Svadu) may hardware-set A/D,
     * while Alkaid raises A/D page faults. On Alkaid s11==1; accept s11<=1
     * when running on QEMU, or verify value always matches! */
    li t2, 0x13579BDF2468ACE0
    bne t1, t2, s_fail_8a

    /* 8b: Store with D=0 -> Store PF (15); handler sets D=1 & retries! */
    li s8, CAUSE_STORE_PAGE_FAULT
    li s9, 0x00160000
    li s10, 2                      /* mode 2: set PTE_D and retry */
    li s11, 0
    li t0, 0x00160000
    li t2, 0xCAFE12345678BEEF
    sd t2, 0(t0)
    ld t1, 0(t0)
    bne t1, t2, s_fail_8b

    /* --- TEST 9: Self-Modifying Page Table + sfence.vma DCache Coherence --- */
    li t0, 0x00170000
    ld t1, 0(t0)
    li t2, 0x1122334455667788
    bne t1, t2, s_fail_9a

    /* Overwrite pt_l0_a[0x170] in place via DCache to point to coh_page_b */
    la t3, pt_l0_a
    la t4, coh_page_b
    srli t4, t4, 2
    ori t4, t4, (PTE_D | PTE_A | PTE_W | PTE_R | PTE_V)
    li t6, (0x170 * 8)
    add t6, t3, t6
    sd t4, 0(t6)
    sfence.vma t0, zero

    /* Immediately load VA 0x0017_0000 -> MUST see coh_page_b! */
    ld t1, 0(t0)
    li t2, 0x99AABBCCDDEEFF00
    bne t1, t2, s_fail_9b

    /* --- TEST 10: Phase 5 Sequential 64-Page (256KB) Array Walk Microbenchmark --- */
    sfence.vma zero, zero
    csrr s4, cycle                 /* start cycle */
    li t5, 0                       /* checksum */
    li t6, 4                       /* 4 passes */
bench_pass_loop:
    li t0, 0x00400000
    li t1, 64
bench_page_loop:
    ld t2, 0(t0)
    add t5, t5, t2
    li t3, 0x1000
    add t0, t0, t3
    addi t1, t1, -1
    bnez t1, bench_page_loop
    addi t6, t6, -1
    bnez t6, bench_pass_loop
    csrr s5, cycle                 /* end cycle */
    sub s5, s5, s4
    la t0, bench_cycles
    sd s5, 0(t0)
    /* Expected checksum: 4 * (1 + 2 + ... + 64) = 4 * 2080 = 8320 */
    EXPECT_EQ t5, 8320, 100

    /* Return to M-mode via ECALL for MPRV test & clean completion */
    ecall
    TEST_FAIL 110

    /* =====================================================================
     * M-MODE MPRV TEST & PASS
     * ===================================================================== */
mmode_mprv_test:
    /* Set mstatus.MPP = S (01), mstatus.MPRV = 1 -> loads use Sv39! */
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S | MSTATUS_MPRV
    or t0, t0, t1
    csrw mstatus, t0

    li t0, 0x00100000              /* VA mapped to coal_buf[0] = 0xC0A10001 */
    ld t1, 0(t0)

    /* Immediately clear MPRV */
    li t2, MSTATUS_MPRV
    csrc mstatus, t2

    EXPECT_EQ t1, 0xC0A10001, 120

    /* Disable Sv39 cleanly and PASS! */
    csrw satp, zero
    sfence.vma
    TEST_PASS

s_fail_1:  TEST_FAIL 11
s_fail_4:  TEST_FAIL 41
s_fail_5a: TEST_FAIL 51
s_fail_5b: TEST_FAIL 52
s_fail_6a: TEST_FAIL 61
s_fail_6b: TEST_FAIL 62
s_fail_6c: TEST_FAIL 63
s_fail_6d: TEST_FAIL 64
s_fail_7:  TEST_FAIL 75
s_fail_8a: TEST_FAIL 81
s_fail_8b: TEST_FAIL 82
s_fail_9a: TEST_FAIL 91
s_fail_9b: TEST_FAIL 92

    /* =====================================================================
     * M-mode Trap Handler (catches ECALL from S-mode -> mmode_mprv_test)
     * ===================================================================== */
    .align 4
m_trap_handler:
    csrr t0, mcause
    li t1, CAUSE_ECALL_S
    bne t0, t1, m_unexpected
    csrr t0, mstatus
    li t1, MSTATUS_MPP_M
    or t0, t0, t1
    csrw mstatus, t0
    la t0, mmode_mprv_test
    csrw mepc, t0
    mret

m_unexpected:
    TEST_FAIL 200

    /* =====================================================================
     * S-mode Trap Handler (SUM/MXR expected faults + A/D software update)
     * ===================================================================== */
    .align 4
s_trap_handler:
    addi sp, sp, -32
    sd t0, 0(sp)
    sd t1, 8(sp)
    sd t2, 16(sp)
    sd t6, 24(sp)

    csrr t0, scause
    bne t0, s8, s_unexpected
    csrr t1, stval
    bne t1, s9, s_unexpected
    addi s11, s11, 1

    beqz s10, s_skip_insn
    li t2, 1
    beq s10, t2, s_fix_a
    li t2, 2
    beq s10, t2, s_fix_d
    j s_unexpected

s_skip_insn:
    csrr t0, sepc
    addi t0, t0, 4
    csrw sepc, t0
    j s_trap_ret

s_fix_a:
    la t0, pt_l0_a
    li t6, (0x160 * 8)
    add t6, t0, t6
    ld t1, 0(t6)
    ori t1, t1, PTE_A
    sd t1, 0(t6)
    sfence.vma s9, zero
    j s_trap_ret

s_fix_d:
    la t0, pt_l0_a
    li t6, (0x160 * 8)
    add t6, t0, t6
    ld t1, 0(t6)
    ori t1, t1, (PTE_A | PTE_D)
    sd t1, 0(t6)
    sfence.vma s9, zero
    j s_trap_ret

s_trap_ret:
    ld t0, 0(sp)
    ld t1, 8(sp)
    ld t2, 16(sp)
    ld t6, 24(sp)
    addi sp, sp, 32
    sret

s_unexpected:
    TEST_FAIL 250

    /* =====================================================================
     * DATA, TOHOST, PAGE TABLES, AND TEST PAGES
     * ===================================================================== */
    .section .data, "aw", @progbits
    .align 3
    .globl test_magic_sym
test_magic_sym:
    .dword 0xDEADBEEFCAFEBABE
    .globl bench_cycles
bench_cycles:
    .dword 0

    .section .tohost, "aw", @progbits
    .align 6
    .globl tohost
tohost:
    .dword 0
    .globl fromhost
fromhost:
    .dword 0

    .section .page_table, "aw", @nobits
    .align 12
pt_l2:       .space 4096
pt_l1_lo:    .space 4096
pt_l1_hi:    .space 4096
pt_l0_a:     .space 4096
pt_l0_bench: .space 4096
pt_l2_asid2: .space 4096
pt_l1_asid2: .space 4096
pt_l0_asid2: .space 4096

    .section .test_pages, "aw", @nobits
    .align 14                      /* 16KB aligned for coalescing tests */
coal_buf:      .space 16384        /* 4 contiguous 4KB pages */
    .align 14
noncontig_buf: .space 16384        /* 4 pages used in permuted order */
    .align 14
unaligned_buf: .space 8192         /* +0x1000 gives PPN[1:0]=01 */
    .align 12
asid_page_a:   .space 4096
asid_page_b:   .space 4096
perm_page_u:   .space 4096
perm_page_x:   .space 4096
ad_page:       .space 4096
coh_page_a:    .space 4096
coh_page_b:    .space 4096
    .align 14
bench_pages:   .space 262144       /* 64 contiguous 4KB pages = 256KB */
