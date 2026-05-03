/*
Copyright 2018 Embedded Microprocessor Benchmark Consortium (EEMBC)

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

Original Author: Shay Gal-on
*/

#include <stdio.h>
#include <stdlib.h>
#include <rtthread.h>
#include <rthw.h>
#include "coremark.h"
#include "platform.h"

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
#ifdef COREMARK_IRQ_DIAG
static rt_tick_t coremark_tick_start, coremark_tick_stop;
#endif
#ifdef COREMARK_TIMING_DISABLE_INTERRUPTS
static rt_base_t coremark_irq_level;
#endif

static CORE_TICKS coremark_cycle_value(void)
{
#if COREMARK_USE_RV64_FAST_CYCLE_READ && (__riscv_xlen == 64)
    return (CORE_TICKS)read_csr(cycle);
#elif __riscv_xlen == 64
    return (CORE_TICKS)read_csr(cycle);
#else
    CORE_TICKS cycle = (CORE_TICKS)read_csr(cycle);
    cycle += ((CORE_TICKS)read_csr(cycleh)) << 32;
    return cycle;
#endif
}

static CORE_TICKS coremark_instret_value(void)
{
#if __riscv_xlen == 64
    return (CORE_TICKS)read_csr(instret);
#else
    CORE_TICKS instret = (CORE_TICKS)read_csr(instret);
    instret += ((CORE_TICKS)read_csr(instreth)) << 32;
    return instret;
#endif
}

static CORE_TICKS coremark_time_value(void)
{
#if COREMARK_USE_INSTRET_TIMING
    return coremark_instret_value();
#else
    return coremark_cycle_value();
#endif
}


/* Function : start_time
	This function will be called right before starting the timed portion of the benchmark.

	Implementation may be capturing a system timer (as implemented in the example code) 
	or zeroing some system parameters - e.g. setting the cpu clocks cycles to 0.
*/
void start_time(void)
{
#ifdef COREMARK_IRQ_DIAG
  coremark_tick_start = rt_tick_get();
#endif
#ifdef COREMARK_TIMING_DISABLE_INTERRUPTS
  coremark_irq_level = rt_hw_interrupt_disable();
#endif
  t0 = coremark_time_value();
}
/* Function : stop_time
	This function will be called right after ending the timed portion of the benchmark.

	Implementation may be capturing a system timer (as implemented in the example code) 
	or other system parameters - e.g. reading the current value of cpu cycles counter.
*/
void stop_time(void)
{
  t1 = coremark_time_value();
#ifdef COREMARK_TIMING_DISABLE_INTERRUPTS
  rt_hw_interrupt_enable(coremark_irq_level);
#endif
#ifdef COREMARK_IRQ_DIAG
  coremark_tick_stop = rt_tick_get();
#endif
}
/* Function : get_time
	Return an abstract "ticks" number that signifies time on the system.
	
	Actual value returned may be cpu cycles, milliseconds or any other value,
	as long as it can be converted to seconds by <time_in_secs>.
	This methodology is taken to accomodate any hardware or simulated platform.
	The sample implementation returns millisecs by default, 
	and the resolution is controlled by <TIMER_RES_DIVIDER>
*/
CORE_TICKS get_time(void)
{
  return t1 - t0;
}
/* Function : time_in_secs
	Convert the value returned by get_time to seconds.

	The <secs_ret> type is used to accomodate systems with no support for floating point.
	Default implementation implemented by the EE_TICKS_PER_SEC macro above.
*/
secs_ret time_in_secs(CORE_TICKS ticks) {
	secs_ret retval=((secs_ret)ticks) / (secs_ret)CPU_FREQ_HZ;
	return retval;
}

ee_u32 default_num_contexts=1;

/* Function : portable_init
	Target specific initialization code 
	Test for some common mistakes.
*/
void portable_init(core_portable *p, int *argc, char *argv[])
{
	ee_printf("Benchmark started, please make sure it runs for at least 10s.\n\n");
	if (sizeof(ee_ptr_int) != sizeof(ee_u8 *)) {
		ee_printf("ERROR! Please define ee_ptr_int to a type that holds a pointer!\n");
	}
	if (sizeof(ee_u32) != 4) {
		ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
	}
	p->portable_id=1;
}
/* Function : portable_fini
	Target specific final code 
*/
void portable_fini(core_portable *p)
{
#ifdef COREMARK_IRQ_DIAG
	ee_printf("RT-Thread ticks during timed run : %u\n",
	          (unsigned)(coremark_tick_stop - coremark_tick_start));
#endif
#ifdef COREMARK_TIMING_DISABLE_INTERRUPTS
	ee_printf("CoreMark timing excluded RT-Thread interrupts.\n");
#endif
	p->portable_id=0;
}
