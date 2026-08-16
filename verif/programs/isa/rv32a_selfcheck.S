#include "isa/isa_check_macros.h"

    .section .text, "ax", @progbits
    .align 2
    .globl main
    .type main, @function
main:
    ISA_CHECK_BEGIN
    la t3, atomic_word

    li t0, 0x10
    sw t0, 0(t3)
    lr.w t1, (t3)
    ISA_CHECK_VALUE t1, 0x10
    li t2, 0x22
    sc.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0
    lw t1, 0(t3)
    ISA_CHECK_VALUE t1, 0x22

    li t2, 3
    amoadd.w.aqrl t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0x22
    lw t1, 0(t3)
    ISA_CHECK_VALUE t1, 0x25

    li t2, 0x55
    amoswap.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0x25
    li t2, 0x0f
    amoxor.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0x55
    li t2, 0x33
    amoand.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0x5a
    li t2, 0x80
    amoor.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0x12

    li t0, -2
    sw t0, 0(t3)
    li t2, 3
    amomin.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, -2
    amomax.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, -2
    li t0, -2
    sw t0, 0(t3)
    amominu.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, -2
    li t0, -2
    sw t0, 0(t3)
    amomaxu.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, -2

    ISA_CHECK_FINISH
    .size main, . - main

    .section .data, "aw", @progbits
    .align 3
atomic_word:
    .word 0
