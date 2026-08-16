#include "isa/isa_check_macros.h"

    .section .text, "ax", @progbits
    .align 2
    .globl main
    .type main, @function
main:
    ISA_CHECK_BEGIN
    la t3, atomic_data
    addi t4, t3, 8

    li t0, 0x10
    sw t0, 0(t3)
    lr.w t1, (t3)
    ISA_CHECK_VALUE t1, 0x10
    li t2, 0x22
    sc.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0
    li t2, 3
    amoadd.w t1, t2, (t3)
    ISA_CHECK_VALUE t1, 0x22
    lw t1, 0(t3)
    ISA_CHECK_VALUE t1, 0x25

    li t0, 0x100000000
    sd t0, 0(t4)
    lr.d t1, (t4)
    ISA_CHECK_VALUE t1, 0x100000000
    li t2, 0x200000003
    sc.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, 0
    li t2, 5
    amoadd.d.aqrl t1, t2, (t4)
    ISA_CHECK_VALUE t1, 0x200000003
    ld t1, 0(t4)
    ISA_CHECK_VALUE t1, 0x200000008

    li t2, 0x55
    amoswap.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, 0x200000008
    li t2, 0x0f
    amoxor.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, 0x55
    li t2, 0x33
    amoand.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, 0x5a
    li t2, 0x80
    amoor.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, 0x12

    li t0, -2
    sd t0, 0(t4)
    li t2, 3
    amomin.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, -2
    amomax.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, -2
    li t0, -2
    sd t0, 0(t4)
    amominu.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, -2
    li t0, -2
    sd t0, 0(t4)
    amomaxu.d t1, t2, (t4)
    ISA_CHECK_VALUE t1, -2

    ISA_CHECK_FINISH
    .size main, . - main

    .section .data, "aw", @progbits
    .align 3
atomic_data:
    .dword 0, 0
