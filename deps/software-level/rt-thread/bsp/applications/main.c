/*
 * Copyright (c) 2006-2018, RT-Thread Development Team
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Change Logs:
 * Date           Author       Notes
 * 2020-09-02     hqfang       first version
 */

#include <rtthread.h>
#include "platform.h"
#include <rthw.h>

#define SMP_WORK_ITERATIONS 256
#define SMP_WAIT_YIELDS     100000

volatile rt_uint32_t tohost __attribute__((section(".tohost"), aligned(64)));

static void finish(rt_uint32_t result)
{
    __asm__ volatile("fence rw, rw" ::: "memory");
    tohost = result;
    for (;;)
    {
        __asm__ volatile("nop");
    }
}

#ifdef ALKAID_RTTHREAD_COREMARK_APP

#include "coremark.h"

int main(void)
{
    if (coremark(0, RT_NULL) != 0)
    {
        finish(21U);
    }
    if (alkaid_coremark_parallel_errors() != 0U)
    {
        finish(23U);
    }
    if (alkaid_coremark_seen_cpus() != ((1U << RT_CPUS_NR) - 1U))
    {
        finish(25U);
    }
    if (alkaid_coremark_total_errors != 0)
    {
        finish(27U);
    }
    if (alkaid_coremark_total_ticks == 0U ||
        alkaid_coremark_total_iterations != RT_CPUS_NR)
    {
        finish(29U);
    }
    finish(1U);
    return 0;
}

#else

static volatile rt_atomic_t smp_counter;
static volatile rt_atomic_t smp_done_mask;
static volatile rt_atomic_t smp_seen_mask;

static void smp_worker(void *parameter)
{
    rt_ubase_t expected_cpu = (rt_ubase_t)parameter;
    rt_uint32_t iteration;
    rt_uint32_t cpu = (rt_uint32_t)rt_hw_cpu_id();

    if (cpu != expected_cpu)
    {
        rt_atomic_or(&smp_done_mask, 1U << (expected_cpu + 8U));
        return;
    }
    rt_atomic_or(&smp_seen_mask, 1U << cpu);
    for (iteration = 0; iteration < SMP_WORK_ITERATIONS; ++iteration)
    {
        rt_atomic_add(&smp_counter, 1);
    }
    rt_atomic_or(&smp_done_mask, 1U << cpu);
}

int main(void)
{
    rt_thread_t workers[RT_CPUS_NR];
    rt_uint32_t wait_budget = SMP_WAIT_YIELDS;
    rt_uint32_t cpu;

    for (cpu = 0; cpu < RT_CPUS_NR; ++cpu)
    {
        workers[cpu] = rt_thread_create("smp", smp_worker,
                                        (void *)(rt_ubase_t)cpu,
                                        512, 8, 5);
        if (workers[cpu] == RT_NULL ||
            rt_thread_control(workers[cpu], RT_THREAD_CTRL_BIND_CPU,
                              (void *)(rt_ubase_t)cpu) != RT_EOK)
        {
            finish(3U + cpu * 2U);
        }
        rt_thread_startup(workers[cpu]);
    }
    while (rt_atomic_load(&smp_done_mask) != ((1U << RT_CPUS_NR) - 1U))
    {
        if (--wait_budget == 0U)
        {
            finish(9U);
        }
        // Yield explicitly so the hart0-bound worker can run even before the
        // first scheduler tick.  The secondary worker still exercises the
        // normal SMP wake-up/IPI path on hart1.
        rt_thread_yield();
    }
    if (rt_atomic_load(&smp_seen_mask) != ((1U << RT_CPUS_NR) - 1U))
    {
        finish(11U);
    }
    if (rt_atomic_load(&smp_counter) != RT_CPUS_NR * SMP_WORK_ITERATIONS)
    {
        finish(13U);
    }
    finish(1U);
    return 0;
}

#endif
