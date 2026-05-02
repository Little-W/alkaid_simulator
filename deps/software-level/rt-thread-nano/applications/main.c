/*
 * Copyright (c) 2006-2021, RT-Thread Development Team
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Change Logs:
 * Date           Author       Notes
 * 2015-07-29     Arda.Fu      first implementation
 */

#include <rtthread.h>
#include "sim_ctrl.h"

int core_mark(int argc, char *argv[]);

static void request_sim_end(void)
{
    *(volatile int *)SIM_END_REG = 1;
}

int main(void)
{
    /* user app entry */
#if COREMARK_AUTORUN
    rt_kprintf("Auto-running CoreMark...\n");
    core_mark(0, RT_NULL);
#if COREMARK_AUTORUN_EXIT
    rt_kprintf("CoreMark autorun complete, requesting simulation end.\n");
    request_sim_end();
#endif
#endif

    return 0;
}
