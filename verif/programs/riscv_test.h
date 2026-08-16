#ifndef ALKAID_PROGRAM_RISCV_TEST_H
#define ALKAID_PROGRAM_RISCV_TEST_H

/*
 * 本文件为独立 RV32IM 汇编程序提供测试宏。这里只定义当前汇编测试集合需要的宏，并将最终状态交给 program_runtime.S，以保持统一的签名字和 tohost 完成流程。
 */

#define RVTEST_RV32U
#define RVTEST_RV32M

#define RVTEST_CODE_BEGIN \
  .section .text, "ax", @progbits; \
  .align 2; \
  .globl main; \
  .type main, @function; \
main:; \
  li s9, 1; \
  li s10, 0; \
  li s11, 0x1a2b3c4d

#define RVTEST_CODE_END \
  .size main, .-main

#define RVTEST_DATA_BEGIN \
  .section .data, "aw", @progbits; \
  .align 4

#define RVTEST_DATA_END

/* 当前汇编程序不占用 s9 至 s11，因此测试框架使用这些寄存器保存检查状态。 */
#define TESTNUM s9

#define RVTEST_PASS \
  li a0, 0; \
  mv a1, s10; \
  mv a2, s11; \
  call program_finish; \
1: j 1b

#define RVTEST_FAIL \
  mv a0, s9; \
  bnez a0, 1f; \
  li a0, 1; \
1: mv a1, s10; \
  mv a2, s11; \
  call program_finish; \
2: j 2b

#endif
