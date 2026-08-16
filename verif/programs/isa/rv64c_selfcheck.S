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
    c.addiw a3, -9
    ISA_CHECK_VALUE a3, -1

    c.addi16sp sp, -16
    li a3, 0x123456789abcdef
    c.sdsp a3, 0(sp)
    c.li a3, 0
    c.ldsp a3, 0(sp)
    ISA_CHECK_VALUE a3, 0x123456789abcdef
    c.addi16sp sp, 16

    c.li a3, 9
    c.li a4, 4
    c.addw a3, a4
    ISA_CHECK_VALUE a3, 13
    c.subw a3, a4
    ISA_CHECK_VALUE a3, 9
    c.slli a3, 4
    ISA_CHECK_VALUE a3, 144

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
