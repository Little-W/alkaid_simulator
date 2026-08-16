#include "isa/isa_check_macros.h"

    .section .text, "ax", @progbits
    .align 2
    .globl main
    .type main, @function
main:
    ISA_CHECK_BEGIN

    li t0, 3
    li t1, 10
    sh1add t2, t0, t1
    ISA_CHECK_VALUE t2, 16
    sh2add t2, t0, t1
    ISA_CHECK_VALUE t2, 22
    sh3add t2, t0, t1
    ISA_CHECK_VALUE t2, 34
    li t0, -1
    li t1, 1
    add.uw t2, t0, t1
    ISA_CHECK_VALUE t2, 0x100000000
    slli.uw t2, t0, 1
    ISA_CHECK_VALUE t2, 0x1fffffffe

    li t0, 0xffff00ffff00ffff
    li t1, 0x0f0f0f0f0f0f0f0f
    andn t2, t0, t1
    ISA_CHECK_VALUE t2, 0xf0f000f0f000f0f0
    orn t2, t0, t1
    ISA_CHECK_VALUE t2, 0xfffff0fffff0ffff
    xnor t2, t0, t1
    ISA_CHECK_VALUE t2, 0x0f0ff00f0ff00f0f

    li t0, 0x0010000000000000
    clz t2, t0
    ISA_CHECK_VALUE t2, 11
    ctz t2, t0
    ISA_CHECK_VALUE t2, 52
    li t0, 0xf0f00f0ff0f00f0f
    cpop t2, t0
    ISA_CHECK_VALUE t2, 32

    li t0, 0x1122334455667788
    rev8 t2, t0
    ISA_CHECK_VALUE t2, 0x8877665544332211
    li t0, 0x0123456789abcdef
    li t1, 8
    rol t2, t0, t1
    ISA_CHECK_VALUE t2, 0x23456789abcdef01
    ror t2, t0, t1
    ISA_CHECK_VALUE t2, 0xef0123456789abcd

    li t0, 0
    li t1, 37
    bset t2, t0, t1
    ISA_CHECK_VALUE t2, 0x2000000000
    bext t2, t2, t1
    ISA_CHECK_VALUE t2, 1
    li t0, -1
    bclr t2, t0, t1
    ISA_CHECK_VALUE t2, 0xffffffdfffffffff
    li t0, 0
    binv t2, t0, t1
    ISA_CHECK_VALUE t2, 0x2000000000

    li t0, 0x8000000000000001
    li t1, 3
    clmul t2, t0, t1
    ISA_CHECK_VALUE t2, 0x8000000000000003
    clmulh t2, t0, t1
    ISA_CHECK_VALUE t2, 1
    clmulr t2, t0, t1
    ISA_CHECK_VALUE t2, 3

    ISA_CHECK_FINISH
    .size main, . - main
