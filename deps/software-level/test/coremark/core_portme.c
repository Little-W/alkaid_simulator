#include <stdio.h>
#include <stdlib.h>
#include "coremark.h"
#include "../../bsp/include/utils.h"
#include "../../bsp/include/xprintf.h"

#if VALIDATION_RUN
	volatile ee_s32 seed1_volatile=0x3415;
	volatile ee_s32 seed2_volatile=0x3415;
	volatile ee_s32 seed3_volatile=0x66;
#endif

#if PERFORMANCE_RUN
	volatile ee_s32 seed1_volatile=0x0;
	volatile ee_s32 seed2_volatile=0x0;
	volatile ee_s32 seed3_volatile=0x66;
#endif

#if PROFILE_RUN
	volatile ee_s32 seed1_volatile=0x8;
	volatile ee_s32 seed2_volatile=0x8;
	volatile ee_s32 seed3_volatile=0x8;
#endif

volatile ee_s32 seed4_volatile=ITERATIONS;
volatile ee_s32 seed5_volatile=0;

static CORE_TICKS t0, t1;

static CORE_TICKS coremark_cycle_value(void)
{
#if __riscv_xlen == 64
#if COREMARK_USE_RV64_FAST_CYCLE_READ
  return (CORE_TICKS)read_csr(cycle);
#else
  return get_cycle_value();
#endif
#else
  return get_cycle_value();
#endif
}

static CORE_TICKS coremark_time_value(void)
{
#if COREMARK_USE_INSTRET_TIMING
  return get_instret_value();
#else
  return coremark_cycle_value();
#endif
}

void start_time(void)
{
  t0 = coremark_time_value();
}

void stop_time(void)
{
  t1 = coremark_time_value();
}

CORE_TICKS get_time(void)
{
  return t1 - t0;
}

secs_ret time_in_secs(CORE_TICKS ticks)
{
  int scale = 256;
  uint64_t delta = ticks / scale;
  uint64_t freq = CPU_FREQ_HZ / scale;

  if (freq == 0) {
    return 0;
  }

  return (secs_ret)(delta / freq);
}

void portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)p;
    (void)argc;
    (void)argv;
    // pinmux_set_io0_func(IO0_UART0_TX);
    // pinmux_set_io3_func(IO3_UART0_RX);
    // uart_init(UART0, uart0_putc);
}
