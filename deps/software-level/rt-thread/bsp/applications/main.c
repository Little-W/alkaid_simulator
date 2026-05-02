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
#include <rtdevice.h>
#include "platform.h"
#include "sim_ctrl.h"

#define MCYCLE_THREAD_STACK_SIZE 512
static rt_uint8_t mcycle_stack[MCYCLE_THREAD_STACK_SIZE];
static struct rt_thread mcycle_tid;

int core_mark(int argc, char *argv[]);

static void request_sim_end(void)
{
    *(volatile int *)SIM_END_REG = 1;
}

int main(void)
{
#if COREMARK_AUTORUN
    rt_kprintf("Auto-running CoreMark...\n");
    core_mark(0, RT_NULL);
#if COREMARK_AUTORUN_EXIT
    rt_kprintf("CoreMark autorun complete, requesting simulation end.\n");
    request_sim_end();
    return 0;
#endif
#endif

    // rt_kprintf("All tests completed.\n");
    // rt_kprintf("Hello RT-Thread!\n");
    while (1)
    {
        rt_thread_mdelay(1000);
    }
    return 0;
}
