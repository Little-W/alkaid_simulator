.section .init // 初始化段
	.globl   _start // 声明全局入口符号
	.type    _start,@function // 声明_start为函数类型

#ifdef RTOS_RTTHREAD
#include <rtconfig.h>
#define ALKAID_STARTUP_HART_COUNT RT_CPUS_NR
#elif defined(ALKAID_HART_COUNT)
#define ALKAID_STARTUP_HART_COUNT ALKAID_HART_COUNT
#else
#define ALKAID_STARTUP_HART_COUNT 1
#endif

	//       程序入口
_start:
	.option  push
	.option  norelax
	la       gp, __global_pointer$ // 加载全局指针寄存器
	.option  pop
	// 复位后通用寄存器值未定义。C ABI 要求被调函数保存 s0-s11，若在
	// 第一次 C 调用前不初始化，它们会把 X 值压栈并在返回时提交到架构态。
	// 两个 hart 都先建立确定的 callee-saved 上下文，避免启动流程传播 X。
	mv       s0, zero
	mv       s1, zero
	mv       s2, zero
	mv       s3, zero
	mv       s4, zero
	mv       s5, zero
	mv       s6, zero
	mv       s7, zero
	mv       s8, zero
	mv       s9, zero
	mv       s10, zero
	mv       s11, zero
	csrr     t0, mhartid
#if ALKAID_STARTUP_HART_COUNT > 1
	bnez     t0, .Lsecondary_start
#endif
	la       sp, __stack_top_hart0 // core0 启动栈
#ifdef SIMULATION
	csrrwi   x0, sstatus, 0x0 // 清除仿真结果标志
#endif

# 	//       拷贝.data段数据到RAM
# 	la       a0, _data_lma // a0 = .data段LMA（存储在flash/itcm的起始地址）
# 	la       a1, _data // a1 = .data段VMA（RAM/dtcm中的起始地址）
# 	la       a2, _edata // a2 = .data段结束地址
# 	bgeu     a1, a2, data_copy_end // 如果a1 >= a2，跳转到data_copy_end
# data_copy_loop:
# 	lw       t0, (a0) // 从LMA读取数据
# 	sw       t0, (a1) // 写入VMA
# 	addi     a0, a0, 4
# 	addi     a1, a1, 4
# 	bltu     a1, a2, data_copy_loop // 如果a1 < a2，继续循环
# data_copy_end:

	//       清零.bss段
	la       a0, __bss_start // a0 = .bss段起始地址
	la       a1, _end // a1 = .bss段结束地址
	bgeu     a0, a1, bss_clear_end // 如果a0 >= a1，跳转到bss_clear_end
bss_clear_loop:
	sw       zero, (a0) // 清零
	addi     a0, a0, 4
	bltu     a0, a1, bss_clear_loop // 如果a0 < a1，继续循环
bss_clear_end:

	//       设置异常和中断入口地址
#ifdef RTOS_RTTHREAD
	la       a0, SW_handler // 设置RT-Thread下的SW_handler
#else
	la       a0, trap_entry // 设置中断处理函数入口地址
#endif
	csrw     mtvec, a0
#ifndef RTOS_RTTHREAD
	//       调用SystemInit
	call     SystemInit
#endif

#if ALKAID_STARTUP_HART_COUNT > 1
	// core0 在 BSS 和平台初始化完成后发布启动代际。
	call     alkaid_amp_primary_init
#endif

	li       a0, 0 // main函数参数a0 = 0
	li       a1, 0 // main函数参数a1 = 0
#ifdef RTOS_RTTHREAD
	//       Call entry function when using RT-Thread
	call     entry
#else
	call     main
#endif

loop:
	j        loop // 死循环，防止main返回

#if ALKAID_STARTUP_HART_COUNT > 1
.Lsecondary_start:
	// 当前实现支持 hart0/hart1；额外 hart 停在安全循环。
	li       t1, 1
	bne      t0, t1, .Lsecondary_park
	la       sp, __stack_top_hart1
	andi     sp, sp, -16
	la       t1, alkaid_amp_boot_ready
	li       t2, 0x414d5030
.Lsecondary_wait_primary:
	lw       t3, 0(t1)
	bne      t3, t2, .Lsecondary_wait_primary
	fence    r, rw
#ifdef RTOS_RTTHREAD
	la       t1, SW_handler
#else
	la       t1, trap_entry
#endif
	csrw     mtvec, t1
	mv       a0, t0
	call     alkaid_secondary_entry
.Lsecondary_park:
	j        .Lsecondary_park
#endif
