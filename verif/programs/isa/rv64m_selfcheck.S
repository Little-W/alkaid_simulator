#include "isa/isa_check_macros.h"

    .section .text, "ax", @progbits
    .align 2
    .globl main
    .type main, @function
main:
    ISA_CHECK_BEGIN

    li t0, 7
    li t1, 9
    mul t2, t0, t1
    ISA_CHECK_VALUE t2, 63
    li t0, -2
    li t1, 3
    mulh t2, t0, t1
    ISA_CHECK_VALUE t2, -1
    mulhsu t2, t0, t1
    ISA_CHECK_VALUE t2, -1
    li t0, -1
    li t1, 2
    mulhu t2, t0, t1
    ISA_CHECK_VALUE t2, 1

    li t0, -20
    li t1, 3
    div t2, t0, t1
    ISA_CHECK_VALUE t2, -6
    rem t2, t0, t1
    ISA_CHECK_VALUE t2, -2
    li t0, 20
    divu t2, t0, t1
    ISA_CHECK_VALUE t2, 6
    remu t2, t0, t1
    ISA_CHECK_VALUE t2, 2

    li t0, 0x7fffffff
    li t1, 2
    mulw t2, t0, t1
    ISA_CHECK_VALUE t2, -2
    li t0, -20
    li t1, 3
    divw t2, t0, t1
    ISA_CHECK_VALUE t2, -6
    remw t2, t0, t1
    ISA_CHECK_VALUE t2, -2
    li t0, 20
    divuw t2, t0, t1
    ISA_CHECK_VALUE t2, 6
    remuw t2, t0, t1
    ISA_CHECK_VALUE t2, 2

    ISA_CHECK_FINISH
    .size main, . - main
