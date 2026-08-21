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
#include "coremark.h"
#include "utils.h"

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


/* Function : start_time
	This function will be called right before starting the timed portion of the benchmark.

	Implementation may be capturing a system timer (as implemented in the example code) 
	or zeroing some system parameters - e.g. setting the cpu clocks cycles to 0.
*/
void start_time(void)
{
  t0 = get_cycle_value();
}
/* Function : stop_time
	This function will be called right after ending the timed portion of the benchmark.

	Implementation may be capturing a system timer (as implemented in the example code) 
	or other system parameters - e.g. reading the current value of cpu cycles counter.
*/
void stop_time(void)
{
  t1 = get_cycle_value();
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

#ifdef ALKAID_RTTHREAD_SMP_COREMARK
/* Keep the same parallel CoreMark build for UP and SMP measurements.  Env's
 * RT_CPUS_NR is the only benchmark-context selector; ISA and optimization
 * flags remain byte-for-byte identical between the two builds. */
ee_u32 default_num_contexts = RT_CPUS_NR;
static rt_atomic_t coremark_seen_mask;
static rt_atomic_t coremark_parallel_error_count;
static ee_u32 coremark_next_context;
static rt_atomic_t coremark_launch;
static rt_atomic_t coremark_worker_ready_mask;
static rt_atomic_t coremark_completed_mask;
static rt_sem_t coremark_worker_ready;
static core_results *coremark_local_result;

typedef struct
{
	rt_thread_t thread;
	core_results *result;
	ee_u8 cpu_id;
} coremark_worker_t;

static coremark_worker_t coremark_workers[2];

static ee_u32 coremark_cpu_id(void)
{
#ifdef RT_USING_SMP
	return (ee_u32)rt_hw_cpu_id();
#else
	return 0U;
#endif
}

void *portable_malloc(ee_size_t size)
{
	return rt_malloc(size);
}

void portable_free(void *p)
{
	rt_free(p);
}

static void coremark_thread_entry(void *parameter)
{
	coremark_worker_t *worker = (coremark_worker_t *)parameter;
	core_results *result;
	ee_u32 cpu = coremark_cpu_id();

	rt_atomic_or(&coremark_worker_ready_mask,
	             (rt_atomic_t)(1U << worker->cpu_id));
	rt_sem_release(coremark_worker_ready);
	while (rt_atomic_load(&coremark_launch) == 0)
		__asm__ volatile("nop" ::: "memory");
	result = worker->result;
	if (rt_atomic_load(&coremark_launch) != 0 && result != RT_NULL &&
	    cpu == worker->cpu_id && cpu == result->port.cpu_id)
	{
		rt_atomic_or(&coremark_seen_mask, (rt_atomic_t)(1U << cpu));
		iterate(result);
		result->port.status = 1;
	}
	else
	{
		rt_atomic_add(&coremark_parallel_error_count, 1);
		if (result != RT_NULL)
			result->port.status = 0;
	}
	rt_atomic_or(&coremark_completed_mask,
	             (rt_atomic_t)(1U << worker->cpu_id));
}

ee_u8 core_start_parallel(core_results *result)
{
	ee_u32 context = coremark_next_context++;
	coremark_worker_t *worker;

	if (context >= default_num_contexts || context >= 2U)
	{
		rt_atomic_add(&coremark_parallel_error_count, 1);
		return 0;
	}
	worker = &coremark_workers[context];
	result->port.cpu_id = (ee_u8)context;
	result->port.status = 0;
	if (context == 0U)
	{
		/* Run the first context on CoreMark's calling hart.  Core1 remains an
		 * RT-Thread worker, so the benchmark still exercises SMP scheduling
		 * without paying an avoidable core0 thread switch in the timed region. */
		coremark_local_result = result;
		result->port.thread = rt_thread_self();
		result->port.completion = RT_NULL;
	}
	else
	{
		result->port.thread = worker->thread;
		result->port.completion = RT_NULL;
		worker->result = result;
		if (worker->thread == RT_NULL)
		{
			rt_atomic_add(&coremark_parallel_error_count, 1);
			return 0;
		}
	}
	if (coremark_next_context == default_num_contexts)
	{
		rt_atomic_store(&coremark_launch, 1);
		if (coremark_local_result != RT_NULL && coremark_cpu_id() == 0U)
		{
			rt_atomic_or(&coremark_seen_mask, 1);
			iterate(coremark_local_result);
			coremark_local_result->port.status = 1;
		}
		else
		{
			rt_atomic_add(&coremark_parallel_error_count, 1);
		}
	}
	return 1;
}

ee_u8 core_stop_parallel(core_results *result)
{
	if (result->port.cpu_id == 0U)
		return result->port.status;
	while ((rt_atomic_load(&coremark_completed_mask) &
	        (rt_atomic_t)(1U << result->port.cpu_id)) == 0)
		__asm__ volatile("nop" ::: "memory");
	return result->port.status;
}

ee_u32 alkaid_coremark_seen_cpus(void)
{
	return (ee_u32)rt_atomic_load(&coremark_seen_mask);
}

ee_u32 alkaid_coremark_parallel_errors(void)
{
	return (ee_u32)rt_atomic_load(&coremark_parallel_error_count);
}
#else
ee_u32 default_num_contexts=1;
#endif

/* Function : portable_init
	Target specific initialization code 
	Test for some common mistakes.
*/
void portable_init(core_portable *p, int *argc, char *argv[])
{
	static const char *const worker_names[2] = {"cm0", "cm1"};
	ee_u32 worker_index;

	ee_printf("Benchmark started, please make sure it runs for at least 10s.\n\n");
	if (sizeof(ee_ptr_int) != sizeof(ee_u8 *)) {
		ee_printf("ERROR! Please define ee_ptr_int to a type that holds a pointer!\n");
	}
	if (sizeof(ee_u32) != 4) {
		ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
	}
	p->portable_id=1;
#ifdef ALKAID_RTTHREAD_SMP_COREMARK
	coremark_next_context = 0;
	coremark_local_result = RT_NULL;
	rt_atomic_store(&coremark_launch, 0);
	rt_atomic_store(&coremark_seen_mask, 0);
	rt_atomic_store(&coremark_parallel_error_count, 0);
	rt_atomic_store(&coremark_worker_ready_mask, 0);
	rt_atomic_store(&coremark_completed_mask, 0);
#ifdef RT_USING_SMP
	/* The RT-Thread main thread is initially migratable.  Pin the local
	 * CoreMark context to hart0 before creating the hart1 worker; otherwise
	 * the scheduler may start main on hart1, where its higher-priority busy
	 * wait starves the worker while hart0 remains idle. */
	if (rt_thread_control(rt_thread_self(), RT_THREAD_CTRL_BIND_CPU,
	                      (void *)(rt_ubase_t)0) != RT_EOK ||
	    coremark_cpu_id() != 0U)
	{
		rt_atomic_add(&coremark_parallel_error_count, 1);
	}
#endif
	coremark_worker_ready = rt_sem_create("cmr", 0, RT_IPC_FLAG_FIFO);
	if (coremark_worker_ready == RT_NULL)
	{
		rt_atomic_add(&coremark_parallel_error_count, 1);
	}
	for (worker_index = 1; worker_index < default_num_contexts;
	     worker_index++)
	{
		coremark_worker_t *worker = &coremark_workers[worker_index];

		worker->cpu_id = (ee_u8)worker_index;
		worker->result = RT_NULL;
		worker->thread = rt_thread_create(worker_names[worker_index],
		                                  coremark_thread_entry, worker,
		                                  2048, 11, 5);
		if (worker->thread == RT_NULL ||
		    rt_thread_control(worker->thread, RT_THREAD_CTRL_BIND_CPU,
		                      (void *)(rt_ubase_t)worker_index) != RT_EOK ||
		    rt_thread_startup(worker->thread) != RT_EOK)
		{
			rt_atomic_add(&coremark_parallel_error_count, 1);
			continue;
		}
	}
	for (worker_index = 1; worker_index < default_num_contexts;
	     worker_index++)
	{
		if (coremark_worker_ready == RT_NULL ||
		    rt_sem_take(coremark_worker_ready, RT_WAITING_FOREVER) != RT_EOK)
		{
			rt_atomic_add(&coremark_parallel_error_count, 1);
			break;
		}
	}
	if (rt_atomic_load(&coremark_worker_ready_mask) !=
	    (rt_atomic_t)(((1U << default_num_contexts) - 1U) & ~1U))
		rt_atomic_add(&coremark_parallel_error_count, 1);
#endif
}
/* Function : portable_fini
	Target specific final code 
*/
void portable_fini(core_portable *p)
{
#ifdef ALKAID_RTTHREAD_SMP_COREMARK
	for (ee_u32 worker_index = 1; worker_index < default_num_contexts;
	     worker_index++)
	{
		coremark_workers[worker_index].result = RT_NULL;
	}
	if (coremark_worker_ready != RT_NULL)
		rt_sem_delete(coremark_worker_ready);
	coremark_worker_ready = RT_NULL;
#endif
	p->portable_id=0;
}
