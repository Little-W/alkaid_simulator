/*
 * 本文件提供 Alkaid 定向程序使用的独立启动代码和完成协议。
 * program_finish 完全使用汇编实现，不依赖应用程序二进制接口库或 C 运行库启动代码。写入数据紧耦合存储器的结果可同时由 Spike 记录和 RTL 测试平台的 MEM_WRITE_DBG 记录观察。
 */

    .section .text.init, "ax", @progbits
    .align 2
    .globl _start
    .type _start, @function
_start:
    /* 裸机复位后的寄存器值未由应用程序二进制接口定义，因此在进入 C 程序前将全部通用寄存器置为确定值。 */
    mv ra, zero
    mv gp, zero
    mv tp, zero
    mv t0, zero
    mv t1, zero
    mv t2, zero
    mv s0, zero
    mv s1, zero
    mv a0, zero
    mv a1, zero
    mv a2, zero
    mv a3, zero
    mv a4, zero
    mv a5, zero
    mv a6, zero
    mv a7, zero
    mv s2, zero
    mv s3, zero
    mv s4, zero
    mv s5, zero
    mv s6, zero
    mv s7, zero
    mv s8, zero
    mv s9, zero
    mv s10, zero
    mv s11, zero
    mv t3, zero
    mv t4, zero
    mv t5, zero
    mv t6, zero
    la sp, __stack_top
    andi sp, sp, -16

    /* 存储器镜像不包含 NOLOAD 类型的 .bss 内容，因此启动代码必须明确清零该区域。 */
    la t0, __bss_start
    la t1, __bss_end
.Lbss_clear:
    bgeu t0, t1, .Lbss_done
    sw zero, 0(t0)
    addi t0, t0, 4
    j .Lbss_clear
.Lbss_done:
    call main

    /* 源程序可以返回校验值，也可以直接调用 program_finish。 */
    mv a2, a0
    li a0, 0
    li a1, 0
    j program_finish
    .size _start, . - _start

    .section .text, "ax", @progbits
    .align 2
    .globl program_finish
    .type program_finish, @function
program_finish:
    /* a0 保存失败数量，a1 保存检查数量，a2 保存签名字。 */
    li t6, 0x5e1fc0de
    la t0, program_signature
    sw t6, 0(t0)
    sw a0, 4(t0)
    sw a1, 8(t0)
    sw a2, 12(t0)
    xor t1, a1, a2
    sw t1, 16(t0)
    add t1, a1, a2
    sw t1, 20(t0)
    not t1, a2
    sw t1, 24(t0)
    xor t1, a0, a2
    sw t1, 28(t0)

    la t0, program_selfcheck_result
    bnez a0, .Lprogram_fail
    sw t6, 0(t0)
    li t2, 1
    j .Lprogram_done
.Lprogram_fail:
    slli t2, a0, 1
    ori t2, t2, 1
    sw t2, 0(t0)
.Lprogram_done:
    la t0, tohost
    sw t2, 0(t0)
.Lprogram_halt:
    j .Lprogram_halt
    .size program_finish, . - program_finish

    .section .tohost, "aw", @progbits
    .align 6
    .globl tohost
    .type tohost, @object
tohost:
    .dword 0
    .globl fromhost
    .type fromhost, @object
fromhost:
    .dword 0
    .size tohost, 8
    .size fromhost, 8

    .section .data, "aw", @progbits
    .align 2
    .globl program_selfcheck_result
    .type program_selfcheck_result, @object
program_selfcheck_result:
    .word 0
    .size program_selfcheck_result, 4

    .align 2
    .globl program_signature
    .type program_signature, @object
program_signature:
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .size program_signature, 32
