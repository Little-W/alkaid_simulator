#include "isa/isa_check_macros.h"

    .section .text, "ax", @progbits
    .align 2
    .globl main
    .type main, @function
main:
    ISA_CHECK_BEGIN

    li t0, 0x123456789abcdef0
    li t1, 0x1111111122222222
    add t2, t0, t1
    ISA_CHECK_VALUE t2, 0x23456789bcdf0112
    sub t2, t0, t1
    ISA_CHECK_VALUE t2, 0x01234567789abcce
    slli t2, t1, 33
    ISA_CHECK_VALUE t2, 0x4444444400000000
    srli t2, t0, 40
    ISA_CHECK_VALUE t2, 0x0000000000123456
    srai t2, t0, 60
    ISA_CHECK_VALUE t2, 1

    li t0, 0x7fffffff
    addiw t2, t0, 1
    ISA_CHECK_VALUE t2, -2147483648
    li t1, 2
    addw t2, t0, t1
    ISA_CHECK_VALUE t2, -2147483647
    subw t2, t1, t0
    ISA_CHECK_VALUE t2, -2147483645
    sllw t2, t1, t1
    ISA_CHECK_VALUE t2, 8
    li t0, 0x80000000
    sraw t2, t0, t1
    ISA_CHECK_VALUE t2, -536870912
    srlw t2, t0, t1
    ISA_CHECK_VALUE t2, 0x20000000

    la t3, rv64_data
    li t0, 0x0123456789abcdef
    sd t0, 0(t3)
    ld t1, 0(t3)
    ISA_CHECK_VALUE t1, 0x0123456789abcdef
    li t0, -1
    sw t0, 8(t3)
    lwu t1, 8(t3)
    ISA_CHECK_VALUE t1, 0xffffffff

    li t0, 0x13579bdf2468ace0
    csrw mscratch, t0
    csrr t1, mscratch
    ISA_CHECK_VALUE t1, 0x13579bdf2468ace0
    fence.i
    addi s1, s1, 1

    ISA_CHECK_FINISH
    .size main, . - main

    .section .data, "aw", @progbits
    .align 3
rv64_data:
    .dword 0, 0
