#ifndef ALKAID_ISA_CHECK_MACROS_H
#define ALKAID_ISA_CHECK_MACROS_H

/* 每个指令集程序使用 s0 保存失败数量，使用 s1 保存检查数量，并使用 s2 累积结果签名字。 */
.macro ISA_CHECK_BEGIN
    li s0, 0
    li s1, 0
    li s2, 0
.endm

/* 每次检查都比较完整寄存器字长，并将实际结果加入程序签名字。 */
.macro ISA_CHECK_VALUE actual, expected
    addi s1, s1, 1
    li t6, \expected
    beq \actual, t6, 991f
    addi s0, s0, 1
991:
    xor s2, s2, \actual
.endm

/* 公共运行代码读取 a0、a1 和 a2，并写入检查结果、签名字和 tohost。 */
.macro ISA_CHECK_FINISH
    mv a0, s0
    mv a1, s1
    mv a2, s2
    ret
.endm

#endif
