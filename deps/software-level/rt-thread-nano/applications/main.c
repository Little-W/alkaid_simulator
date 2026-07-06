/*
 * Copyright (c) 2006-2021, RT-Thread Development Team
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Change Logs:
 * Date           Author       Notes
 * 2015-07-29     Arda.Fu      first implementation
 */

int main(void)
{
    /* user app entry */
#ifdef RT_NANO_AUTORUN_COREMARK
    extern int core_mark(int argc, char *argv[]);

    core_mark(0, (char **)0);
#endif

#ifdef RT_NANO_AUTORUN_DHRYSTONE
    extern int dhrystone_cmd(int argc, char **argv);

    dhrystone_cmd(0, (char **)0);
#endif

    return 0;
}
