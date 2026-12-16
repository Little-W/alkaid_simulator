/*
 * Self-checking bare-metal RV64 Zba / Zbb / Zbs / Zbc / Zicond Directed Test
 * for Alkaid P8 Core (XLEN=64)
 *
 * Memory Map (matching verif/p8_tb/sw/smoke_rv64imac.S):
 *   RAM:      0x8000_0000 .. 0x801F_FFFF (2 MB, reset PC = 0x8000_0000)
 *   Stack:    0x801F_0000
 *   UART TX:  0x1000_0000 (byte write prints character to stdout)
 *   tohost:   0x1000_0008 (write 1 = PASS; write (test_id << 1) | 1 = FAIL)
 *
 * Tests:
 *   Test 1: Zba    (8 ops):  add.uw, sh1add, sh1add.uw, sh2add, sh2add.uw,
 *                            sh3add, sh3add.uw, slli.uw
 *   Test 2: Zbb    (24 ops): andn, orn, xnor, clz, clzw, ctz, ctzw, cpop, cpopw,
 *                            max, maxu, min, minu, sext.b, sext.h, zext.h,
 *                            rol, rolw, ror, rorw, rori, roriw, orc.b, rev8
 *   Test 3: Zbs    (8 ops):  bclr, bclri, bext, bexti, binv, binvi, bset, bseti
 *   Test 4: Zbc    (3 ops):  clmul, clmulh, clmulr
 *   Test 5: Zicond (2 ops):  czero.eqz, czero.nez (via .insn r macros)
 */

    .option arch, +zba, +zbb, +zbc, +zbs

    .equ UART_TX_ADDR,  0x10000000
    .equ TOHOST_ADDR,   0x10000008
    .equ STACK_TOP,     0x801F0000

    .macro CHECK_EQ reg, exp
        li      t6, \exp
        bne     \reg, t6, fail
    .endm

    /* Zicond R-type encodings (opcode=0x33, funct7=0x07, funct3=5/7) for GCC 12.2 / binutils 2.40 */
    .macro CZERO_EQZ rd, rs1, rs2
        .insn r 0x33, 5, 0x07, \rd, \rs1, \rs2
    .endm

    .macro CZERO_NEZ rd, rs1, rs2
        .insn r 0x33, 7, 0x07, \rd, \rs1, \rs2
    .endm

    .section .text.init, "ax", @progbits
    .global _start

_start:
    /* Disable interrupts and initialize stack pointer */
    csrw    mie, zero
    csrw    mstatus, zero
    li      sp, STACK_TOP

    /* Install default trap handler (writes 0xDEAD to tohost on unexpected trap) */
    la      t0, default_trap_handler
    csrw    mtvec, t0

/* ============================================================================
 * TEST 1: Zba (Address Generation) — 8 RV64 instructions
 *   add.uw, sh1add, sh1add.uw, sh2add, sh2add.uw, sh3add, sh3add.uw, slli.uw
 * ============================================================================ */
test1_zba:
    li      s11, 1

    li      s0, 0x0123456789ABCDEF
    li      s1, 0xFEDCBA9876543210
    li      s2, 0xFFFFFFFF80000005  /* upper 32b all-1s, lower 32b sign bit set */
    li      s3, 0xFFFFFFFFFFFFFFFF  /* all-ones */
    li      s4, 0x0000000000000100
    li      s5, 0x0000000000000010

    /* add.uw: zero-extends rs1[31:0] then adds rs2 */
    add.uw  a0, s2, s4
    add.uw  a1, s3, zero
    li      t0, 1
    add.uw  a2, s3, t0
    add.uw  a3, zero, zero
    CHECK_EQ a0, 0x0000000080000105
    CHECK_EQ a1, 0x00000000FFFFFFFF
    CHECK_EQ a2, 0x0000000100000000
    CHECK_EQ a3, 0x0000000000000000

    /* sh1add / sh2add / sh3add */
    sh1add  a0, s0, s1
    sh2add  a1, s0, s1
    sh3add  a2, s0, s1
    sh1add  a3, s3, zero
    sh3add  a4, zero, s3
    CHECK_EQ a0, 0x0123456789ABCDEE
    CHECK_EQ a1, 0x0369D0369D0369CC
    CHECK_EQ a2, 0x07F6E5D4C3B2A188
    CHECK_EQ a3, 0xFFFFFFFFFFFFFFFE
    CHECK_EQ a4, 0xFFFFFFFFFFFFFFFF

    /* sh1add.uw / sh2add.uw / sh3add.uw (zero-extend rs1[31:0] before shift) */
    sh1add.uw a0, s2, s5
    sh2add.uw a1, s2, s5
    sh3add.uw a2, s2, s5
    sh1add.uw a3, zero, zero
    CHECK_EQ a0, 0x000000010000001A
    CHECK_EQ a1, 0x0000000200000024
    CHECK_EQ a2, 0x0000000400000038
    CHECK_EQ a3, 0x0000000000000000

    /* slli.uw: shift=0, shift=31, shift=63, zero input */
    slli.uw a0, s2, 0
    slli.uw a1, s2, 31
    slli.uw a2, s2, 63
    slli.uw a3, zero, 31
    CHECK_EQ a0, 0x0000000080000005
    CHECK_EQ a1, 0x4000000280000000
    CHECK_EQ a2, 0x8000000000000000
    CHECK_EQ a3, 0x0000000000000000

/* ============================================================================
 * TEST 2: Zbb (Basic Bit-Manipulation) — 24 RV64 instructions
 * ============================================================================ */
test2_zbb:
    li      s11, 2

    li      s0, 0x0123456789ABCDEF
    li      s1, 0x0F0F0F0F0F0F0F0F
    li      s2, 0xFFFFFFFFFFFFFFFF  /* all-ones (-1) */
    li      s3, 0x8000000000000000  /* INT64_MIN (sign bit) */
    li      s4, 0x7FFFFFFFFFFFFFFF  /* INT64_MAX */

    /* 2a. andn / orn / xnor */
    andn    a0, s0, s1
    orn     a1, s0, s1
    xnor    a2, s0, s1
    andn    a3, s2, s2
    orn     a4, zero, zero
    xnor    a5, s2, zero
    CHECK_EQ a0, 0x0020406080A0C0E0
    CHECK_EQ a1, 0xF1F3F5F7F9FBFDFF
    CHECK_EQ a2, 0xF1D3B597795B3D1F
    CHECK_EQ a3, 0x0000000000000000
    CHECK_EQ a4, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a5, 0x0000000000000000

    /* 2b. clz / ctz / cpop (64-bit) */
    li      t0, 1
    li      t1, 0x80
    clz     a0, s0
    clz     a1, zero
    clz     a2, s2
    clz     a3, s3
    clz     a4, t0
    CHECK_EQ a0, 7
    CHECK_EQ a1, 64
    CHECK_EQ a2, 0
    CHECK_EQ a3, 0
    CHECK_EQ a4, 63

    ctz     a0, s0
    ctz     a1, zero
    ctz     a2, s2
    ctz     a3, s3
    ctz     a4, t1
    CHECK_EQ a0, 0
    CHECK_EQ a1, 64
    CHECK_EQ a2, 0
    CHECK_EQ a3, 63
    CHECK_EQ a4, 7

    cpop    a0, s0
    cpop    a1, zero
    cpop    a2, s2
    cpop    a3, s3
    CHECK_EQ a0, 32
    CHECK_EQ a1, 0
    CHECK_EQ a2, 64
    CHECK_EQ a3, 1

    /* 2c. clzw / ctzw / cpopw (32-bit word variants, ignore upper 32 bits) */
    li      t0, 0xFFFF000000080000
    li      t1, 0xFFFFFFFF00000000
    li      t2, 0xFFFFFFFF80000005
    li      t3, 0x12345678F0F0F0F0
    clzw    a0, t0
    clzw    a1, t1
    clzw    a2, t2
    CHECK_EQ a0, 12
    CHECK_EQ a1, 32
    CHECK_EQ a2, 0

    ctzw    a0, t0
    ctzw    a1, t1
    ctzw    a2, t2
    CHECK_EQ a0, 19
    CHECK_EQ a1, 32
    CHECK_EQ a2, 0

    cpopw   a0, t1
    cpopw   a1, t3
    cpopw   a2, s2
    CHECK_EQ a0, 0
    CHECK_EQ a1, 16
    CHECK_EQ a2, 32

    /* 2d. max / maxu / min / minu (signed vs unsigned edge cases) */
    max     a0, s3, s4              /* INT64_MIN vs INT64_MAX -> INT64_MAX */
    min     a1, s3, s4              /* INT64_MIN vs INT64_MAX -> INT64_MIN */
    maxu    a2, s3, s4              /* 0x8000... vs 0x7FFF... -> 0x8000... */
    minu    a3, s3, s4              /* 0x8000... vs 0x7FFF... -> 0x7FFF... */
    max     a4, s2, zero            /* -1 vs 0 -> 0 */
    min     a5, s2, zero            /* -1 vs 0 -> -1 */
    maxu    a6, s2, zero            /* 0xFFFF... vs 0 -> 0xFFFF... */
    minu    a7, s2, zero            /* 0xFFFF... vs 0 -> 0 */
    CHECK_EQ a0, 0x7FFFFFFFFFFFFFFF
    CHECK_EQ a1, 0x8000000000000000
    CHECK_EQ a2, 0x8000000000000000
    CHECK_EQ a3, 0x7FFFFFFFFFFFFFFF
    CHECK_EQ a4, 0x0000000000000000
    CHECK_EQ a5, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a6, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a7, 0x0000000000000000

    /* 2e. sext.b / sext.h / zext.h */
    li      t0, 0x123456789ABC0080  /* byte=0x80 (neg), half=0x0080 (pos) */
    li      t1, 0x123456789ABC807F  /* byte=0x7F (pos), half=0x807F (neg) */
    sext.b  a0, t0
    sext.b  a1, t1
    sext.h  a2, t0
    sext.h  a3, t1
    zext.h  a4, t1
    zext.h  a5, s2
    CHECK_EQ a0, 0xFFFFFFFFFFFFFF80
    CHECK_EQ a1, 0x000000000000007F
    CHECK_EQ a2, 0x0000000000000080
    CHECK_EQ a3, 0xFFFFFFFFFFFF807F
    CHECK_EQ a4, 0x000000000000807F
    CHECK_EQ a5, 0x000000000000FFFF

    /* 2f. rol / ror / rori (shift = 0, 1, 31, 63, and mod-64 masking) */
    li      t0, 0
    li      t1, 1
    li      t2, 31
    li      t3, 63
    li      t4, 0x44                /* 0x44 & 63 == 4 */
    rol     a0, s0, t0
    rol     a1, s0, t1
    rol     a2, s0, t2
    rol     a3, s0, t3
    rol     a4, s0, t4
    CHECK_EQ a0, 0x0123456789ABCDEF
    CHECK_EQ a1, 0x02468ACF13579BDE
    CHECK_EQ a2, 0xC4D5E6F78091A2B3
    CHECK_EQ a3, 0x8091A2B3C4D5E6F7
    CHECK_EQ a4, 0x123456789ABCDEF0

    ror     a0, s0, t0
    ror     a1, s0, t1
    ror     a2, s0, t2
    ror     a3, s0, t3
    CHECK_EQ a0, 0x0123456789ABCDEF
    CHECK_EQ a1, 0x8091A2B3C4D5E6F7
    CHECK_EQ a2, 0x13579BDE02468ACF
    CHECK_EQ a3, 0x02468ACF13579BDE

    rori    a0, s0, 0
    rori    a1, s0, 1
    rori    a2, s0, 31
    rori    a3, s0, 63
    CHECK_EQ a0, 0x0123456789ABCDEF
    CHECK_EQ a1, 0x8091A2B3C4D5E6F7
    CHECK_EQ a2, 0x13579BDE02468ACF
    CHECK_EQ a3, 0x02468ACF13579BDE

    /* 2g. rolw / rorw / roriw (32-bit rotate + sign-extension to 64-bit) */
    li      t5, 0x1234567880000005  /* upper 32b non-zero, lower 32b bit 31=1 */
    li      t4, 0x21                /* 0x21 & 31 == 1 */
    rolw    a0, t5, t0              /* sh=0  -> 0x80000005 sign-ext */
    rolw    a1, t5, t4              /* sh=1  -> 0x0000000B sign-ext (bit31=0) */
    rolw    a2, t5, t2              /* sh=31 -> 0xC0000002 sign-ext (bit31=1) */
    CHECK_EQ a0, 0xFFFFFFFF80000005
    CHECK_EQ a1, 0x000000000000000B
    CHECK_EQ a2, 0xFFFFFFFFC0000002

    rorw    a0, t5, t0              /* sh=0  -> 0x80000005 sign-ext */
    rorw    a1, t5, t4              /* sh=1  -> 0xC0000002 sign-ext */
    rorw    a2, t5, t2              /* sh=31 -> 0x0000000B sign-ext */
    CHECK_EQ a0, 0xFFFFFFFF80000005
    CHECK_EQ a1, 0xFFFFFFFFC0000002
    CHECK_EQ a2, 0x000000000000000B

    roriw   a0, t5, 0
    roriw   a1, t5, 1
    roriw   a2, t5, 31
    CHECK_EQ a0, 0xFFFFFFFF80000005
    CHECK_EQ a1, 0xFFFFFFFFC0000002
    CHECK_EQ a2, 0x000000000000000B

    /* 2h. orc.b & rev8 (RV64 rev8 uses imm12=0x6b8) */
    li      t0, 0x0001008000FF0000
    orc.b   a0, t0
    orc.b   a1, zero
    orc.b   a2, s2
    CHECK_EQ a0, 0x00FF00FF00FF0000
    CHECK_EQ a1, 0x0000000000000000
    CHECK_EQ a2, 0xFFFFFFFFFFFFFFFF

    rev8    a0, s0
    rev8    a1, zero
    rev8    a2, s3
    CHECK_EQ a0, 0xEFCDAB8967452301
    CHECK_EQ a1, 0x0000000000000000
    CHECK_EQ a2, 0x0000000000000080

/* ============================================================================
 * TEST 3: Zbs (Single-Bit Instructions) — 8 RV64 instructions
 *   bclr, bclri, bext, bexti, binv, binvi, bset, bseti
 * ============================================================================ */
test3_zbs:
    li      s11, 3

    li      s0, 0x0123456789ABCDEF
    li      s2, 0xFFFFFFFFFFFFFFFF
    li      s3, 0x8000000000000000
    li      t0, 0
    li      t1, 31
    li      t2, 63
    li      t3, 0x40                /* 0x40 & 63 == 0 */

    /* bclr / bclri */
    bclr    a0, s2, t0
    bclr    a1, s2, t2
    bclr    a2, s2, t3
    bclri   a3, s2, 0
    bclri   a4, s2, 31
    bclri   a5, s2, 63
    CHECK_EQ a0, 0xFFFFFFFFFFFFFFFE
    CHECK_EQ a1, 0x7FFFFFFFFFFFFFFF
    CHECK_EQ a2, 0xFFFFFFFFFFFFFFFE
    CHECK_EQ a3, 0xFFFFFFFFFFFFFFFE
    CHECK_EQ a4, 0xFFFFFFFF7FFFFFFF
    CHECK_EQ a5, 0x7FFFFFFFFFFFFFFF

    /* bset / bseti */
    bset    a0, zero, t0
    bset    a1, zero, t1
    bset    a2, zero, t2
    bseti   a3, zero, 0
    bseti   a4, zero, 31
    bseti   a5, zero, 63
    CHECK_EQ a0, 0x0000000000000001
    CHECK_EQ a1, 0x0000000080000000
    CHECK_EQ a2, 0x8000000000000000
    CHECK_EQ a3, 0x0000000000000001
    CHECK_EQ a4, 0x0000000080000000
    CHECK_EQ a5, 0x8000000000000000

    /* binv / binvi */
    binv    a0, s0, t1
    binv    a1, zero, t2
    binvi   a2, s0, 31
    binvi   a3, s3, 63
    CHECK_EQ a0, 0x0123456709ABCDEF
    CHECK_EQ a1, 0x8000000000000000
    CHECK_EQ a2, 0x0123456709ABCDEF
    CHECK_EQ a3, 0x0000000000000000

    /* bext / bexti */
    bext    a0, s0, t0
    bext    a1, s0, t1
    bext    a2, s0, t2
    bext    a3, s3, t2
    bexti   a4, s0, 0
    bexti   a5, s0, 31
    bexti   a6, s0, 63
    bexti   a7, s3, 63
    CHECK_EQ a0, 1
    CHECK_EQ a1, 1
    CHECK_EQ a2, 0
    CHECK_EQ a3, 1
    CHECK_EQ a4, 1
    CHECK_EQ a5, 1
    CHECK_EQ a6, 0
    CHECK_EQ a7, 1

/* ============================================================================
 * TEST 4: Zbc (Carry-Less Multiplication) — 3 RV64 instructions
 *   clmul, clmulh, clmulr
 * ============================================================================ */
test4_zbc:
    li      s11, 4

    li      s0, 0x0123456789ABCDEF
    li      s1, 0xFEDCBA9876543210
    li      s2, 0xFFFFFFFFFFFFFFFF
    li      s3, 0x8000000000000000

    /* General 64-bit pair */
    clmul   a0, s0, s1
    clmulh  a1, s0, s1
    clmulr  a2, s0, s1
    CHECK_EQ a0, 0x40A0789828C810F0
    CHECK_EQ a1, 0x00E038D8688850B0
    CHECK_EQ a2, 0x01C071B0D110A160

    /* Edge case: all-ones * all-ones */
    clmul   a0, s2, s2
    clmulh  a1, s2, s2
    clmulr  a2, s2, s2
    CHECK_EQ a0, 0x5555555555555555
    CHECK_EQ a1, 0x5555555555555555
    CHECK_EQ a2, 0xAAAAAAAAAAAAAAAA

    /* Edge case: sign bit * sign bit (2^63 * 2^63 = 2^126) */
    clmul   a0, s3, s3
    clmulh  a1, s3, s3
    clmulr  a2, s3, s3
    CHECK_EQ a0, 0x0000000000000000
    CHECK_EQ a1, 0x4000000000000000
    CHECK_EQ a2, 0x8000000000000000

    /* Edge case: zero operand */
    clmul   a0, s0, zero
    clmulh  a1, zero, s1
    clmulr  a2, s2, zero
    CHECK_EQ a0, 0x0000000000000000
    CHECK_EQ a1, 0x0000000000000000
    CHECK_EQ a2, 0x0000000000000000

/* ============================================================================
 * TEST 5: Zicond (Integer Conditional Operations) — 2 RV64 instructions
 *   czero.eqz, czero.nez
 * ============================================================================ */
test5_zicond:
    li      s11, 5

    li      s0, 0x0123456789ABCDEF
    li      s1, 0x8000000000000000  /* non-zero (only MSB set) */
    li      s2, 1                   /* non-zero (only LSB set) */
    li      s3, 0xFFFFFFFFFFFFFFFF  /* non-zero (all-ones) */

    /* czero.eqz: rd = (rs2 == 0) ? 0 : rs1 */
    CZERO_EQZ a0, s0, zero          /* cond == 0 -> 0 */
    CZERO_EQZ a1, s0, s1            /* cond != 0 (MSB only) -> s0 */
    CZERO_EQZ a2, s0, s2            /* cond != 0 (LSB only) -> s0 */
    CZERO_EQZ a3, s0, s3            /* cond != 0 (all-ones) -> s0 */
    CZERO_EQZ a4, zero, s2          /* rs1 == 0 -> 0 */
    CHECK_EQ a0, 0x0000000000000000
    CHECK_EQ a1, 0x0123456789ABCDEF
    CHECK_EQ a2, 0x0123456789ABCDEF
    CHECK_EQ a3, 0x0123456789ABCDEF
    CHECK_EQ a4, 0x0000000000000000

    /* czero.nez: rd = (rs2 != 0) ? 0 : rs1 */
    CZERO_NEZ a0, s0, zero          /* cond == 0 -> s0 */
    CZERO_NEZ a1, s0, s1            /* cond != 0 (MSB only) -> 0 */
    CZERO_NEZ a2, s0, s2            /* cond != 0 (LSB only) -> 0 */
    CZERO_NEZ a3, s0, s3            /* cond != 0 (all-ones) -> 0 */
    CZERO_NEZ a4, zero, zero        /* rs1 == 0 -> 0 */
    CHECK_EQ a0, 0x0123456789ABCDEF
    CHECK_EQ a1, 0x0000000000000000
    CHECK_EQ a2, 0x0000000000000000
    CHECK_EQ a3, 0x0000000000000000
    CHECK_EQ a4, 0x0000000000000000

/* ============================================================================
 * ALL TESTS PASSED: Print "TEST_ZEXT_RV64 PASS\n" and write 1 to tohost
 * ============================================================================ */
pass:
    la      s0, pass_msg
    li      s1, UART_TX_ADDR
1:
    lbu     t0, 0(s0)
    beqz    t0, 2f
    sb      t0, 0(s1)
    addi    s0, s0, 1
    j       1b
2:
    li      t0, TOHOST_ADDR
    li      t1, 1
    sd      t1, 0(t0)
3:
    j       3b

/* ============================================================================
 * FAILURE: Write (test_id << 1) | 1 to tohost
 * ============================================================================ */
fail:
    slli    t1, s11, 1
    ori     t1, t1, 1
    li      t0, TOHOST_ADDR
    sd      t1, 0(t0)
1:
    j       1b

/* ============================================================================
 * Default Trap Handler (4-byte aligned)
 * ============================================================================ */
    .balign 4
default_trap_handler:
    li      t0, TOHOST_ADDR
    li      t1, 0xDEAD
    sd      t1, 0(t0)
1:
    j       1b

    .section .rodata
pass_msg:
    .asciz  "TEST_ZEXT_RV64 PASS\n"
