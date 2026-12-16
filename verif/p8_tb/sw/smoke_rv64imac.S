/*
 * Self-checking bare-metal RV64IMAC ISA Smoke Test for Alkaid P8 Core
 *
 * Memory Map:
 *   RAM:      0x8000_0000 .. 0x801F_FFFF (2 MB, reset PC = 0x8000_0000)
 *   Scratch:  0x8010_0000 (64-byte aligned scratch RAM for Load/Store tests)
 *   Stack:    0x801F_0000
 *   UART TX:  0x1000_0000 (byte write prints character to stdout)
 *   tohost:   0x1000_0008 (write 1 = PASS; write (test_id << 1) | 1 = FAIL)
 *
 * Tests:
 *   Test 1: 3-wide independent ALU/ALU-W ops + LUI/AUIPC + RAW dependency chains
 *   Test 2: Branches (BEQ/BNE/BLT/BGE/BLTU/BGEU), loop w/ mispredict recovery, JAL/JALR
 *   Test 3: Load/Store (SB/SH/SW/SD, LB/LH/LW/LD/LBU/LHU/LWU), STLF, 4-bank parallel loads
 *   Test 4: RV64M (MUL/MULH/MULHSU/MULHU/MULW/DIV/DIVU/REM/REMU/DIVW/DIVUW/REMW/REMUW + edge cases)
 *   Test 5: RVC (c.addi, c.add, c.li, c.ld, c.sd, c.beqz, c.j) mixed w/ 32b across 16B fetch boundaries
 *   Test 6: CSR (mcycle, minstret, mscratch CSRRW/RS/RC) & ECALL -> mtvec -> mepc+=4 -> MRET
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
    /* Disable interrupts and set stack pointer */
    csrw    mie, zero
    csrw    mstatus, zero
    li      sp, STACK_TOP

    /* Install default trap handler (writes 0xDEAD to tohost on unexpected trap) */
    la      t0, default_trap_handler
    csrw    mtvec, t0

/* ============================================================================
 * TEST 1: 3-wide independent ALU / ALU-W ops, LUI/AUIPC, and RAW chains
 * ============================================================================ */
test1_alu:
    li      s11, 1

    li      s0, 0x0123456789ABCDEF
    li      s1, 0xFEDCBA9876543210
    li      s2, 0x0F0F0F0F0F0F0F0F
    li      s3, 0x0000000080000005
    li      s4, 4
    li      s5, 1

    /* Group A: 3-wide independent ADD / SUB / XOR */
    add     a0, s0, s1
    sub     a1, s0, s1
    xor     a2, s0, s2

    /* Group B: 3-wide independent OR / AND / SLT */
    or      a3, s0, s2
    and     a4, s0, s2
    slt     a5, s1, s0

    /* Group C: 3-wide independent SLTU / SLL / SRL */
    sltu    a6, s1, s0
    sll     a7, s0, s4
    srl     t0, s1, s4

    /* Group D: 3-wide independent SRA / ADDW / SUBW */
    sra     t1, s1, s4
    addw    t2, s3, s3
    subw    t3, zero, s3

    /* Group E: 3-wide independent SLLW / SRLW / SRAW */
    sllw    t4, s3, s5
    srlw    t5, s3, s4
    sraw    s6, s3, s4

    /* Verify Groups A-E */
    CHECK_EQ a0, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a1, 0x02468ACF13579BDF
    CHECK_EQ a2, 0x0E2C4A6886A4C2E0
    CHECK_EQ a3, 0x0F2F4F6F8FAFCFEF
    CHECK_EQ a4, 0x01030507090B0D0F
    CHECK_EQ a5, 1
    CHECK_EQ a6, 0
    CHECK_EQ a7, 0x123456789ABCDEF0
    CHECK_EQ t0, 0x0FEDCBA987654321
    CHECK_EQ t1, 0xFFEDCBA987654321
    CHECK_EQ t2, 0x000000000000000A
    CHECK_EQ t3, 0x000000007FFFFFFB
    CHECK_EQ t4, 0x000000000000000A
    CHECK_EQ t5, 0x0000000008000000
    CHECK_EQ s6, 0xFFFFFFFFF8000000

    /* LUI sign-extension check (bit 31 = 1 -> sign-extended to 64-bit) */
    .option push
    .option norvc
    lui     a0, 0x80001
    CHECK_EQ a0, 0xFFFFFFFF80001000

    /* AUIPC check */
1:  auipc   a1, 0
    la      a2, 1b
    bne     a1, a2, fail
    .option pop

    /* RAW dependency chain (back-to-back dependent ops to stress bypass) */
    li      t0, 0x1111222233334444
    li      t1, 0x7FFFFFF0
    addi    t0, t0, 0x123
    xori    t0, t0, 0x555
    slli    t0, t0, 3
    addi    t0, t0, -0x77
    srli    t0, t0, 2
    addw    t0, t0, t1
    CHECK_EQ t0, 0xFFFFFFFFE6668036

/* ============================================================================
 * TEST 2: Branches (BEQ/BNE/BLT/BGE/BLTU/BGEU), Loop w/ Mispredict, JAL/JALR
 * ============================================================================ */
test2_branch:
    li      s11, 2

    li      t0, -1
    li      t1, 1
    li      t2, 1

    /* BEQ taken & not-taken */
    beq     t1, t2, 1f
    j       fail
1:  beq     t0, t1, fail

    /* BNE taken & not-taken */
    bne     t0, t1, 1f
    j       fail
1:  bne     t1, t2, fail

    /* BLT signed (-1 < 1 taken, 1 < -1 not-taken) */
    blt     t0, t1, 1f
    j       fail
1:  blt     t1, t0, fail

    /* BGE signed (1 >= -1 taken, 1 >= 1 taken, -1 >= 1 not-taken) */
    bge     t1, t0, 1f
    j       fail
1:  bge     t1, t2, 2f
    j       fail
2:  bge     t0, t1, fail

    /* BLTU unsigned (1 < 0xFFFF...FFFF taken, 0xFFFF...FFFF < 1 not-taken) */
    bltu    t1, t0, 1f
    j       fail
1:  bltu    t0, t1, fail

    /* BGEU unsigned (0xFFFF...FFFF >= 1 taken, 1 >= 1 taken, 1 >= 0xFFFF...FFFF not-taken) */
    bgeu    t0, t1, 1f
    j       fail
1:  bgeu    t1, t2, 2f
    j       fail
2:  bgeu    t1, t0, fail

    /* Backward loop with alternating inner branch (triggers mispredict recovery) */
    li      t0, 1           /* counter i = 1..16 */
    li      t1, 17          /* limit */
    li      a0, 0           /* sum(1..16) = 136 */
    li      a1, 0           /* odd_count = 8 */
    li      a2, 0           /* even_count = 8 */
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

    /* JAL and JALR (direct call/return + indirect JALR with LSB=1 clearing) */
    li      a0, 42
    jal     ra, test2_subroutine
    CHECK_EQ a0, 89         /* (42 * 2) + 5 = 89 */

    /* Indirect JALR with bit 0 set in target address (must clear bit 0) */
    la      t0, test2_subroutine
    ori     t0, t0, 1
    li      a0, 10
    jalr    ra, t0, 0
    CHECK_EQ a0, 25         /* (10 * 2) + 5 = 25 */
    j       test3_ldst

test2_subroutine:
    slli    a0, a0, 1
    addi    a0, a0, 5
    jalr    zero, ra, 0

/* ============================================================================
 * TEST 3: Load/Store, Store-to-Load Forwarding (STLF), 4-Bank Parallel Loads
 * ============================================================================ */
test3_ldst:
    li      s11, 3
    li      s0, SCRATCH_BASE

    /* 3a. Basic SD/LD, SW/LW/LWU, SH/LH/LHU, SB/LB/LBU (sign vs zero ext) */
    li      t0, 0x89ABCDEF01234567
    sd      t0, 0(s0)
    ld      a0, 0(s0)
    CHECK_EQ a0, 0x89ABCDEF01234567

    li      t1, 0x87654321
    sw      t1, 8(s0)
    lw      a0, 8(s0)
    lwu     a1, 8(s0)
    CHECK_EQ a0, 0xFFFFFFFF87654321
    CHECK_EQ a1, 0x0000000087654321

    li      t2, 0x89AB
    sh      t2, 16(s0)
    lh      a0, 16(s0)
    lhu     a1, 16(s0)
    CHECK_EQ a0, 0xFFFFFFFFFFFF89AB
    CHECK_EQ a1, 0x00000000000089AB

    li      t3, 0xA5
    sb      t3, 24(s0)
    lb      a0, 24(s0)
    lbu     a1, 24(s0)
    CHECK_EQ a0, 0xFFFFFFFFFFFFFFA5
    CHECK_EQ a1, 0x00000000000000A5

    /* 3b. Back-to-back Store-to-Load Forwarding (STLF) at same address */
    addi    s1, s0, 64

    /* Byte STLF */
    li      t0, 0x81
    li      t1, 0x7E
    sb      t0, 0(s1)
    lb      a0, 0(s1)
    lbu     a1, 0(s1)
    sb      t1, 0(s1)
    lb      a2, 0(s1)
    CHECK_EQ a0, 0xFFFFFFFFFFFFFF81
    CHECK_EQ a1, 0x0000000000000081
    CHECK_EQ a2, 0x000000000000007E

    /* Halfword STLF */
    li      t0, 0xBEEF
    li      t1, 0x1234
    sh      t0, 8(s1)
    lh      a0, 8(s1)
    lhu     a1, 8(s1)
    sh      t1, 8(s1)
    lh      a2, 8(s1)
    CHECK_EQ a0, 0xFFFFFFFFFFFFBEEF
    CHECK_EQ a1, 0x000000000000BEEF
    CHECK_EQ a2, 0x0000000000001234

    /* Word STLF */
    li      t0, 0xCAFEBABE
    li      t1, 0x13579BDF
    sw      t0, 16(s1)
    lw      a0, 16(s1)
    lwu     a1, 16(s1)
    sw      t1, 16(s1)
    lw      a2, 16(s1)
    CHECK_EQ a0, 0xFFFFFFFFCAFEBABE
    CHECK_EQ a1, 0x00000000CAFEBABE
    CHECK_EQ a2, 0x0000000013579BDF

    /* Doubleword STLF */
    li      t0, 0xDEADBEEFCAFEBABE
    li      t1, 0x0102030405060708
    sd      t0, 24(s1)
    ld      a0, 24(s1)
    sd      t1, 24(s1)
    ld      a1, 24(s1)
    CHECK_EQ a0, 0xDEADBEEFCAFEBABE
    CHECK_EQ a1, 0x0102030405060708

    /* 3c. 4-bank parallel loads (striding by 8 bytes across banks 0, 1, 2, 3) */
    addi    s2, s0, 128
    li      t0, 0x1111111111111110
    li      t1, 0x2222222222222221
    li      t2, 0x3333333333333332
    li      t3, 0x4444444444444443
    sd      t0, 0(s2)
    sd      t1, 8(s2)
    sd      t2, 16(s2)
    sd      t3, 24(s2)

    /* Issue 4 back-to-back independent loads across all 4 banks */
    ld      a0, 0(s2)
    ld      a1, 8(s2)
    ld      a2, 16(s2)
    ld      a3, 24(s2)

    CHECK_EQ a0, 0x1111111111111110
    CHECK_EQ a1, 0x2222222222222221
    CHECK_EQ a2, 0x3333333333333332
    CHECK_EQ a3, 0x4444444444444443

/* ============================================================================
 * TEST 4: RV64M (MUL/DIV/REM + 32-bit W variants + div-by-zero & overflow)
 * ============================================================================ */
test4_rv64m:
    li      s11, 4

    /* MUL, MULH, MULHSU, MULHU, MULW */
    li      s0, -5                  /* 0xFFFFFFFFFFFFFFFB */
    li      s1, 7
    li      s2, 0x8000000000000003
    li      s3, 5
    li      s4, 0x0000000080000001
    li      s5, 3

    mul     a0, s0, s1
    mulh    a1, s2, s3
    mulhsu  a2, s2, s3
    mulhu   a3, s2, s3
    mulhsu  a4, s0, s0              /* (-5 signed) * (0xFFFF...FFFB unsigned) */
    mulw    a5, s4, s5

    CHECK_EQ a0, 0xFFFFFFFFFFFFFFDD
    CHECK_EQ a1, 0xFFFFFFFFFFFFFFFD
    CHECK_EQ a2, 0xFFFFFFFFFFFFFFFD
    CHECK_EQ a3, 0x0000000000000002
    CHECK_EQ a4, 0xFFFFFFFFFFFFFFFB
    CHECK_EQ a5, 0xFFFFFFFF80000003

    /* DIV, REM, DIVU, REMU */
    li      t0, -100
    li      t1, 7
    li      t2, 100
    div     a0, t0, t1
    rem     a1, t0, t1
    divu    a2, t2, t1
    remu    a3, t2, t1

    CHECK_EQ a0, 0xFFFFFFFFFFFFFFF2 /* -14 */
    CHECK_EQ a1, 0xFFFFFFFFFFFFFFFE /* -2  */
    CHECK_EQ a2, 14
    CHECK_EQ a3, 2

    /* DIVW, REMW, DIVUW, REMUW */
    li      t3, 0x0000000080000005
    li      t4, 3
    divw    a0, t0, t1
    remw    a1, t0, t1
    divuw   a2, t3, t4
    remuw   a3, t3, t4

    CHECK_EQ a0, 0xFFFFFFFFFFFFFFF2
    CHECK_EQ a1, 0xFFFFFFFFFFFFFFFE
    CHECK_EQ a2, 0x000000002AAAAAAC
    CHECK_EQ a3, 0x0000000000000001

    /* Edge cases: divide-by-zero (64-bit & 32-bit) */
    li      t0, 0x123456789ABCDEF0
    div     a0, t0, zero
    divu    a1, t0, zero
    rem     a2, t0, zero
    remu    a3, t0, zero
    CHECK_EQ a0, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a1, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a2, 0x123456789ABCDEF0
    CHECK_EQ a3, 0x123456789ABCDEF0

    li      t1, 0x0000000080001234
    divw    a0, t1, zero
    divuw   a1, t1, zero
    remw    a2, t1, zero
    remuw   a3, t1, zero
    CHECK_EQ a0, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a1, 0xFFFFFFFFFFFFFFFF
    CHECK_EQ a2, 0xFFFFFFFF80001234
    CHECK_EQ a3, 0xFFFFFFFF80001234

    /* Edge cases: signed overflow (INT64_MIN / -1 and INT32_MIN / -1) */
    li      t0, 0x8000000000000000
    li      t1, -1
    div     a0, t0, t1
    rem     a1, t0, t1
    CHECK_EQ a0, 0x8000000000000000
    CHECK_EQ a1, 0

    li      t2, 0xFFFFFFFF80000000
    divw    a2, t2, t1
    remw    a3, t2, t1
    CHECK_EQ a2, 0xFFFFFFFF80000000
    CHECK_EQ a3, 0

/* ============================================================================
 * TEST 5: RVC Compressed Instructions mixed w/ 32-bit across 16B fetch boundaries
 * ============================================================================ */
test5_rvc:
    li      s11, 5
    li      s0, SCRATCH_BASE + 256

    /* Align to 16-byte fetch boundary and craft mixed 16-bit / 32-bit sequence
     * so 32-bit instructions straddle offset +14 -> +18 across 16-byte boundary. */
    .option push
    .option rvc
    .balign 16
    c.li    a0, 10                  /* +0  (2B): a0 = 10 */
    c.li    a1, 20                  /* +2  (2B): a1 = 20 */
    c.addi  a0, 5                   /* +4  (2B): a0 = 15 */
    c.add   a0, a1                  /* +6  (2B): a0 = 35 */
    c.sd    a0, 0(s0)               /* +8  (2B): mem[s0+0] = 35 */
    c.ld    a2, 0(s0)               /* +10 (2B): a2 = 35 */
    c.addi  a2, 7                   /* +12 (2B): a2 = 42 */
    .option norvc
    addi    a2, a2, 100             /* +14 (4B): STRADDLES 16B boundary! a2 = 142 */
    add     a3, a2, a0              /* +18 (4B): a3 = 177 */
    .option rvc
    c.sd    a3, 8(s0)               /* +22 (2B): mem[s0+8] = 177 */
    c.ld    a4, 8(s0)               /* +24 (2B): a4 = 177 */
    c.li    a5, 0                   /* +26 (2B): a5 = 0 */
    c.beqz  a5, rvc_branch_taken    /* +28 (2B): taken -> rvc_branch_taken */
    .option norvc
    j       fail                    /* +30 (4B): straddles 32B boundary, must skip */
    .option rvc
rvc_branch_taken:
    c.addi  a4, 3                   /* a4 = 180 */
    c.j     rvc_jump_target         /* unconditional compressed jump */
    .option norvc
    j       fail
    .option rvc
rvc_jump_target:
    c.addi  a4, 20                  /* a4 = 200 */
    .option pop

    CHECK_EQ a0, 35
    CHECK_EQ a2, 142
    CHECK_EQ a3, 177
    CHECK_EQ a4, 200

/* ============================================================================
 * TEST 6: CSR (mcycle, minstret, mscratch) & ECALL -> mtvec -> mepc+=4 -> MRET
 * ============================================================================ */
test6_csr_ecall:
    li      s11, 6

    /* 6a. mcycle must advance */
    csrr    t0, mcycle
    addi    t2, zero, 1
    addi    t2, t2, 1
    addi    t2, t2, 1
    addi    t2, t2, 1
    csrr    t1, mcycle
    bgeu    t0, t1, fail            /* fail if t1 <= t0 */

    /* 6b. minstret must advance */
    csrr    t0, minstret
    addi    t2, zero, 1
    addi    t2, t2, 1
    addi    t2, t2, 1
    addi    t2, t2, 1
    csrr    t1, minstret
    bgeu    t0, t1, fail            /* fail if t1 <= t0 */

    /* 6c. mscratch CSRRW / CSRRS / CSRRC */
    li      t0, 0x123456789ABCDEF0
    li      t2, 0x0000000000000F00
    li      t4, 0x0000000000000FF0
    csrrw   zero, mscratch, t0
    csrrs   t1, mscratch, t2
    CHECK_EQ t1, 0x123456789ABCDEF0
    csrrc   t3, mscratch, t4
    CHECK_EQ t3, 0x123456789ABCDFF0
    csrr    t5, mscratch
    CHECK_EQ t5, 0x123456789ABCD000

    /* 6d. ECALL -> mtvec -> mepc += 4 -> MRET round-trip */
    la      t0, ecall_trap_handler
    csrw    mtvec, t0
    li      s10, 0

    .option push
    .option norvc
    ecall
    .option pop

    /* Verify handler ran and returned to instruction right after ecall */
    CHECK_EQ s10, 0x5A5A

    /* Restore default trap handler */
    la      t0, default_trap_handler
    csrw    mtvec, t0

/* ============================================================================
 * ALL TESTS PASSED: Print "SMOKE_RV64IMAC PASS\n" and write 1 to tohost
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
 * Trap Handlers (4-byte aligned)
 * ============================================================================ */
    .balign 4
ecall_trap_handler:
    csrr    t0, mcause
    li      t1, 11                  /* Machine environment call */
    bne     t0, t1, fail
    li      s10, 0x5A5A
    csrr    t0, mepc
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
pass_msg:
    .asciz  "SMOKE_RV64IMAC PASS\n"
