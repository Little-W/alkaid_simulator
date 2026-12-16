/*
 * High-Intensity Directed Hazard Stress Suite (RV64IMAC) for Alkaid P8 Core
 *
 * Memory Map (matches verif/p8_tb/sw/link.ld):
 *   RAM:      0x8000_0000 .. 0x801F_FFFF (2 MB, _start at 0x8000_0000)
 *   Scratch:  0x8010_0000 .. 0x8017_FFFF
 *   Stack:    0x801F_0000
 *   UART TX:  0x1000_0000 (byte write prints char)
 *   tohost:   0x1000_0008 (1 = PASS, (subtest_id << 1) | 1 = FAIL)
 *
 * Subtests:
 *   H1 (0x11..0x13): Back-to-back ALU RAW + WAW (LD/MUL/DIV vs ALU) + WAR (3-wide)
 *   H2 (0x21..0x23): Speculative branch mispredict + store kill + reg/GHR/RAS recovery
 *   H3 (0x31..0x33): Memory aliasing, STLF, partial-overlap, 4-bank conflict, cacheline-cross
 *   H4 (0x41..0x43): MUL/DIV OoO completion + branch flush mid-DIV / mid-MUL
 *   H5 (0x51..0x53): RVC 16/32 cross-16B-boundary + RVC/32b branches at halfword offsets 6 & 7
 *   H6 (0x61..0x64): CSR serialization + ECALL/MRET + Illegal Insn (cause=2) + FENCE.I SMC
 */

    .equ UART_TX_ADDR,  0x10000000
    .equ TOHOST_ADDR,   0x10000008
    .equ SCRATCH_BASE,  0x80100000
    .equ STACK_TOP,     0x801F0000

    .macro CHECK_EQ reg, exp
        li      t6, \exp
        bne     \reg, t6, fail
    .endm

    .macro PRINT_STR label
        la      t5, \label
        li      t6, UART_TX_ADDR
    99:
        lbu     t4, 0(t5)
        beqz    t4, 98f
        sb      t4, 0(t6)
        addi    t5, t5, 1
        j       99b
    98:
    .endm

    .section .text.init, "ax", @progbits
    .global _start

_start:
    csrw    mie, zero
    csrw    mstatus, zero
    li      sp, STACK_TOP

    la      t0, default_trap_handler
    csrw    mtvec, t0

/* ============================================================================
 * H1: Back-to-Back ALU RAW + WAW + WAR Chains
 * ============================================================================ */
h1_start:
    /* --- H1a: 1-cycle, 2-cycle, 3-cycle RAW chains (64-bit & 32-bit W) --- */
    li      s11, 0x11

    /* 1-cycle tight RAW chain */
    li      a0, 0x123456789ABCDEF0
    addi    a0, a0, 0x111           /* 0x123456789ABCE001 */
    slli    a0, a0, 4               /* 0x23456789ABCE0010 */
    xori    a0, a0, 0x5A5           /* 0x23456789ABCE05B5 */
    srli    a0, a0, 3               /* 0x0468ACF13579C0B6 */
    addiw   a0, a0, -1              /* 0x000000003579C0B5 */
    slliw   a0, a0, 2               /* 0xFFFFFFFFD5E702D4 */
    sraiw   a0, a0, 4               /* 0xFFFFFFFFFD5E702D */
    CHECK_EQ a0, 0xFFFFFFFFFD5E702D

    /* 2-cycle and 3-cycle interleaved RAW chains */
    li      a1, 10
    li      a2, 20
    li      a3, 30
    add     a1, a1, a2              /* a1 = 30 */
    add     a2, a2, a3              /* a2 = 50 (indep of a1) */
    sub     a3, a1, a3              /* a3 = 0  (2-cycle RAW on a1) */
    add     a1, a1, a2              /* a1 = 80 (2-cycle RAW on a2, 3-cycle on a1) */
    xor     a2, a2, a3              /* a2 = 50 (2-cycle RAW on a3) */
    add     a3, a1, a2              /* a3 = 130 */
    sub     a1, a3, a2              /* a1 = 80 */
    add     a0, a1, a3              /* a0 = 210 */
    CHECK_EQ a0, 210
    CHECK_EQ a1, 80
    CHECK_EQ a2, 50
    CHECK_EQ a3, 130

    /* --- H1b: Rapid WAW overwrites across Load / MUL / DIV / ALU --- */
    li      s11, 0x12

    /* Pre-populate 16 distinct 64B cachelines at SCRATCH_BASE + 0x1000 */
    li      s0, SCRATCH_BASE + 0x1000
    li      t0, 0
    li      t1, 16
    li      t2, 0xBAD0BAD0BAD0BAD0
h1b_init_loop:
    sd      t2, 0(s0)
    addi    s0, s0, 64
    addi    t0, t0, 1
    blt     t0, t1, h1b_init_loop

    /* Loop: cold/bank-conflicting LD x5 immediately overwritten by ADDI x5 */
    li      s0, SCRATCH_BASE + 0x1000
    li      t0, 0
    li      t1, 16
    li      s2, 0x0000000012345679
    li      s3, 0x0000000000000013
h1b_waw_loop:
    ld      t3, 0(s0)               /* older slower LD -> t3 (0xBAD0...) */
    addi    t3, zero, 0x123         /* younger 1-cycle ALU -> t3 MUST WIN */
    mul     t4, s2, s3              /* older multi-cycle MUL -> t4 */
    addi    t4, zero, 0x456         /* younger 1-cycle ALU -> t4 MUST WIN */
    div     a4, s2, s3              /* older long-latency DIV -> a4 */
    addi    a4, zero, 0x789         /* younger 1-cycle ALU -> a4 MUST WIN */

    /* Triple WAW: LD -> MUL -> DIV -> ADDI all targeting a5 */
    ld      a5, 0(s0)
    mul     a5, s2, s3
    div     a5, s2, s3
    addi    a5, zero, 0x321

    /* Drain ~36 cycles with independent ALU ops so older DIV/LD complete */
    li      a6, 0
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1
    addi    a6, a6, 1

    CHECK_EQ t3, 0x123
    CHECK_EQ t4, 0x456
    CHECK_EQ a4, 0x789
    CHECK_EQ a5, 0x321
    CHECK_EQ a6, 12

    addi    s0, s0, 64
    addi    t0, t0, 1
    blt     t0, t1, h1b_waw_loop

    /* --- H1c: WAR hazards across 3-wide issue groups --- */
    li      s11, 0x13

    /* 3-wide ALU WAR: instr0 reads s0,s1; instr1 & instr2 overwrite s0,s1 */
    li      s0, 100
    li      s1, 200
    add     a0, s0, s1              /* must read 100 + 200 = 300 */
    addi    s0, s0, 11              /* s0 = 111 */
    addi    s1, s1, 22              /* s1 = 222 */
    CHECK_EQ a0, 300
    CHECK_EQ s0, 111
    CHECK_EQ s1, 222

    /* Multi-cycle MUL WAR: MUL reads s2,s3 while younger ALUs overwrite s2,s3 */
    li      s2, 13
    li      s3, 17
    mul     a1, s2, s3              /* must compute 13 * 17 = 221 */
    addi    s2, zero, 99
    addi    s3, zero, 88
    CHECK_EQ a1, 221
    CHECK_EQ s2, 99
    CHECK_EQ s3, 88

    /* Load base-pointer WAR in 3-wide group */
    li      s4, SCRATCH_BASE + 0x1800
    li      t0, 0x1111222233334444
    li      t1, 0x5555666677778888
    sd      t0, 0(s4)
    sd      t1, 64(s4)

    ld      a2, 0(s4)               /* must load from SCRATCH_BASE + 0x1800 */
    addi    s4, s4, 64              /* base overwritten immediately */
    ld      a3, 0(s4)               /* must load from SCRATCH_BASE + 0x1840 */
    addi    s4, s4, 64
    CHECK_EQ a2, 0x1111222233334444
    CHECK_EQ a3, 0x5555666677778888

    /* Store data + base WAR in 3-wide group */
    li      s5, 0xAAAABBBBCCCCDDDD
    li      s6, SCRATCH_BASE + 0x1900
    sd      s5, 0(s6)
    addi    s5, zero, 0x555
    addi    s6, s6, 8
    ld      a4, -8(s6)
    CHECK_EQ a4, 0xAAAABBBBCCCCDDDD
    CHECK_EQ s5, 0x555

    PRINT_STR msg_h1_pass

/* ============================================================================
 * H2: Speculative Branch Mispredict + Store Kill + Register/GHR/RAS Recovery
 * ============================================================================ */
h2_start:
    /* --- H2a: Tight LFSR-driven unpredictable branches w/ speculative stores & reg clobbers --- */
    li      s11, 0x21

    /* Fill 8 sentinel dwords at SCRATCH_BASE + 0x4000 with 0xCAFEBABEDEADBEEF */
    li      s0, SCRATCH_BASE + 0x4000
    li      s1, 0xCAFEBABEDEADBEEF
    sd      s1, 0(s0)
    sd      s1, 8(s0)
    sd      s1, 16(s0)
    sd      s1, 24(s0)
    sd      s1, 32(s0)
    sd      s1, 40(s0)
    sd      s1, 48(s0)
    sd      s1, 56(s0)

    /* Live sentinel registers that must NEVER be clobbered by speculative path */
    li      s2, 0x123456789ABCDEF0
    li      s3, 0xFEDCBA9876543210
    li      s4, 0x0F0F0F0F0F0F0F0F

    /* 16-bit Galois LFSR (poly 0xB400) for 64 unpredictable branch outcomes */
    li      t0, 0xACE1              /* LFSR state */
    li      t1, 0                   /* iter */
    li      t2, 64                  /* limit */
    li      a0, 0                   /* taken_count */
    li      a1, 0                   /* not_taken_count */
    li      a2, 0xB400              /* LFSR tap */
    li      a3, 0xDEAD0000DEAD0000  /* poison store data */

h2a_loop:
    andi    t3, t0, 1
    srli    t0, t0, 1
    beqz    t3, h2a_lfsr_no_tap
    xor     t0, t0, a2
h2a_lfsr_no_tap:
    /* Branch on LSB of LFSR (hard to predict) */
    andi    t4, t0, 1
    bnez    t4, h2a_taken_path

    /* Not-taken path */
    addi    a1, a1, 1
    j       h2a_after_branch

    /* Dead speculative trap zone right after unconditional j */
    sd      a3, 0(s0)
    addi    s2, zero, 0x111
    addi    s3, zero, 0x222

h2a_taken_path:
    addi    a0, a0, 1
    /* Secondary always-taken branch whose fall-through has speculative stores/clobbers */
    beq     t4, t4, h2a_after_branch
    sd      a3, 8(s0)
    sw      a3, 16(s0)
    sb      a3, 24(s0)
    addi    s2, s2, 0x777
    xor     s3, s3, a3
    mul     s4, s4, t0

h2a_after_branch:
    /* Another unpredictable branch with speculative store in taken-shadow */
    andi    t5, t0, 2
    beqz    t5, h2a_skip_shadow
    /* Only executes when bit 1 == 1: harmless op */
    addi    zero, zero, 0
    j       h2a_next
h2a_skip_shadow:
    /* Only executes when bit 1 == 0: check a second always-false branch */
    bnez    t5, h2a_poison_zone
    j       h2a_next
h2a_poison_zone:
    sd      a3, 32(s0)
    sd      a3, 40(s0)
    sd      a3, 48(s0)
    sd      a3, 56(s0)
    li      s2, 0
    li      s3, 0
    li      s4, 0

h2a_next:
    addi    t1, t1, 1
    blt     t1, t2, h2a_loop

    /* Verify taken + not_taken == 64 */
    add     t3, a0, a1
    CHECK_EQ t3, 64

    /* Verify all live registers untouched */
    CHECK_EQ s2, 0x123456789ABCDEF0
    CHECK_EQ s3, 0xFEDCBA9876543210
    CHECK_EQ s4, 0x0F0F0F0F0F0F0F0F

    /* Verify all 8 sentinel memory dwords untouched */
    ld      t3, 0(s0)
    bne     t3, s1, fail
    ld      t3, 8(s0)
    bne     t3, s1, fail
    ld      t3, 16(s0)
    bne     t3, s1, fail
    ld      t3, 24(s0)
    bne     t3, s1, fail
    ld      t3, 32(s0)
    bne     t3, s1, fail
    ld      t3, 40(s0)
    bne     t3, s1, fail
    ld      t3, 48(s0)
    bne     t3, s1, fail
    ld      t3, 56(s0)
    bne     t3, s1, fail

    /* --- H2b: Nested CALL/RET (depth 6) + speculative CALL/RET in mispredict shadow --- */
    li      s11, 0x22
    li      a0, 0
    li      t0, 0
    li      t1, 8
h2b_loop:
    /* Mispredicting branch with a speculative call in its untaken shadow */
    andi    t2, t0, 1
    bnez    t2, h2b_do_nested
    jal     ra, h2b_lvl1            /* real nested call (depth 6) */
    j       h2b_iter_done
h2b_do_nested:
    jal     ra, h2b_lvl1            /* real nested call (depth 6) */
    beq     t2, t2, h2b_iter_done
    jal     ra, h2b_poison_fn       /* speculative call in shadow -> must NOT corrupt RAS or a0 */
h2b_iter_done:
    addi    t0, t0, 1
    blt     t0, t1, h2b_loop

    /* Each call to h2b_lvl1 adds 1+2+3+4+5+6 = 21; 8 iterations -> 168 */
    CHECK_EQ a0, 168

    /* --- H2c: Indirect JALR alternating target mispredict + speculative store kill --- */
    li      s11, 0x23
    li      s0, SCRATCH_BASE + 0x4100
    li      s1, 0x5A5A5A5A5A5A5A5A
    sd      s1, 0(s0)

    la      s2, h2c_tgt_a
    la      s3, h2c_tgt_b
    li      a0, 0
    li      t0, 0
    li      t1, 16
h2c_loop:
    andi    t2, t0, 1
    bnez    t2, 1f
    mv      t3, s2
    j       2f
1:
    mv      t3, s3
2:
    jalr    ra, t3, 0
    /* Returning here: t0++ */
    addi    t0, t0, 1
    blt     t0, t1, h2c_loop

    /* 8 calls to tgt_a (+3) + 8 calls to tgt_b (+7) = 80 */
    CHECK_EQ a0, 80
    ld      t3, 0(s0)
    CHECK_EQ t3, 0x5A5A5A5A5A5A5A5A

    PRINT_STR msg_h2_pass
    j       h3_start

/* H2b nested subroutines */
h2b_lvl1:
    addi    sp, sp, -8
    sd      ra, 0(sp)
    addi    a0, a0, 1
    jal     ra, h2b_lvl2
    ld      ra, 0(sp)
    addi    sp, sp, 8
    ret
h2b_lvl2:
    addi    sp, sp, -8
    sd      ra, 0(sp)
    addi    a0, a0, 2
    jal     ra, h2b_lvl3
    ld      ra, 0(sp)
    addi    sp, sp, 8
    ret
h2b_lvl3:
    addi    sp, sp, -8
    sd      ra, 0(sp)
    addi    a0, a0, 3
    jal     ra, h2b_lvl4
    ld      ra, 0(sp)
    addi    sp, sp, 8
    ret
h2b_lvl4:
    addi    sp, sp, -8
    sd      ra, 0(sp)
    addi    a0, a0, 4
    jal     ra, h2b_lvl5
    ld      ra, 0(sp)
    addi    sp, sp, 8
    ret
h2b_lvl5:
    addi    sp, sp, -8
    sd      ra, 0(sp)
    addi    a0, a0, 5
    jal     ra, h2b_lvl6
    ld      ra, 0(sp)
    addi    sp, sp, 8
    ret
h2b_lvl6:
    addi    a0, a0, 6
    ret
h2b_poison_fn:
    li      a0, 0xBAD
    ret

/* H2c indirect jump targets */
h2c_tgt_a:
    addi    a0, a0, 3
    ret
    sd      zero, 0(s0)             /* speculative shadow after ret */
h2c_tgt_b:
    addi    a0, a0, 7
    ret
    sd      zero, 0(s0)             /* speculative shadow after ret */

/* ============================================================================
 * H3: Memory Aliasing, STLF, Partial-Overlap & 4-Bank Conflict Storm
 * ============================================================================ */
h3_start:
    /* --- H3a: Full-width STLF, Narrow-from-Wide, Wide-from-Narrow Partial Overlap, Adjacent --- */
    li      s11, 0x31
    li      s0, SCRATCH_BASE + 0x8000

    /* Narrow-from-wide STLF: SD immediately followed by LB/LBU/LH/LHU/LW/LWU */
    li      t0, 0x8192A3B4C5D6E7F8
    sd      t0, 0(s0)
    lb      a0, 0(s0)               /* 0xFFFFFFFFFFFFFFF8 */
    lbu     a1, 0(s0)               /* 0xF8 */
    lb      a2, 7(s0)               /* 0xFFFFFFFFFFFFFF81 */
    lbu     a3, 7(s0)               /* 0x81 */
    lh      a4, 2(s0)               /* 0xFFFFFFFFFFFFC5D6 */
    lhu     a5, 2(s0)               /* 0xC5D6 */
    lw      a6, 4(s0)               /* 0xFFFFFFFF8192A3B4 */
    lwu     a7, 4(s0)               /* 0x000000008192A3B4 */
    CHECK_EQ a0, 0xFFFFFFFFFFFFFFF8
    CHECK_EQ a1, 0x00000000000000F8
    CHECK_EQ a2, 0xFFFFFFFFFFFFFF81
    CHECK_EQ a3, 0x0000000000000081
    CHECK_EQ a4, 0xFFFFFFFFFFFFC5D6
    CHECK_EQ a5, 0x000000000000C5D6
    CHECK_EQ a6, 0xFFFFFFFF8192A3B4
    CHECK_EQ a7, 0x000000008192A3B4

    /* Wide-from-narrow partial-overlap STLF storm */
    li      t0, 0x1122334455667788
    li      t1, 0xAA
    li      t2, 0xBB
    li      t3, 0xCCDD
    li      t4, 0x13579BDF

    sd      t0, 8(s0)
    sb      t1, 9(s0)               /* byte 1 -> 0xAA */
    sb      t2, 13(s0)              /* byte 5 -> 0xBB */
    ld      a0, 8(s0)               /* partial overlap: must merge -> 0x1122BB445566AA88 */
    sh      t3, 10(s0)              /* bytes 2..3 -> 0xCCDD */
    lw      a1, 8(s0)               /* partial overlap: 0xFFFFFFFFCCDDAA88 */
    lwu     a2, 8(s0)               /* partial overlap: 0x00000000CCDDAA88 */
    sw      t4, 12(s0)              /* bytes 4..7 -> 0x13579BDF */
    ld      a3, 8(s0)               /* partial overlap: 0x13579BDFCCDDAA88 */
    CHECK_EQ a0, 0x1122BB445566AA88
    CHECK_EQ a1, 0xFFFFFFFFCCDDAA88
    CHECK_EQ a2, 0x00000000CCDDAA88
    CHECK_EQ a3, 0x13579BDFCCDDAA88

    /* Adjacent byte offsets (must NOT false-forward) */
    li      t0, 0xFF
    li      t1, 0x01
    li      t2, 0x7F
    li      t3, 0x80
    sb      t0, 16(s0)
    sb      t1, 17(s0)
    sb      t2, 18(s0)
    sb      t3, 19(s0)
    lb      a0, 16(s0)
    lb      a1, 17(s0)
    lb      a2, 18(s0)
    lb      a3, 19(s0)
    CHECK_EQ a0, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a1, 0x0000000000000001
    CHECK_EQ a2, 0x000000000000007F
    CHECK_EQ a3, 0xFFFFFFFFFFFFFF80

    /* --- H3b: 4-Bank Conflict Storm (+0, +32, +64, +96 all map to Bank 0) --- */
    li      s11, 0x32
    li      s1, SCRATCH_BASE + 0x8200

    li      t0, 0x1010101010101010
    li      t1, 0x2020202020202020
    li      t2, 0x3030303030303030
    li      t3, 0x4040404040404040
    sd      t0, 0(s1)
    sd      t1, 32(s1)
    sd      t2, 64(s1)
    sd      t3, 96(s1)

    /* Bank 1 conflicting addresses (+8, +40, +72, +104) */
    li      t4, 0x5050505050505050
    li      t5, 0x6060606060606060
    sd      t4, 8(s1)
    sd      t5, 40(s1)

    /* Simultaneous 4-bank-0 conflicting loads interleaved with stores */
    ld      a0, 0(s1)
    ld      a1, 32(s1)
    ld      a2, 64(s1)
    ld      a3, 96(s1)
    sd      t4, 0(s1)               /* overwrite +0 while bank-0 busy */
    ld      a4, 0(s1)               /* STLF to +0 */
    ld      a5, 32(s1)              /* bank-0 conflict */
    sd      t5, 64(s1)              /* overwrite +64 */
    ld      a6, 64(s1)              /* STLF to +64 */
    ld      a7, 8(s1)               /* bank-1 */
    ld      s2, 40(s1)              /* bank-1 conflict */

    CHECK_EQ a0, 0x1010101010101010
    CHECK_EQ a1, 0x2020202020202020
    CHECK_EQ a2, 0x3030303030303030
    CHECK_EQ a3, 0x4040404040404040
    CHECK_EQ a4, 0x5050505050505050
    CHECK_EQ a5, 0x2020202020202020
    CHECK_EQ a6, 0x6060606060606060
    CHECK_EQ a7, 0x5050505050505050
    CHECK_EQ s2, 0x6060606060606060

    /* --- H3c: Cacheline-Boundary Straddling (64B lines) + Multi-Line Aliasing --- */
    li      s11, 0x33
    li      s1, SCRATCH_BASE + 0x8400   /* 64B aligned */

    li      t0, 0xA1A2A3A4A5A6A7A8
    li      t1, 0xB1B2B3B4B5B6B7B8
    sd      t0, 56(s1)              /* last 8B of line 0 */
    sd      t1, 64(s1)              /* first 8B of line 1 */
    ld      a0, 56(s1)
    ld      a1, 64(s1)
    sb      t1, 63(s1)              /* overwrite last byte of line 0 -> 0xB8 */
    sb      t0, 64(s1)              /* overwrite first byte of line 1 -> 0xA8 */
    ld      a2, 56(s1)              /* 0xB8A2A3A4A5A6A7A8 */
    ld      a3, 64(s1)              /* 0xB1B2B3B4B5B6B7A8 */
    CHECK_EQ a0, 0xA1A2A3A4A5A6A7A8
    CHECK_EQ a1, 0xB1B2B3B4B5B6B7B8
    CHECK_EQ a2, 0xB8A2A3A4A5A6A7A8
    CHECK_EQ a3, 0xB1B2B3B4B5B6B7A8

    /* 16-cacheline stride store/load storm with bank-0 conflicts */
    li      s2, SCRATCH_BASE + 0x9000
    li      t0, 0
    li      t1, 16
h3c_wr_loop:
    slli    t2, t0, 6               /* offset = i * 64 */
    add     t3, s2, t2
    addi    t4, t0, 0x100
    sd      t4, 0(t3)
    addi    t0, t0, 1
    blt     t0, t1, h3c_wr_loop

    li      t0, 0
    li      a4, 0
h3c_rd_loop:
    slli    t2, t0, 6
    add     t3, s2, t2
    ld      t4, 0(t3)
    add     a4, a4, t4
    addi    t0, t0, 1
    blt     t0, t1, h3c_rd_loop

    /* sum_{i=0..15} (i + 256) = 120 + 4096 = 4216 */
    CHECK_EQ a4, 4216

    PRINT_STR msg_h3_pass

/* ============================================================================
 * H4: MUL/DIV OoO Completion + Branch Flush Mid-DIV / Mid-MUL
 * ============================================================================ */
h4_start:
    /* --- H4a: Long-latency DIV/REM interleaved with independent ALU & Load --- */
    li      s11, 0x41
    li      s0, SCRATCH_BASE + 0xA000
    li      t0, 0x7777777777777777
    sd      t0, 0(s0)

    li      s1, 0x00123456789ABCDE
    li      s2, 0x0000000000000137  /* 311 */
    divu    a0, s1, s2              /* long-latency DIVU */
    /* Independent ALU & Load ops while DIVU is in flight */
    ld      a1, 0(s0)
    addi    a2, zero, 42
    add     a3, a2, a2              /* 84 */
    remu    a4, s1, s2              /* back-to-back REMU */
    /* Verify: a0 * s2 + a4 == s1 */
    mul     t1, a0, s2
    add     t1, t1, a4
    bne     t1, s1, fail
    CHECK_EQ a1, 0x7777777777777777
    CHECK_EQ a2, 42
    CHECK_EQ a3, 84

    /* --- H4b: Back-to-back MUL/MULH/MULW chains interleaved with ALU/Load --- */
    li      s11, 0x42
    li      s1, 0x0000000100000003
    li      s2, 0x0000000200000005
    mul     a0, s1, s2              /* (2^32+3)*(2^33+5) = 2^65 + 11*2^32 + 15 -> low64 = 0x0000000B0000000F */
    mulhu   a1, s1, s2              /* high64 = 2 */
    mulw    a2, s1, s2              /* 3 * 5 = 15 */
    addi    a3, a2, 100             /* RAW on MULW -> 115 */
    mul     a4, a3, a1              /* RAW on ALU & MULHU -> 230 */
    CHECK_EQ a0, 0x0000000B0000000F
    CHECK_EQ a1, 2
    CHECK_EQ a2, 15
    CHECK_EQ a3, 115
    CHECK_EQ a4, 230

    /* --- H4c: Branch Flush Mid-DIV and Mid-MUL --- */
    li      s11, 0x43
    li      s0, SCRATCH_BASE + 0xA100
    li      s1, 0xFEEDFACECAFEBEEF
    sd      s1, 0(s0)

    li      s2, 0x0000FFFFFFFF1234  /* dividend */
    li      s3, 17                  /* divisor */
    li      s4, 19                  /* poison divisor */
    /* Expected quotient: 0x0000FFFFFFFF1234 / 17 = 0x00000F0F0F0F0111 ... compute once */
    divu    a7, s2, s3              /* reference quotient (no branch) */

    li      s6, 0x5555AAAA5555AAAA  /* sentinel reg for speculative DIV */
    li      s7, 0x3333CCCC3333CCCC  /* sentinel reg for speculative MUL */

    li      t0, 0
    li      t1, 16
h4c_loop:
    /* Older pre-branch DIV: MUST commit cleanly despite following branch mispredict */
    divu    s5, s2, s3

    /* Unpredictable alternating branch */
    andi    t2, t0, 1
    bnez    t2, h4c_alt_path

    /* Path A: branch is always-taken, shadow has speculative DIV/MUL targeting s6/s7 */
    beq     t2, zero, h4c_after_flush
    divu    s6, s2, s4              /* speculative DIV in shadow -> MUST BE KILLED */
    mul     s7, s2, s4              /* speculative MUL in shadow -> MUST BE KILLED */
    sd      zero, 0(s0)             /* speculative store -> MUST BE KILLED */
    j       h4c_after_flush

h4c_alt_path:
    /* Path B: branch is always-taken, shadow has speculative DIV/MUL targeting s6/s7 */
    bnez    t2, h4c_after_flush
    divu    s6, s2, s3              /* speculative DIV in shadow -> MUST BE KILLED */
    mul     s7, s2, s3              /* speculative MUL in shadow -> MUST BE KILLED */
    sd      zero, 0(s0)

h4c_after_flush:
    /* Wait 32 cycles so any un-killed speculative DIV/MUL would write back to s6/s7 */
    li      t3, 0
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1
    addi    t3, t3, 1

    bne     s5, a7, fail
    CHECK_EQ s6, 0x5555AAAA5555AAAA
    CHECK_EQ s7, 0x3333CCCC3333CCCC
    ld      t4, 0(s0)
    bne     t4, s1, fail

    addi    t0, t0, 1
    blt     t0, t1, h4c_loop

    PRINT_STR msg_h4_pass

/* ============================================================================
 * H5: RVC 16/32 Cross-16B-Boundary + Branches at Halfword Offsets 6 and 7
 * ============================================================================ */
h5_start:
    /* --- H5a: Dense RVC + 32-bit straddling multiple 16B fetch boundaries --- */
    li      s11, 0x51
    li      s0, SCRATCH_BASE + 0xB000

    .option push
    .option rvc
    .balign 16
    /* Packet 0: offsets 0..15, with 32-bit instr at offset 14 (straddles to +18) */
    c.li    a0, 1                   /* +0  (2B) */
    c.li    a1, 2                   /* +2  (2B) */
    c.add   a0, a1                  /* +4  (2B): a0 = 3 */
    c.addi  a0, 4                   /* +6  (2B): a0 = 7 */
    c.sd    a0, 0(s0)               /* +8  (2B) */
    c.ld    a2, 0(s0)               /* +10 (2B): a2 = 7 */
    c.addi  a2, 3                   /* +12 (2B): a2 = 10 */
    .option norvc
    addi    a2, a2, 50              /* +14 (4B): STRADDLES 16B boundary! a2 = 60 */
    /* Packet 1: starts at +18 */
    add     a3, a2, a0              /* +18 (4B): a3 = 67 */
    .option rvc
    c.addi  a3, 3                   /* +22 (2B): a3 = 70 */
    c.sd    a3, 8(s0)               /* +24 (2B) */
    c.ld    a4, 8(s0)               /* +26 (2B): a4 = 70 */
    c.addi  a4, 5                   /* +28 (2B): a4 = 75 */
    .option norvc
    addi    a4, a4, 25              /* +30 (4B): STRADDLES 32B boundary! a4 = 100 */
    .option pop

    CHECK_EQ a0, 7
    CHECK_EQ a2, 60
    CHECK_EQ a3, 70
    CHECK_EQ a4, 100

    /* --- H5b: RVC branches (c.beqz / c.bnez) at halfword offsets 6 (+12) & 7 (+14) --- */
    li      s11, 0x52
    li      a0, 0                   /* accumulator */
    li      a1, 0                   /* loop counter 0..7 */
    li      a2, 8

    .option push
    .option rvc
    .balign 16
h5b_loop:
    /* +0..+11: 6 compressed ops (12 bytes) */
    c.addi  a0, 1                   /* +0  (2B) */
    c.mv    a3, a1                  /* +2  (2B) */
    c.andi  a3, 1                   /* +4  (2B) */
    c.nop                           /* +6  (2B) */
    c.nop                           /* +8  (2B) */
    c.nop                           /* +10 (2B) */
    /* Halfword offset 6 (byte +12): c.beqz (taken when even, not-taken when odd) */
    c.beqz  a3, h5b_even            /* +12 (2B) */
    /* Halfword offset 7 (byte +14): c.bnez (always taken when odd) */
    c.bnez  a3, h5b_odd             /* +14 (2B) */
    .option norvc
    j       fail                    /* +16 (4B): unreachable */
    .option rvc
h5b_even:
    c.addi  a0, 10                  /* even: +10 */
    c.j     h5b_next
h5b_odd:
    c.addi  a0, 20                  /* odd: +20 */
h5b_next:
    c.addi  a1, 1
    .option norvc
    blt     a1, a2, h5b_loop
    .option pop

    /* 8 * 1 + 4 * 10 + 4 * 20 = 8 + 40 + 80 = 128 */
    CHECK_EQ a0, 128

    /* --- H5c: 32-bit branch at halfword offset 7 (byte +14, straddling 16B boundary!) --- */
    li      s11, 0x53
    li      a0, 0
    li      a1, 0
    li      a2, 8

    .option push
    .option rvc
    .balign 16
h5c_loop:
    /* 7 compressed ops = 14 bytes -> next instruction is at byte +14 (halfword 7) */
    c.mv    a3, a1                  /* +0  (2B) */
    c.andi  a3, 1                   /* +2  (2B) */
    c.addi  a0, 1                   /* +4  (2B) */
    c.nop                           /* +6  (2B) */
    c.nop                           /* +8  (2B) */
    c.nop                           /* +10 (2B) */
    c.nop                           /* +12 (2B) */
    .option norvc
    /* 32-bit BNE at byte +14 -> straddles 16B boundary (+14..+17)! */
    bne     a3, zero, h5c_taken     /* +14 (4B) */
    addi    a0, a0, 5               /* not-taken: +5 */
    j       h5c_next
h5c_taken:
    addi    a0, a0, 9               /* taken: +9 */
h5c_next:
    addi    a1, a1, 1
    blt     a1, a2, h5c_loop
    .option pop

    /* 8 * 1 + 4 * 5 + 4 * 9 = 8 + 20 + 36 = 64 */
    CHECK_EQ a0, 64

    PRINT_STR msg_h5_pass

/* ============================================================================
 * H6: CSR Serialization / ECALL / Illegal Instruction (cause=2) / FENCE.I SMC
 * ============================================================================ */
h6_start:
    /* --- H6a: CSRRW/CSRRS/CSRRC interleaved with in-flight MUL/DIV/Load --- */
    li      s11, 0x61
    li      s0, SCRATCH_BASE + 0xC000
    li      t0, 0x1122334455667788
    sd      t0, 0(s0)

    li      s1, 12345
    li      s2, 67
    li      t1, 0xA5A5A5A500000000
    li      t2, 0x0000000000000F0F
    li      t3, 0x00000000000000FF

    /* In-flight MUL + DIV + LD right before CSR ops */
    mul     a0, s1, s2              /* 827115 */
    divu    a1, s1, s2              /* 184 */
    ld      a2, 0(s0)
    csrrw   zero, mscratch, t1
    csrrs   a3, mscratch, t2        /* a3 = 0xA5A5A5A500000000, mscratch |= 0xF0F */
    csrrc   a4, mscratch, t3        /* a4 = 0xA5A5A5A500000F0F, mscratch &= ~0xFF */
    csrr    a5, mscratch            /* a5 = 0xA5A5A5A500000F00 */

    CHECK_EQ a0, 827115
    CHECK_EQ a1, 184
    CHECK_EQ a2, 0x1122334455667788
    CHECK_EQ a3, 0xA5A5A5A500000000
    CHECK_EQ a4, 0xA5A5A5A500000F0F
    CHECK_EQ a5, 0xA5A5A5A500000F00

    /* --- H6b: ECALL / MRET with in-flight MUL & Load --- */
    li      s11, 0x62
    la      t0, h6_trap_handler
    csrw    mtvec, t0

    li      s10, 0
    li      s9, 11                  /* expected mcause = 11 (M-mode ECALL) */
    li      s1, 99
    li      s2, 101
    mul     a0, s1, s2              /* 9999 */
    ld      a1, 0(s0)
    .option push
    .option norvc
    ecall
    .option pop
    CHECK_EQ s10, 0xCAFE
    CHECK_EQ a0, 9999
    CHECK_EQ a1, 0x1122334455667788

    /* --- H6c: Illegal Instruction Trap (cause = 2) --- */
    li      s11, 0x63
    li      s10, 0
    li      s9, 2                   /* expected mcause = 2 (Illegal Instruction) */
    la      s8, h6c_illegal_insn
    .option push
    .option norvc
h6c_illegal_insn:
    .word   0xFFFFFFFF              /* 32-bit illegal instruction (bits[1:0] == 11) */
    .option pop
    CHECK_EQ s10, 0xBEEF

    /* Restore default trap handler */
    la      t0, default_trap_handler
    csrw    mtvec, t0

    /* --- H6d: FENCE.I Self-Modifying Code (SMC) Test --- */
    li      s11, 0x64
    li      s0, SCRATCH_BASE + 0x20000  /* executable RAM at 0x8012_0000 */

    /* Emit: addi a0, zero, 0x111 (0x11100513) ; jalr zero, ra, 0 (0x00008067) */
    li      t0, 0x11100513
    li      t1, 0x00008067
    sw      t0, 0(s0)
    sw      t1, 4(s0)
    fence.i

    li      a0, 0
    jalr    ra, s0, 0
    CHECK_EQ a0, 0x111

    /* Self-modify instruction 0 in-place: addi a0, zero, 0x222 (0x22200513) */
    li      t0, 0x22200513
    sw      t0, 0(s0)
    fence.i

    li      a0, 0
    jalr    ra, s0, 0
    CHECK_EQ a0, 0x222

    PRINT_STR msg_h6_pass

/* ============================================================================
 * ALL HAZARD TESTS PASSED
 * ============================================================================ */
pass:
    PRINT_STR msg_all_pass
    li      t0, TOHOST_ADDR
    li      t1, 1
    sd      t1, 0(t0)
1:
    j       1b

/* ============================================================================
 * FAILURE: Write (subtest_id << 1) | 1 to tohost
 * ============================================================================ */
fail:
    slli    t1, s11, 1
    ori     t1, t1, 1
    li      t0, TOHOST_ADDR
    sd      t1, 0(t0)
1:
    j       1b

/* ============================================================================
 * Trap Handlers
 * ============================================================================ */
    .balign 4
h6_trap_handler:
    csrr    t0, mcause
    bne     t0, s9, fail
    li      t1, 11
    beq     t0, t1, h6_ecall_ret
    li      t1, 2
    beq     t0, t1, h6_ill_ret
    j       fail

h6_ecall_ret:
    li      s10, 0xCAFE
    csrr    t0, mepc
    addi    t0, t0, 4
    csrw    mepc, t0
    mret

h6_ill_ret:
    csrr    t0, mepc
    bne     t0, s8, fail            /* verify mepc matches illegal instruction PC */
    li      s10, 0xBEEF
    addi    t0, t0, 4
    csrw    mepc, t0
    mret

    .balign 4
default_trap_handler:
    li      t0, TOHOST_ADDR
    li      t1, 0xDEAD
    sd      t1, 0(t0)
1:
    j       1b

    .section .rodata
msg_h1_pass:  .asciz "H1 (RAW/WAW/WAR) PASS\n"
msg_h2_pass:  .asciz "H2 (Branch/StoreKill/RAS) PASS\n"
msg_h3_pass:  .asciz "H3 (STLF/Partial/4Bank/CL) PASS\n"
msg_h4_pass:  .asciz "H4 (MUL/DIV OoO+Flush) PASS\n"
msg_h5_pass:  .asciz "H5 (RVC Cross-16B+Off14) PASS\n"
msg_h6_pass:  .asciz "H6 (CSR/Trap/FENCE.I) PASS\n"
msg_all_pass: .asciz "HAZARD_STRESS PASS\n"
