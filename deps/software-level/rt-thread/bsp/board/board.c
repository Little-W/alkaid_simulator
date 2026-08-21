/*
 * Copyright (c) 2006-2023, RT-Thread Development Team
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Change Logs:
 * Date           Author       Notes
 * 2020-04-22     hqfang       first version
 *
 */

#include <rtthread.h>
#ifdef RT_USING_DEVICE
#include <rtdevice.h>
#endif
#include "board.h"
#include "cpuport.h"

#define SYSTICK_TICK_CONST (SOC_TIMER_FREQ / RT_TICK_PER_SECOND)
#define RT_KERNEL_INTERRUPT_LEVEL 1

#ifdef RT_USING_SERIAL
#include <drv_uart.h>
#endif

/** _end symbol defined in linker script*/
extern void *_end;

/** _heap_end symbol defined in linker script*/
extern void *_heap_end;
#define HEAP_BEGIN &_end
#define HEAP_END &_heap_end

void timer_irq_handler(int vector, void *param);
void swi_handler(int vector, void *param);

static void plic_dispatch_wrapper(int vector, void *param)
{
    plic_dispatch();
}

rt_weak void rt_hw_ticksetup(void)
{
    uint64_t ticks = SYSTICK_TICK_CONST;

    /* Make SWI and SysTick the lowest priority interrupts. */
    /* Stop and clear the SysTimer. SysTimer as Non-Vector Interrupt */
    SysTick_Config(ticks);
    // 中断入口函数初始化
    rt_hw_interrupt_install(MachineTimer_IRQn, timer_irq_handler, RT_NULL, "timerirq"); // 注册系统定时器中断入口函数
    __enable_timer_irq();                                                               // 使能定时器中断
}

// 修改为符合 rt_isr_handler_t 类型
void swi_handler(int vector, void *param)
{
    CLINT_ClearSWIRQ();
#ifdef RT_USING_SMP
    rt_scheduler_ipi_handler(vector, param);
#endif
}

/**
 * @brief This is the timer interrupt service routine.
 *
 */
void timer_irq_handler(int vector, void *param)
{
    /* Reload systimer */
    SysTick_Reload(SYSTICK_TICK_CONST);

    /* enter interrupt */
    rt_interrupt_enter();

    /* tick increase */
    rt_tick_increase();

    /* leave interrupt */
    rt_interrupt_leave();
}

/**
 * @brief Setup hardware board for rt-thread
 *
 */
void rt_hw_board_init(void)
{
    rt_hw_interrupt_init();
    /* OS Tick Configuration */
    rt_hw_ticksetup();

    rt_hw_interrupt_install(MachineSoftware_IRQn, swi_handler, RT_NULL, "swi");    // 注册软件中断入口函数
    __enable_sw_irq();                                                             // 使能软件中断
    plic_init();                                                                   // 初始化PLIC
    __enable_ext_irq();                                                            // 使能外部中断 
    rt_hw_interrupt_install(MachineExternal_IRQn, plic_dispatch_wrapper, RT_NULL, "plic"); // 注册PLIC中断处理函数

#ifdef RT_USING_HEAP
    rt_system_heap_init((void *)HEAP_BEGIN, (void *)HEAP_END);
#endif

    /* UART driver initialization is open by default */
#ifdef RT_USING_SERIAL
    rt_hw_uart_init();
#endif

    /* Set the shell console output device */
#if defined(RT_USING_CONSOLE) && defined(RT_USING_DEVICE)
    rt_console_set_device(RT_CONSOLE_DEVICE_NAME);
#endif

    /* Board underlying hardware initialization */
#ifdef RT_USING_COMPONENTS_INIT
    rt_components_board_init();
#endif
}

void rt_hw_secondary_cpu_init(void)
{
    uint32_t hart_id = (uint32_t)rt_hw_cpu_id();

    CLINT_ClearSWIRQForHart(hart_id);
    SysTick_ConfigForHart(hart_id, SYSTICK_TICK_CONST);
    __enable_timer_irq();
    __enable_sw_irq();
}
