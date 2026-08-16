#include "riscv_test.h"
#include "sw_test_macros.h"

RVTEST_RV32M
RVTEST_CODE_BEGIN
  /* MIP 没有软件可写字段。先保存硬件当前报告的待处理中断位。 */
  csrr s0, mip
  li t0, 0x00000008
  csrw mip, t0
  csrr t1, mip
  xor t2, t1, s0
  CHECK_EQ_IMM(2, t2, 0)

  /* 再写入全一值，确认所有软件写入均不会改变硬件报告的值。 */
  li t0, -1
  csrw mip, t0
  csrr t1, mip
  xor t2, t1, s0
  CHECK_EQ_IMM(3, t2, 0)
  SW_TEST_PASSFAIL
RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
