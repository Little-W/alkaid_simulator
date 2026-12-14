/*
 * Phase 1 Comprehensive M/S/U Privilege Architecture Test (RV64IMAC)
 *
 * Covers:
 *  1. misa (S/U extensions), mstatus UXL/SXL = 2 (RV64)
 *  2. PMP pmpcfg0 / pmpaddr0..3 R/W + open NAPOT region for S/U
 *  3. satp WARL (invalid mode ignored, Bare mode preserved)
 *  4. M -> S transition via mret + hardware clear of mstatus.MPRV
 *  5. medeleg delegation + S -> U transition via sret + ECALL 8 (U->S), 9 (S->M), 11 (M->M)
 *  6. CSR privilege violations (S reading mstatus, U reading sstatus) & RO CSR write violation
 *  7. mstatus.TVM trap (satp & sfence.vma in S-mode) and mstatus.TSR trap (sret in S-mode)
 *  8. mcounteren / scounteren gating on cycle/time/instret in S and U modes
 *  9. mideleg + S-mode software interrupt (SSIP) and timer interrupt (STIP)
 */

#include "test_macros.h"

    .section .text.init, "ax", @progbits
    .option norvc
    .align 2
    .globl _start
_start:
    la sp, __stack_top
    /* Clear trap tracking registers */
    li s0, 0            /* test step counter */
    li s8, 0            /* expected scause */
    li s9, 0            /* expected mcause */
    li s10, 0           /* m-trap seen flag */
    li s11, 0           /* s-trap seen flag */

    /* Install M-mode and S-mode trap vectors */
    la t0, m_trap_handler
    csrw mtvec, t0
    la t0, s_trap_handler
    csrw stvec, t0

    /* Clear delegations and interrupts initially */
    csrw medeleg, zero
    csrw mideleg, zero
    csrw mie, zero
    csrw mip, zero
    csrw satp, zero
    sfence.vma

    /* =====================================================================
     * TEST 1: misa S/U bits and mstatus UXL/SXL == 2 (RV64)
     * ===================================================================== */
    li s0, 1
    csrr t0, misa
    li t1, (1 << 18) | (1 << 20)   /* S (bit 18) and U (bit 20) */
    and t2, t0, t1
    bne t2, t1, fail_test_1

    csrr t0, mstatus
    srli t1, t0, 32
    andi t1, t1, 0xF               /* UXL[33:32]=2, SXL[35:34]=2 -> 0xA */
    li t2, 0xA
    bne t1, t2, fail_test_1

    /* =====================================================================
     * TEST 2: PMP pmpcfg0 / pmpaddr0..3 R/W
     * ===================================================================== */
    li s0, 2
    li t0, 0x12345678
    csrw pmpaddr1, t0
    csrr t1, pmpaddr1
    beqz t1, fail_test_2           /* Must be writable (non-zero WARL bits) */
    csrw pmpaddr2, t0
    csrr t1, pmpaddr2
    beqz t1, fail_test_2
    csrw pmpaddr3, t0
    csrr t1, pmpaddr3
    beqz t1, fail_test_2
    csrw pmpaddr1, zero
    csrw pmpaddr2, zero
    csrw pmpaddr3, zero

    /* Configure PMP0 as full-address-space NAPOT R/W/X so S/U can run */
    li t0, -1
    srli t0, t0, 10                /* 0x003fffffffffffff */
    csrw pmpaddr0, t0
    li t0, 0x1F                    /* A=NAPOT(3), X=1, W=1, R=1 */
    csrw pmpcfg0, t0
    csrr t1, pmpcfg0
    andi t1, t1, 0x1F
    li t2, 0x1F
    bne t1, t2, fail_test_2

    /* =====================================================================
     * TEST 3: satp WARL check (invalid MODE=1 must not stick)
     * ===================================================================== */
    li s0, 3
    csrw satp, zero
    li t0, 1
    slli t0, t0, 60                /* MODE=1 (reserved/invalid on RV64) */
    csrw satp, t0
    csrr t1, satp
    srli t1, t1, 60
    bnez t1, fail_test_3           /* Must remain 0 (Bare) */

    /* =====================================================================
     * TEST 4: M -> S transition via mret + MPRV hardware clear + ECALL 9
     * ===================================================================== */
    li s0, 4
    li s9, CAUSE_ECALL_S
    li s10, 0
    la s7, t4_resume_m

    csrr t0, mstatus
    li t1, ~(MSTATUS_MPP_MASK)
    and t0, t0, t1
    li t1, MSTATUS_MPP_S | MSTATUS_MPRV
    or t0, t0, t1
    csrw mstatus, t0

    la t0, t4_smode_entry
    csrw mepc, t0
    mret

t4_smode_entry:
    /* Now in S-mode; execute ECALL -> traps to M-mode with cause 9 */
    ecall
    TEST_FAIL 40

t4_resume_m:
    EXPECT_EQ s10, 1, 41
    /* Check that mret to S-mode hardware-cleared mstatus.MPRV */
    /* s6 holds mstatus captured on entry to m_trap_handler */
    li t1, MSTATUS_MPRV
    and t2, s6, t1
    bnez t2, fail_test_4_mprv
    /* Check MPP captured in mstatus was S-mode (1) */
    srli t2, s6, MSTATUS_MPP_SHIFT
    andi t2, t2, 3
    EXPECT_EQ t2, 1, 43

    /* =====================================================================
     * TEST 5: medeleg + S -> U via sret + ECALL 8 (U->S), 9 (S->M), 11 (M->M)
     * ===================================================================== */
    li s0, 5
    /* Delegate ECALL from U-mode (cause 8) to S-mode */
    li t0, (1 << CAUSE_ECALL_U)
    csrw medeleg, t0

    /* First test ECALL from M-mode (cause 11) */
    li s9, CAUSE_ECALL_M
    li s10, 0
    la s7, t5_after_m_ecall
    ecall
    TEST_FAIL 50

t5_after_m_ecall:
    EXPECT_EQ s10, 1, 51

    /* Now drop M -> S -> U, do ECALL 8 (traps to S!), then S does ECALL 9 (traps to M!) */
    li s8, CAUSE_ECALL_U
    li s11, 0
    li s9, CAUSE_ECALL_S
    li s10, 0
    la s7, t5_done_m

    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t5_smode
    csrw mepc, t0
    mret

t5_smode:
    /* Prepare S -> U via sret */
    li t0, MSTATUS_SPP
    csrc sstatus, t0               /* SPP = 0 (U-mode) */
    la t0, t5_umode
    csrw sepc, t0
    sret

t5_umode:
    /* In U-mode: ECALL -> delegated to S-mode! */
    ecall
    /* Should not reach here directly unless s_trap_handler returns here */
    TEST_FAIL 52

t5_smode_after_u_ecall:
    /* s_trap_handler jumped here after verifying scause == 8 and SPP == 0 */
    EXPECT_EQ s11, 1, 53
    /* Return to M-mode via ECALL 9 */
    ecall
    TEST_FAIL 54

t5_done_m:
    EXPECT_EQ s10, 1, 55
    csrw medeleg, zero

    /* =====================================================================
     * TEST 6: CSR privilege & RO violation traps
     * ===================================================================== */
    li s0, 6
    /* 6a: RO CSR write violation in M-mode (write to cycle = 0xC00) */
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t6a_done
    csrw cycle, zero
    TEST_FAIL 60

t6a_done:
    EXPECT_EQ s10, 1, 61

    /* 6b: S-mode reading M-only CSR (mstatus) -> illegal instruction */
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t6b_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t6b_smode
    csrw mepc, t0
    mret

t6b_smode:
    csrr t0, mstatus
    TEST_FAIL 62

t6b_done:
    EXPECT_EQ s10, 1, 63

    /* 6c: U-mode reading S-only CSR (sstatus) -> illegal instruction */
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t6c_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1                 /* MPP = 0 (U-mode) */
    csrw mstatus, t0
    la t0, t6c_umode
    csrw mepc, t0
    mret

t6c_umode:
    csrr t0, sstatus
    TEST_FAIL 64

t6c_done:
    EXPECT_EQ s10, 1, 65

    /* =====================================================================
     * TEST 7: mstatus.TVM and mstatus.TSR traps in S-mode
     * ===================================================================== */
    li s0, 7
    /* 7a: TVM=1 -> S-mode satp read traps */
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t7a_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S | MSTATUS_TVM
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t7a_smode
    csrw mepc, t0
    mret

t7a_smode:
    csrr t0, satp
    TEST_FAIL 70

t7a_done:
    EXPECT_EQ s10, 1, 71

    /* 7b: TVM=1 -> S-mode sfence.vma traps */
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t7b_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S | MSTATUS_TVM
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t7b_smode
    csrw mepc, t0
    mret

t7b_smode:
    sfence.vma
    TEST_FAIL 72

t7b_done:
    EXPECT_EQ s10, 1, 73
    li t0, MSTATUS_TVM
    csrc mstatus, t0

    /* 7c: TSR=1 -> S-mode sret traps */
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t7c_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S | MSTATUS_TSR
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t7c_smode
    csrw mepc, t0
    mret

t7c_smode:
    sret
    TEST_FAIL 74

t7c_done:
    EXPECT_EQ s10, 1, 75
    li t0, MSTATUS_TSR
    csrc mstatus, t0

    /* =====================================================================
     * TEST 8: mcounteren / scounteren gating
     * ===================================================================== */
    li s0, 8
    /* 8a: mcounteren=0 -> S-mode reading time traps */
    csrw mcounteren, zero
    csrw scounteren, zero
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t8a_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t8a_smode
    csrw mepc, t0
    mret

t8a_smode:
    csrr t0, time
    TEST_FAIL 80

t8a_done:
    EXPECT_EQ s10, 1, 81

    /* 8b: mcounteren=7, scounteren=0 -> S-mode reads cycle/time/instret OK, U-mode traps */
    li t0, 7
    csrw mcounteren, t0
    csrw scounteren, zero

    li s9, CAUSE_ECALL_S
    li s10, 0
    la s7, t8b_s_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t8b_smode
    csrw mepc, t0
    mret

t8b_smode:
    csrr t0, cycle
    csrr t1, time
    csrr t2, instret
    ecall
    TEST_FAIL 82

t8b_s_done:
    EXPECT_EQ s10, 1, 83

    /* U-mode with scounteren=0 -> reading time traps */
    li s9, CAUSE_ILLEGAL_INST
    li s10, 0
    la s7, t8b_u_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1                 /* MPP = U */
    csrw mstatus, t0
    la t0, t8b_umode
    csrw mepc, t0
    mret

t8b_umode:
    csrr t0, time
    TEST_FAIL 84

t8b_u_done:
    EXPECT_EQ s10, 1, 85

    /* 8c: scounteren=7 -> U-mode reads cycle/time/instret OK */
    li t0, 7
    csrw scounteren, t0
    li s9, CAUSE_ECALL_U
    li s10, 0
    la s7, t8c_done
    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1                 /* MPP = U */
    csrw mstatus, t0
    la t0, t8c_umode
    csrw mepc, t0
    mret

t8c_umode:
    csrr t0, cycle
    csrr t1, time
    csrr t2, instret
    ecall
    TEST_FAIL 86

t8c_done:
    EXPECT_EQ s10, 1, 87

    /* =====================================================================
     * TEST 9: mideleg + S-mode Software Interrupt (SSIP) & Timer Interrupt (STIP)
     * ===================================================================== */
    li s0, 9
    li t0, MIP_SSIP | MIP_STIP | MIP_SEIP
    csrw mideleg, t0
    li t0, MIP_SSIP | MIP_STIP
    csrw sie, t0

    /* 9a: Trigger S-mode Software Interrupt via mip.SSIP */
    li s8, 1
    li t0, 1
    slli t0, t0, 63
    or s8, s8, t0                  /* expected scause = (1<<63) | 1 (SSI) */
    li s11, 0
    li s9, CAUSE_ECALL_S
    li s10, 0
    la s7, t9a_done

    li t0, MIP_SSIP
    csrs mip, t0

    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S | MSTATUS_SIE
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t9a_smode
    csrw mepc, t0
    mret

t9a_smode:
    /* Interrupt should fire immediately or within a few cycles */
    nop
    nop
    nop
    nop
    EXPECT_EQ s11, 1, 90
    ecall
    TEST_FAIL 91

t9a_done:
    EXPECT_EQ s10, 1, 92

    /* 9b: Trigger S-mode Timer Interrupt via mip.STIP */
    li s8, 5
    li t0, 1
    slli t0, t0, 63
    or s8, s8, t0                  /* expected scause = (1<<63) | 5 (STI) */
    li s11, 0
    li s9, CAUSE_ECALL_S
    li s10, 0
    la s7, t9b_done

    li t0, MIP_STIP
    csrs mip, t0

    csrr t0, mstatus
    li t1, ~MSTATUS_MPP_MASK
    and t0, t0, t1
    li t1, MSTATUS_MPP_S | MSTATUS_SIE
    or t0, t0, t1
    csrw mstatus, t0
    la t0, t9b_smode
    csrw mepc, t0
    mret

t9b_smode:
    nop
    nop
    nop
    nop
    EXPECT_EQ s11, 1, 93
    ecall
    TEST_FAIL 94

t9b_done:
    EXPECT_EQ s10, 1, 95
    li t0, MIP_STIP | MIP_SSIP
    csrc mip, t0

    /* ALL TESTS PASSED! */
    TEST_PASS

fail_test_1:
    TEST_FAIL 10
fail_test_2:
    TEST_FAIL 20
fail_test_3:
    TEST_FAIL 30
fail_test_4_mprv:
    TEST_FAIL 42

    /* =====================================================================
     * M-mode Trap Handler
     * Captures mstatus in s6, verifies mcause == s9, increments s10,
     * and returns to M-mode at address in s7.
     * ===================================================================== */
    .align 4
m_trap_handler:
    csrr s6, mstatus
    csrr t0, mcause
    bne t0, s9, m_trap_unexpected
    addi s10, s10, 1

    /* Force return to M-mode (MPP = 3) at s7 */
    csrr t1, mstatus
    li t2, MSTATUS_MPP_M
    or t1, t1, t2
    csrw mstatus, t1
    csrw mepc, s7
    mret

m_trap_unexpected:
    /* Encode unexpected mcause into fail code: 200 + (mcause & 0x3f) */
    andi t0, t0, 0x3f
    addi t0, t0, 200
    slli t0, t0, 1
    ori t0, t0, 1
    la t1, tohost
    sd t0, 0(t1)
#ifdef QEMU_TEST_EXIT
    li t1, QEMU_TEST_ADDR
    slli t0, t0, 15
    li t2, QEMU_TEST_FAIL
    or t0, t0, t2
    sw t0, 0(t1)
#endif
1:  j 1b

    /* =====================================================================
     * S-mode Trap Handler
     * Verifies scause == s8, increments s11.
     * - For U-mode ECALL (cause 8): verifies SPP == 0 and jumps to t5_smode_after_u_ecall
     * - For SSI (cause (1<<63)|1): clears sip.SSIP and returns via sret
     * - For STI (cause (1<<63)|5): disables sie.STIE (since STIP is M-cleared) and returns via sret
     * ===================================================================== */
    .align 4
s_trap_handler:
    csrr t0, scause
    bne t0, s8, s_trap_unexpected
    addi s11, s11, 1

    /* Check if interrupt (MSB == 1) */
    bltz t0, s_trap_irq

    /* Synchronous U-mode ECALL (cause 8) */
    csrr t1, sstatus
    andi t1, t1, MSTATUS_SPP
    bnez t1, s_trap_unexpected     /* SPP must be 0 (U-mode) */
    /* Return to S-mode at t5_smode_after_u_ecall */
    li t1, MSTATUS_SPP
    csrs sstatus, t1
    la t1, t5_smode_after_u_ecall
    csrw sepc, t1
    sret

s_trap_irq:
    andi t1, t0, 0x1F
    li t2, 1
    beq t1, t2, s_clear_ssi
    li t2, 5
    beq t1, t2, s_clear_sti
    j s_trap_unexpected

s_clear_ssi:
    li t1, MIP_SSIP
    csrc sip, t1
    sret

s_clear_sti:
    /* Clear STIE so interrupt doesn't re-fire before returning to M-mode */
    li t1, MIP_STIP
    csrc sie, t1
    sret

s_trap_unexpected:
    TEST_FAIL 250

    .section .tohost, "aw", @progbits
    .align 6
    .globl tohost
tohost:
    .dword 0
    .globl fromhost
fromhost:
    .dword 0
