/*
 * Self-checking bare-metal RV32IMAC ISA Smoke Test for Alkaid P8 Core (XLEN=32)
 *
 * Memory Map (matching verif/p8_tb/sw/):
 *   RAM:      0x8000_0000 .. 0x801F_FFFF (2 MB, reset PC = 0x8000_0000)
 *   Scratch:  0x8010_0000 (64-byte aligned scratch RAM for Load/Store & AMO tests)
 *   Stack:    0x801F_0000
 *   UART TX:  0x1000_0000 (byte write prints character to stdout)
 *   tohost:   0x1000_0008 (write 1 = PASS; write (test_id << 1) | 1 = FAIL)
 *
 * Tests:
 *   Test 1: RV32I base ALU ops, 5-bit shifts (slli/srli/srai/sll/srl/sra), lui/auipc, RAW chain
 *   Test 2: Branches (beq/bne/blt/bge/bltu/bgeu), loop w/ mispredict recovery, jal/jalr
 *   Test 3: Load/Store (lw/lh/lhu/lb/lbu/sw/sh/sb) sign/zero-extension & STLF
 *   Test 4: RV32C compressed instructions (c.jal, c.lw/c.sw, c.lwsp/c.swsp, c.mv/c.add/c.addi)
 *   Test 5: RV32M (mul/mulh/mulhsu/mulhu, div/divu/rem/remu, div-by-0, 0x80000000 / -1)
 *   Test 6: RV32A (lr.w/sc.w, amoswap/amoadd/amoand/amoor/amoxor/amomin/amomax/amominu/amomaxu.w)
 *   Test 7: RV32 CSRs (misa.MXL==1, mcycle/mcycleh, minstret/minstreth, mstatush)
 *           and RV64-only instruction encoding (addiw = 0x0010809b) -> Illegal Insn (mcause==2)
 */

    .equ UART_TX_ADDR,  0x10000000
    .equ TOHOST_ADDR,   0x10000008
    .equ SCRATCH_BASE,  0x80100000
    .equ STACK_TOP,     0x801F0000

    .macro CHECK_EQ reg, exp
        li      t6, \exp
        bne     \reg, t6, fail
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
 * TEST 1: RV32I Base Ops, 5-bit Shifts, LUI/AUIPC, and RAW Dependency Chain
 * ============================================================================ */
test1_rv32i_alu:
    li      s11, 1

    li      s0, 0x12345678
    li      s1, 0x87654321
    li      s2, 0x0F0F0F0F
    li      s3, 4
    li      s4, 0x24                /* Upper bits set: RV32 shifts mask to [4:0] = 4 */

    /* Register-register ALU */
    add     a0, s0, s1
    sub     a1, s0, s1
    xor     a2, s0, s2
    or      a3, s0, s2
    and     a4, s0, s2
    slt     a5, s1, s0              /* -2023406815 < 305419896 -> 1 */
    sltu    a6, s1, s0              /* 0x87654321 < 0x12345678 -> 0 */

    CHECK_EQ a0, 0x99999999
    CHECK_EQ a1, 0x8ACF1357
    CHECK_EQ a2, 0x1D3B5977
    CHECK_EQ a3, 0x1F3F5F7F
    CHECK_EQ a4, 0x02040608
    CHECK_EQ a5, 1
    CHECK_EQ a6, 0

    /* Immediate ALU */
    addi    t0, s0, 0x100
    xori    t1, s2, -1
    ori     t2, zero, 0x5A5
    andi    t3, s0, 0x0FF
    slti    t4, s1, 0               /* signed negative < 0 -> 1 */
    sltiu   t5, s1, 1               /* unsigned 0x87654321 < 1 -> 0 */

    CHECK_EQ t0, 0x12345778
    CHECK_EQ t1, 0xF0F0F0F0
    CHECK_EQ t2, 0x000005A5
    CHECK_EQ t3, 0x00000078
    CHECK_EQ t4, 1
    CHECK_EQ t5, 0

    /* 5-bit immediate shifts (slli / srli / srai) */
    slli    a0, s0, 4
    srli    a1, s1, 4
    srai    a2, s1, 4
    slli    a3, s3, 29              /* 4 << 29 = 0x80000000 */
    srli    a4, a3, 31              /* 0x80000000 >>> 31 = 1 */
    srai    a5, a3, 31              /* 0x80000000 >> 31 = 0xFFFFFFFF */

    CHECK_EQ a0, 0x23456780
    CHECK_EQ a1, 0x08765432
    CHECK_EQ a2, 0xF8765432
    CHECK_EQ a3, 0x80000000
    CHECK_EQ a4, 0x00000001
    CHECK_EQ a5, 0xFFFFFFFF

    /* Register shifts with rs2[5] set (0x24 -> shamt = 4 in RV32) */
    sll     t0, s0, s4
    srl     t1, s1, s4
    sra     t2, s1, s4

    CHECK_EQ t0, 0x23456780
    CHECK_EQ t1, 0x08765432
    CHECK_EQ t2, 0xF8765432

    /* LUI & AUIPC */
    .option push
    .option norvc
    lui     a0, 0x80001
    CHECK_EQ a0, 0x80001000

1:  auipc   a1, 0
    la      a2, 1b
    bne     a1, a2, fail
    .option pop

    /* Back-to-back RAW dependency chain */
    li      t0, 0x11223344
    li      t1, 0x7FFFFF00
    addi    t0, t0, 0x123
    xori    t0, t0, 0x555
    slli    t0, t0, 3
    addi    t0, t0, -0x77
    srli    t0, t0, 2
    add     t0, t0, t1
    CHECK_EQ t0, 0xA2446146

/* ============================================================================
 * TEST 2: Branches (BEQ/BNE/BLT/BGE/BLTU/BGEU), Loop Mispredict, JAL/JALR
 * ============================================================================ */
test2_branches:
    li      s11, 2

    li      t0, -1                  /* 0xFFFFFFFF */
    li      t1, 1
    li      t2, 1

    /* BEQ */
    beq     t1, t2, 1f
    j       fail
1:  beq     t0, t1, fail

    /* BNE */
    bne     t0, t1, 1f
    j       fail
1:  bne     t1, t2, fail

    /* BLT (signed) */
    blt     t0, t1, 1f
    j       fail
1:  blt     t1, t0, fail

    /* BGE (signed) */
    bge     t1, t0, 1f
    j       fail
1:  bge     t1, t2, 2f
    j       fail
2:  bge     t0, t1, fail

    /* BLTU (unsigned) */
    bltu    t1, t0, 1f
    j       fail
1:  bltu    t0, t1, fail

    /* BGEU (unsigned) */
    bgeu    t0, t1, 1f
    j       fail
1:  bgeu    t1, t2, 2f
    j       fail
2:  bgeu    t1, t0, fail

    /* Loop with alternating inner branch (mispredict recovery) */
    li      t0, 1
    li      t1, 17
    li      a0, 0                   /* sum(1..16) = 136 */
    li      a1, 0                   /* odd = 8 */
    li      a2, 0                   /* even = 8 */
loop_mispred:
    add     a0, a0, t0
    andi    t2, t0, 1
    beqz    t2, 1f
    addi    a1, a1, 1
    j       2f
1:
    addi    a2, a2, 1
2:
    addi    t0, t0, 1
    blt     t0, t1, loop_mispred

    CHECK_EQ a0, 136
    CHECK_EQ a1, 8
    CHECK_EQ a2, 8

    /* JAL & JALR (verifying JALR clears bit 0) */
    li      a0, 42
    jal     ra, test2_sub
    CHECK_EQ a0, 89

    la      t0, test2_sub
    ori     t0, t0, 1
    li      a0, 10
    jalr    ra, t0, 0
    CHECK_EQ a0, 25
    j       test3_ldst

test2_sub:
    slli    a0, a0, 1
    addi    a0, a0, 5
    jalr    zero, ra, 0

/* ============================================================================
 * TEST 3: Load / Store (LW/LH/LHU/LB/LBU/SW/SH/SB) & Store-to-Load Forwarding
 * ============================================================================ */
test3_ldst:
    li      s11, 3
    li      s0, SCRATCH_BASE

    /* SW / LW */
    li      t0, 0x87654321
    sw      t0, 0(s0)
    lw      a0, 0(s0)
    CHECK_EQ a0, 0x87654321

    /* SH / LH / LHU (negative & positive halfwords) */
    li      t1, 0x89AB
    sh      t1, 4(s0)
    lh      a0, 4(s0)
    lhu     a1, 4(s0)
    CHECK_EQ a0, 0xFFFF89AB
    CHECK_EQ a1, 0x000089AB

    li      t2, 0x7654
    sh      t2, 6(s0)
    lh      a2, 6(s0)
    lhu     a3, 6(s0)
    CHECK_EQ a2, 0x00007654
    CHECK_EQ a3, 0x00007654

    /* SB / LB / LBU (negative & positive bytes + back-to-back STLF) */
    li      t3, 0xA5
    li      t4, 0x5A
    sb      t3, 8(s0)
    lb      a0, 8(s0)
    lbu     a1, 8(s0)
    sb      t4, 8(s0)
    lb      a2, 8(s0)
    lbu     a3, 8(s0)
    CHECK_EQ a0, 0xFFFFFFA5
    CHECK_EQ a1, 0x000000A5
    CHECK_EQ a2, 0x0000005A
    CHECK_EQ a3, 0x0000005A

    /* Little-endian byte composition check via word load */
    li      t0, 0x11
    li      t1, 0x22
    li      t2, 0x33
    li      t3, 0x44
    sb      t0, 12(s0)
    sb      t1, 13(s0)
    sb      t2, 14(s0)
    sb      t3, 15(s0)
    lw      a0, 12(s0)
    CHECK_EQ a0, 0x44332211

/* ============================================================================
 * TEST 4: RV32C Compressed Instructions (explicit c.jal, c.lw/c.sw,
 *         c.lwsp/c.swsp, c.mv, c.add, c.addi)
 * ============================================================================ */
test4_rvc:
    li      s11, 4
    li      s0, SCRATCH_BASE + 64
    addi    sp, sp, -16

    .option push
    .option rvc

    /* c.li, c.addi, c.mv, c.add */
    c.li    a0, 10
    c.addi  a0, 5                   /* a0 = 15 */
    c.mv    a1, a0                  /* a1 = 15 */
    c.add   a1, a0                  /* a1 = 30 */

    /* c.sw / c.lw (base s0, offset 0 and 4) */
    c.sw    a0, 0(s0)
    c.sw    a1, 4(s0)
    c.lw    a2, 0(s0)               /* a2 = 15 */
    c.lw    a3, 4(s0)               /* a3 = 30 */

    /* c.swsp / c.lwsp (stack-relative) */
    c.swsp  a1, 0(sp)
    c.swsp  a0, 4(sp)
    c.lwsp  a4, 0(sp)               /* a4 = 30 */
    c.lwsp  a5, 4(sp)               /* a5 = 15 */

    /* Explicit RV32-only c.jal (encoding 001_imm_01, which is c.addiw in RV64!) */
    c.jal   rvc_jal_callee
    /* Expect a0 = 15 + 7 = 22 after c.jal returns */
    c.j     rvc_verify

rvc_jal_callee:
    c.addi  a0, 7
    c.jr    ra

rvc_verify:
    .option pop

    addi    sp, sp, 16
    CHECK_EQ a0, 22
    CHECK_EQ a1, 30
    CHECK_EQ a2, 15
    CHECK_EQ a3, 30
    CHECK_EQ a4, 30
    CHECK_EQ a5, 15

/* ============================================================================
 * TEST 5: RV32M (MUL/MULH/MULHSU/MULHU, DIV/DIVU/REM/REMU + Edge Cases)
 * ============================================================================ */
test5_rv32m:
    li      s11, 5

    /* 5a. Multiply pair 1: negative * positive */
    li      s0, 0x80001234
    li      s1, 0x7FFF5678
    mul     a0, s0, s1
    mulh    a1, s0, s1
    mulhsu  a2, s0, s1
    mulhu   a3, s0, s1

    CHECK_EQ a0, 0xF3F20060
    CHECK_EQ a1, 0xC0005DDD
    CHECK_EQ a2, 0xC0005DDD
    CHECK_EQ a3, 0x3FFFB455

    /* 5b. Multiply pair 2: -1 * 0x80000002 (distinct mulh / mulhsu / mulhu) */
    li      s0, 0xFFFFFFFF
    li      s1, 0x80000002
    mul     a0, s0, s1
    mulh    a1, s0, s1
    mulhsu  a2, s0, s1
    mulhu   a3, s0, s1

    CHECK_EQ a0, 0x7FFFFFFE
    CHECK_EQ a1, 0x00000000
    CHECK_EQ a2, 0xFFFFFFFF
    CHECK_EQ a3, 0x80000001

    /* 5c. Normal signed & unsigned divide / remainder */
    li      s0, -100
    li      s1, 7
    div     a0, s0, s1
    rem     a1, s0, s1
    CHECK_EQ a0, 0xFFFFFFF2         /* -14 */
    CHECK_EQ a1, 0xFFFFFFFE         /* -2 */

    li      s0, 0x80000005
    li      s1, 3
    divu    a2, s0, s1
    remu    a3, s0, s1
    CHECK_EQ a2, 0x2AAAAAAC
    CHECK_EQ a3, 0x00000001

    /* 5d. Divide-by-zero edge cases (RISC-V spec Table 7.1) */
    li      s0, 0x12345678
    div     a0, s0, zero
    divu    a1, s0, zero
    rem     a2, s0, zero
    remu    a3, s0, zero
    CHECK_EQ a0, 0xFFFFFFFF
    CHECK_EQ a1, 0xFFFFFFFF
    CHECK_EQ a2, 0x12345678
    CHECK_EQ a3, 0x12345678

    /* 5e. Signed division overflow: 0x80000000 / -1 */
    li      s0, 0x80000000
    li      s1, -1
    div     a0, s0, s1
    rem     a1, s0, s1
    CHECK_EQ a0, 0x80000000
    CHECK_EQ a1, 0x00000000

/* ============================================================================
 * TEST 6: RV32A Atomics (LR.W / SC.W and all 9 AMO*.W instructions)
 * ============================================================================ */
test6_rv32a:
    li      s11, 6
    li      s0, SCRATCH_BASE + 128

    /* 6a. Paired LR.W + SC.W -> must succeed (status == 0) */
    li      t0, 0x11223344
    sw      t0, 0(s0)
    lr.w    a0, (s0)
    CHECK_EQ a0, 0x11223344
    li      t1, 0x55667788
    sc.w    a1, t1, (s0)
    CHECK_EQ a1, 0                  /* SC succeeded */
    lw      a2, 0(s0)
    CHECK_EQ a2, 0x55667788

    /* 6b. Unpaired SC.W (reservation cleared by prior SC) -> must fail (rd != 0) */
    li      t2, 0xDEADBEEF
    sc.w    a3, t2, (s0)
    beqz    a3, fail                /* Fail if unpaired SC unexpectedly succeeded */
    lw      a4, 0(s0)
    CHECK_EQ a4, 0x55667788         /* Memory must remain unchanged */

    /* 6c. AMOSWAP.W */
    li      t0, 0x00000010
    amoswap.w a0, t0, (s0)
    CHECK_EQ a0, 0x55667788
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x00000010

    /* 6d. AMOADD.W */
    li      t0, 0x00000025
    amoadd.w a0, t0, (s0)
    CHECK_EQ a0, 0x00000010
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x00000035

    /* 6e. AMOAND.W */
    li      t0, 0x0000000F
    amoand.w a0, t0, (s0)
    CHECK_EQ a0, 0x00000035
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x00000005

    /* 6f. AMOOR.W */
    li      t0, 0x000000A0
    amoor.w a0, t0, (s0)
    CHECK_EQ a0, 0x00000005
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x000000A5

    /* 6g. AMOXOR.W */
    li      t0, 0x000000FF
    amoxor.w a0, t0, (s0)
    CHECK_EQ a0, 0x000000A5
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x0000005A

    /* 6h. AMOMIN.W / AMOMAX.W (signed: 0x80000000 < 0x00000001) */
    li      t0, 0x00000001
    sw      t0, 0(s0)
    li      t1, 0x80000000
    amomin.w a0, t1, (s0)
    CHECK_EQ a0, 0x00000001
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x80000000

    li      t2, 0x00000001
    amomax.w a0, t2, (s0)
    CHECK_EQ a0, 0x80000000
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x00000001

    /* 6i. AMOMINU.W / AMOMAXU.W (unsigned: 0x00000001 < 0x80000000) */
    li      t0, 0x80000000
    sw      t0, 0(s0)
    li      t1, 0x00000001
    amominu.w a0, t1, (s0)
    CHECK_EQ a0, 0x80000000
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x00000001

    li      t2, 0x80000000
    amomaxu.w a0, t2, (s0)
    CHECK_EQ a0, 0x00000001
    lw      a1, 0(s0)
    CHECK_EQ a1, 0x80000000

/* ============================================================================
 * TEST 7: RV32 CSRs (misa.MXL==1, mcycle/mcycleh, minstret/minstreth, mstatush)
 *         and RV64-only instruction encoding -> Illegal Instruction (mcause==2)
 * ============================================================================ */
test7_rv32_csrs:
    li      s11, 7

    /* 7a. misa: MXL (bits [31:30]) must be 1 for RV32 */
    csrr    t0, misa
    srli    t1, t0, 30
    CHECK_EQ t1, 1

    /* 7b. mcycle / mcycleh must be readable and advance */
    csrr    t0, mcycleh
    csrr    t1, mcycle
    addi    a0, zero, 1
    addi    a0, a0, 1
    addi    a0, a0, 1
    addi    a0, a0, 1
    csrr    t2, mcycleh
    csrr    t3, mcycle
    bne     t0, t2, 1f              /* Wrapped into mcycleh -> advanced */
    bgeu    t1, t3, fail            /* Otherwise mcycle must strictly advance */
1:

    /* 7c. minstret / minstreth must be readable and advance */
    csrr    t0, minstreth
    csrr    t1, minstret
    addi    a0, zero, 1
    addi    a0, a0, 1
    addi    a0, a0, 1
    addi    a0, a0, 1
    csrr    t2, minstreth
    csrr    t3, minstret
    bne     t0, t2, 1f
    bgeu    t1, t3, fail
1:

    /* 7d. mstatush (RV32-only CSR 0x310) must be readable without trapping */
    csrr    t0, mstatush

    /* 7e. mscratch CSRRW / CSRRS / CSRRC */
    li      t0, 0x12345670
    li      t2, 0x00000F00
    li      t4, 0x00000FF0
    csrrw   zero, mscratch, t0
    csrrs   t1, mscratch, t2
    CHECK_EQ t1, 0x12345670
    csrrc   t3, mscratch, t4
    CHECK_EQ t3, 0x12345F70
    csrr    t5, mscratch
    CHECK_EQ t5, 0x12345000

    /* 7f. RV64-only instruction encoding (addiw x1, x1, 1 = 0x0010809b)
     *     MUST trigger Illegal Instruction exception (mcause == 2) */
    la      t0, illegal_insn_trap_handler
    csrw    mtvec, t0
    li      s10, 0

    .option push
    .option norvc
    .balign 4
illegal_rv64_insn:
    .word   0x0010809b              /* RV64-only: addiw x1, x1, 1 */
    .option pop

    /* Verify trap handler executed for mcause == 2 and resumed cleanly */
    CHECK_EQ s10, 0x111E

    /* Restore default trap handler */
    la      t0, default_trap_handler
    csrw    mtvec, t0

/* ============================================================================
 * ALL TESTS PASSED: Print "SMOKE_RV32IMAC PASS\n" and write 1 to tohost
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
 * Trap Handlers (4-byte aligned)
 * ============================================================================ */
    .balign 4
illegal_insn_trap_handler:
    csrr    t0, mcause
    li      t1, 2                   /* Illegal instruction */
    bne     t0, t1, fail
    csrr    t0, mepc
    la      t1, illegal_rv64_insn
    bne     t0, t1, fail
    li      s10, 0x111E
    addi    t0, t0, 4
    csrw    mepc, t0
    mret

    .balign 4
default_trap_handler:
    li      t0, TOHOST_ADDR
    li      t1, 0xDEAD
    sw      t1, 0(t0)
1:
    j       1b

    .section .rodata
pass_msg:
    .asciz  "SMOKE_RV32IMAC PASS\n"
