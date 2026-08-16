/*
 * 本程序检查深流水线中的 x0 load、算术逻辑运算和乘法操作。这些操作可以执行，但不得发布完成提交编号。
 * 每个被丢弃的结果之后都安排一条使用非零目的寄存器的指令，以复用可用提交编号，并紧跟一条依赖该结果的指令；因此，残留的完成状态或旁路状态会导致程序内部检查失败。
 */

    .section .text
    .align 2
    .globl main
    .type main, @function

main:
    li s0, 0                     /* 此寄存器保存失败次数。 */
    li s1, 0                     /* 此寄存器保存已完成的检查次数。 */
    li s2, 0x58304c44            /* 此寄存器保存确定的签名字。 */
    la t0, x0_load_pair
    li t4, 128

.Lx0_load_reuse:
    /* 该请求没有体系结构目的寄存器，也不占用记分牌槽位。 */
    lw zero, 0(t0)
    /* 该请求必须保留自身的提交编号和数据通路。 */
    lw t1, 4(t0)
    addi t2, t1, 0               /* 该指令立即使用前一条指令的结果。 */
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

    /* 写入 x0 的算术逻辑运算结果不得释放或写入下方指令复用的提交编号。 */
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

    /* 写入 x0 的乘法完成后也不得占用空闲的依赖项槽位。 */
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
    .word 0xa5c3f17e             /* 该数据由写入 x0 的 load 指令读取后丢弃。 */
    .word 0x13579bdf             /* 该数据是必须得到的体系结构结果。 */
