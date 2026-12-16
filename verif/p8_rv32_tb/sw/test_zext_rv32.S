/*
 * Self-checking bare-metal RV32 Zba / Zbb / Zbs / Zbc / Zicond Directed Test
 * for Alkaid P8 Core (XLEN=32)
 *
 * Memory Map (matching verif/p8_rv32_tb/sw/smoke_rv32imac.S):
 *   RAM:      0x8000_0000 .. 0x801F_FFFF (2 MB, reset PC = 0x8000_0000)
 *   Stack:    0x801F_0000
 *   UART TX:  0x1000_0000 (byte write prints character to stdout)
 *   tohost:   0x1000_0008 (write 1 = PASS; write (test_id << 1) | 1 = FAIL)
 *
 * Tests:
 *   Test 1: Zba    (3 ops):  sh1add, sh2add, sh3add
 *   Test 2: Zbb    (18 ops): andn, orn, xnor, clz, ctz, cpop,
 *                            max, maxu, min, minu, sext.b, sext.h, zext.h,
 *                            rol, ror, rori, orc.b, rev8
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
 * TEST 1: Zba (Address Generation) — 3 RV32 instructions
 *   sh1add, sh2add, sh3add
 * ============================================================================ */
test1_zba:
    li      s11, 1

    li      s0, 0x12345678
    li      s1, 0x87654321
    li      s2, 0xFFFFFFFF          /* all-ones (-1) */

    sh1add  a0, s0, s1
    sh2add  a1, s0, s1
    sh3add  a2, s0, s1
    sh1add  a3, s2, zero
    sh2add  a4, zero, s2
    sh3add  a5, zero, zero
    CHECK_EQ a0, 0xABCDF011
    CHECK_EQ a1, 0xD0369D01
    CHECK_EQ a2, 0x1907F6E1
    CHECK_EQ a3, 0xFFFFFFFE
    CHECK_EQ a4, 0xFFFFFFFF
    CHECK_EQ a5, 0x00000000

/* ============================================================================
 * TEST 2: Zbb (Basic Bit-Manipulation) — 18 RV32 instructions
 * ============================================================================ */
test2_zbb:
    li      s11, 2

    li      s0, 0x12345678
    li      s1, 0x87654321
    li      s2, 0xFFFFFFFF          /* all-ones (-1) */
    li      s3, 0x80000000          /* INT32_MIN (sign bit) */
    li      s4, 0x7FFFFFFF          /* INT32_MAX */

    /* 2a. andn / orn / xnor */
    andn    a0, s0, s1
    orn     a1, s0, s1
    xnor    a2, s0, s1
    andn    a3, s2, s2
    orn     a4, zero, zero
    xnor    a5, s2, zero
    CHECK_EQ a0, 0x10101458
    CHECK_EQ a1, 0x7ABEFEFE
    CHECK_EQ a2, 0x6AAEEAA6
    CHECK_EQ a3, 0x00000000
    CHECK_EQ a4, 0xFFFFFFFF
    CHECK_EQ a5, 0x00000000

    /* 2b. clz / ctz / cpop (32-bit) */
    li      t0, 1
    li      t1, 0x80
    clz     a0, s0
    clz     a1, zero
    clz     a2, s2
    clz     a3, s3
    clz     a4, t0
    CHECK_EQ a0, 3
    CHECK_EQ a1, 32
    CHECK_EQ a2, 0
    CHECK_EQ a3, 0
    CHECK_EQ a4, 31

    ctz     a0, s0
    ctz     a1, zero
    ctz     a2, s2
    ctz     a3, s3
    ctz     a4, t1
    CHECK_EQ a0, 3
    CHECK_EQ a1, 32
    CHECK_EQ a2, 0
    CHECK_EQ a3, 31
    CHECK_EQ a4, 7

    cpop    a0, s0
    cpop    a1, zero
    cpop    a2, s2
    cpop    a3, s3
    CHECK_EQ a0, 13
    CHECK_EQ a1, 0
    CHECK_EQ a2, 32
    CHECK_EQ a3, 1

    /* 2c. max / maxu / min / minu */
    max     a0, s3, s4              /* INT32_MIN vs INT32_MAX -> INT32_MAX */
    min     a1, s3, s4              /* INT32_MIN vs INT32_MAX -> INT32_MIN */
    maxu    a2, s3, s4              /* 0x80000000 vs 0x7FFFFFFF -> 0x80000000 */
    minu    a3, s3, s4              /* 0x80000000 vs 0x7FFFFFFF -> 0x7FFFFFFF */
    max     a4, s2, zero            /* -1 vs 0 -> 0 */
    min     a5, s2, zero            /* -1 vs 0 -> -1 */
    maxu    a6, s2, zero            /* 0xFFFFFFFF vs 0 -> 0xFFFFFFFF */
    minu    a7, s2, zero            /* 0xFFFFFFFF vs 0 -> 0 */
    CHECK_EQ a0, 0x7FFFFFFF
    CHECK_EQ a1, 0x80000000
    CHECK_EQ a2, 0x80000000
    CHECK_EQ a3, 0x7FFFFFFF
    CHECK_EQ a4, 0x00000000
    CHECK_EQ a5, 0xFFFFFFFF
    CHECK_EQ a6, 0xFFFFFFFF
    CHECK_EQ a7, 0x00000000

    /* 2d. sext.b / sext.h / zext.h (RV32 zext.h uses OP=0110011) */
    li      t0, 0x12340080          /* byte=0x80 (neg), half=0x0080 (pos) */
    li      t1, 0x1234807F          /* byte=0x7F (pos), half=0x807F (neg) */
    sext.b  a0, t0
    sext.b  a1, t1
    sext.h  a2, t0
    sext.h  a3, t1
    zext.h  a4, t1
    zext.h  a5, s2
    CHECK_EQ a0, 0xFFFFFF80
    CHECK_EQ a1, 0x0000007F
    CHECK_EQ a2, 0x00000080
    CHECK_EQ a3, 0xFFFF807F
    CHECK_EQ a4, 0x0000807F
    CHECK_EQ a5, 0x0000FFFF

    /* 2e. rol / ror / rori (shift = 0, 1, 31, and mod-32 masking) */
    li      t0, 0
    li      t1, 1
    li      t2, 31
    li      t3, 0x24                /* 0x24 & 31 == 4 */
    rol     a0, s0, t0
    rol     a1, s0, t1
    rol     a2, s0, t2
    rol     a3, s0, t3
    CHECK_EQ a0, 0x12345678
    CHECK_EQ a1, 0x2468ACF0
    CHECK_EQ a2, 0x091A2B3C
    CHECK_EQ a3, 0x23456781

    ror     a0, s0, t0
    ror     a1, s0, t1
    ror     a2, s0, t2
    CHECK_EQ a0, 0x12345678
    CHECK_EQ a1, 0x091A2B3C
    CHECK_EQ a2, 0x2468ACF0

    rori    a0, s0, 0
    rori    a1, s0, 1
    rori    a2, s0, 31
    CHECK_EQ a0, 0x12345678
    CHECK_EQ a1, 0x091A2B3C
    CHECK_EQ a2, 0x2468ACF0

    /* 2f. orc.b & rev8 (RV32 rev8 uses imm12=0x698) */
    li      t0, 0x00018000
    orc.b   a0, t0
    orc.b   a1, zero
    orc.b   a2, s2
    CHECK_EQ a0, 0x00FFFF00
    CHECK_EQ a1, 0x00000000
    CHECK_EQ a2, 0xFFFFFFFF

    rev8    a0, s0
    rev8    a1, zero
    rev8    a2, s3
    CHECK_EQ a0, 0x78563412
    CHECK_EQ a1, 0x00000000
    CHECK_EQ a2, 0x00000080

/* ============================================================================
 * TEST 3: Zbs (Single-Bit Instructions) — 8 RV32 instructions
 *   bclr, bclri, bext, bexti, binv, binvi, bset, bseti
 * ============================================================================ */
test3_zbs:
    li      s11, 3

    li      s0, 0x12345678
    li      s2, 0xFFFFFFFF
    li      s3, 0x80000000
    li      t0, 0
    li      t1, 31
    li      t2, 0x20                /* 0x20 & 31 == 0 */

    /* bclr / bclri */
    bclr    a0, s2, t0
    bclr    a1, s2, t1
    bclr    a2, s2, t2
    bclri   a3, s2, 0
    bclri   a4, s2, 31
    CHECK_EQ a0, 0xFFFFFFFE
    CHECK_EQ a1, 0x7FFFFFFF
    CHECK_EQ a2, 0xFFFFFFFE
    CHECK_EQ a3, 0xFFFFFFFE
    CHECK_EQ a4, 0x7FFFFFFF

    /* bset / bseti */
    bset    a0, zero, t0
    bset    a1, zero, t1
    bseti   a2, zero, 0
    bseti   a3, zero, 31
    CHECK_EQ a0, 0x00000001
    CHECK_EQ a1, 0x80000000
    CHECK_EQ a2, 0x00000001
    CHECK_EQ a3, 0x80000000

    /* binv / binvi */
    binv    a0, s0, t1
    binv    a1, zero, t1
    binvi   a2, s0, 31
    binvi   a3, s3, 31
    CHECK_EQ a0, 0x92345678
    CHECK_EQ a1, 0x80000000
    CHECK_EQ a2, 0x92345678
    CHECK_EQ a3, 0x00000000

    /* bext / bexti */
    bext    a0, s0, t0              /* bit 0 of 0x12345678 == 0 */
    li      t3, 3
    bext    a1, s0, t3              /* bit 3 of 0x12345678 == 1 */
    bext    a2, s3, t1              /* bit 31 of 0x80000000 == 1 */
    bexti   a3, s0, 0
    bexti   a4, s0, 3
    bexti   a5, s3, 31
    CHECK_EQ a0, 0
    CHECK_EQ a1, 1
    CHECK_EQ a2, 1
    CHECK_EQ a3, 0
    CHECK_EQ a4, 1
    CHECK_EQ a5, 1

/* ============================================================================
 * TEST 4: Zbc (Carry-Less Multiplication) — 3 RV32 instructions
 *   clmul, clmulh, clmulr
 * ============================================================================ */
test4_zbc:
    li      s11, 4

    li      s0, 0x12345678
    li      s1, 0x87654321
    li      s2, 0xFFFFFFFF
    li      s3, 0x80000000

    /* General 32-bit pair */
    clmul   a0, s0, s1
    clmulh  a1, s0, s1
    clmulr  a2, s0, s1
    CHECK_EQ a0, 0x2B421178
    CHECK_EQ a1, 0x0962335C
    CHECK_EQ a2, 0x12C466B8

    /* Edge case: all-ones * all-ones */
    clmul   a0, s2, s2
    clmulh  a1, s2, s2
    clmulr  a2, s2, s2
    CHECK_EQ a0, 0x55555555
    CHECK_EQ a1, 0x55555555
    CHECK_EQ a2, 0xAAAAAAAA

    /* Edge case: sign bit * sign bit (2^31 * 2^31 = 2^62) */
    clmul   a0, s3, s3
    clmulh  a1, s3, s3
    clmulr  a2, s3, s3
    CHECK_EQ a0, 0x00000000
    CHECK_EQ a1, 0x40000000
    CHECK_EQ a2, 0x80000000

    /* Edge case: zero operand */
    clmul   a0, s0, zero
    clmulh  a1, zero, s1
    clmulr  a2, s2, zero
    CHECK_EQ a0, 0x00000000
    CHECK_EQ a1, 0x00000000
    CHECK_EQ a2, 0x00000000

/* ============================================================================
 * TEST 5: Zicond (Integer Conditional Operations) — 2 RV32 instructions
 *   czero.eqz, czero.nez
 * ============================================================================ */
test5_zicond:
    li      s11, 5

    li      s0, 0x12345678
    li      s1, 0x80000000          /* non-zero (only MSB set) */
    li      s2, 1                   /* non-zero (only LSB set) */
    li      s3, 0xFFFFFFFF          /* non-zero (all-ones) */

    /* czero.eqz: rd = (rs2 == 0) ? 0 : rs1 */
    CZERO_EQZ a0, s0, zero          /* cond == 0 -> 0 */
    CZERO_EQZ a1, s0, s1            /* cond != 0 (MSB only) -> s0 */
    CZERO_EQZ a2, s0, s2            /* cond != 0 (LSB only) -> s0 */
    CZERO_EQZ a3, s0, s3            /* cond != 0 (all-ones) -> s0 */
    CZERO_EQZ a4, zero, s2          /* rs1 == 0 -> 0 */
    CHECK_EQ a0, 0x00000000
    CHECK_EQ a1, 0x12345678
    CHECK_EQ a2, 0x12345678
    CHECK_EQ a3, 0x12345678
    CHECK_EQ a4, 0x00000000

    /* czero.nez: rd = (rs2 != 0) ? 0 : rs1 */
    CZERO_NEZ a0, s0, zero          /* cond == 0 -> s0 */
    CZERO_NEZ a1, s0, s1            /* cond != 0 (MSB only) -> 0 */
    CZERO_NEZ a2, s0, s2            /* cond != 0 (LSB only) -> 0 */
    CZERO_NEZ a3, s0, s3            /* cond != 0 (all-ones) -> 0 */
    CZERO_NEZ a4, zero, zero        /* rs1 == 0 -> 0 */
    CHECK_EQ a0, 0x12345678
    CHECK_EQ a1, 0x00000000
    CHECK_EQ a2, 0x00000000
    CHECK_EQ a3, 0x00000000
    CHECK_EQ a4, 0x00000000

/* ============================================================================
 * ALL TESTS PASSED: Print "TEST_ZEXT_RV32 PASS\n" and write 1 to tohost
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
    sw      t1, 0(t0)
3:
    j       3b

/* ============================================================================
 * FAILURE: Write (test_id << 1) | 1 to tohost
 * ============================================================================ */
fail:
    slli    t1, s11, 1
    ori     t1, t1, 1
    li      t0, TOHOST_ADDR
    sw      t1, 0(t0)
1:
    j       1b

/* ============================================================================
 * Default Trap Handler (4-byte aligned)
 * ============================================================================ */
    .balign 4
default_trap_handler:
    li      t0, TOHOST_ADDR
    li      t1, 0xDEAD
    sw      t1, 0(t0)
1:
    j       1b

    .section .rodata
pass_msg:
    .asciz  "TEST_ZEXT_RV32 PASS\n"
