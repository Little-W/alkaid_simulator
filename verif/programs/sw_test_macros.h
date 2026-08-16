#ifndef ALKAID_PROGRAM_TEST_MACROS_H
#define ALKAID_PROGRAM_TEST_MACROS_H

#define CHECK_EQ_IMM(testnum, actual, expected) \
  li TESTNUM, testnum; \
  li t6, expected; \
  bne actual, t6, fail; \
  addi s10, s10, 1; \
  xor s11, s11, actual

#define CHECK_BYTE(testnum, base, offset, expected) \
  li TESTNUM, testnum; \
  lbu t5, offset(base); \
  li t6, expected; \
  bne t5, t6, fail; \
  addi s10, s10, 1; \
  xor s11, s11, t5

#define SW_TEST_PASSFAIL \
  RVTEST_PASS; \
fail: \
  RVTEST_FAIL

#endif
