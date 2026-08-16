/*
 * Exercise deep-pipeline x0 load, ALU, and MUL operations that execute but
 * must not publish a completion ticket.  Each discarded result is followed
 * by a nonzero destination that can reuse the available ticket and by an
 * immediate dependent consumer, so stale completion or bypass ownership is
 * visible as a self-check failure.
 */

    .section .text
    .align 2
    .globl main
    .type main, @function

main:
    li s0, 0                     /* failure count */
    li s1, 0                     /* completed checks */
    li s2, 0x58304c44            /* deterministic signature */
    la t0, x0_load_pair
    li t4, 128

.Lx0_load_reuse:
    /* This request has no architectural destination or scoreboard slot. */
    lw zero, 0(t0)
    /* This request must retain its own ticket and data path. */
    lw t1, 4(t0)
    addi t2, t1, 0               /* immediate dependent consumer */
    li t3, 0x13579bdf
    bne t2, t3, .Lx0_load_fail
    addi s1, s1, 1
    xor s2, s2, t2
    j .Lx0_load_done

.Lx0_load_fail:
    addi s0, s0, 1
    li t5, 0x584c4f41
    xor s2, s2, t5

.Lx0_load_done:
    addi t4, t4, -1
    bnez t4, .Lx0_load_reuse

    /* An x0 ALU result must not release or feed the ticket reused below. */
    li t0, 128
.Lx0_alu_reuse:
    li t1, 0x1234
    addi zero, t1, 7
    addi t2, t1, 9
    addi t3, t2, 1
    li t4, 0x123e
    bne t3, t4, .Lx0_alu_fail
    addi s1, s1, 1
    xor s2, s2, t3
    j .Lx0_alu_done

.Lx0_alu_fail:
    addi s0, s0, 1
    li t5, 0x58414c55
    xor s2, s2, t5

.Lx0_alu_done:
    addi t0, t0, -1
    bnez t0, .Lx0_alu_reuse

    /* A completed x0 MUL must not claim a free dependency slot either. */
    li t0, 128
.Lx0_mul_reuse:
    li t1, 7
    li t2, 11
    mul zero, t1, t2
    mul t3, t1, t2
    addi t4, t3, 1
    li t5, 78
    bne t4, t5, .Lx0_mul_fail
    addi s1, s1, 1
    xor s2, s2, t4
    j .Lx0_mul_done

.Lx0_mul_fail:
    addi s0, s0, 1
    li t6, 0x584d554c
    xor s2, s2, t6

.Lx0_mul_done:
    addi t0, t0, -1
    bnez t0, .Lx0_mul_reuse

    mv a0, s0
    mv a1, s1
    mv a2, s2
    call program_finish
1:
    j 1b

    .size main, .-main

    .section .data
    .align 2
x0_load_pair:
    .word 0xa5c3f17e             /* discarded x0-load data */
    .word 0x13579bdf             /* required architectural result */
