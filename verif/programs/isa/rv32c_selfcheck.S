#include "isa/isa_check_macros.h"

    .section .text, "ax", @progbits
    .align 2
    .globl main
    .type main, @function
main:
    ISA_CHECK_BEGIN
    .option push
    .option rvc

    c.li a3, 5
    c.addi a3, 3
    ISA_CHECK_VALUE a3, 8
    c.slli a3, 1
    ISA_CHECK_VALUE a3, 16

    c.addi16sp sp, -16
    c.swsp a3, 0(sp)
    c.li a3, 0
    c.lwsp a3, 0(sp)
    ISA_CHECK_VALUE a3, 16
    c.addi16sp sp, 16

    c.li a4, 7
    c.add a3, a4
    ISA_CHECK_VALUE a3, 23
    c.sub a3, a4
    ISA_CHECK_VALUE a3, 16
    c.xor a3, a4
    ISA_CHECK_VALUE a3, 23
    c.or a3, a4
    ISA_CHECK_VALUE a3, 23
    c.and a3, a4
    ISA_CHECK_VALUE a3, 7

    c.li a3, 0
    c.beqz a3, 1f
    c.addi s0, 1
1:
    c.addi s1, 1
    c.li a3, 1
    c.bnez a3, 2f
    c.addi s0, 1
2:
    c.addi s1, 1
    c.j 3f
    c.addi s0, 1
3:
    c.addi s1, 1
    .option pop

    ISA_CHECK_FINISH
    .size main, . - main
