[返回 SoC 系统级总索引](00_soc_system_overview.md)

# RT-Thread Nano 实时操作系统移植、基准测试与软硬件协同验证

本章面向 Alkaid 处理器软件栈与验证工程体系，系统阐述 RT-Thread Nano 实时操作系统在 Alkaid RISC-V 处理器上的移植架构、RISC-V 上下文切换与中断分发汇编实现、CoreMark 与 Dhrystone 性能基准测试移植方法，以及基于 Verilator、RISC-V ISA 测试集、分层覆盖率回归与 JTAG Debug Module 的软硬件协同验证流程。文中的所有配置宏、函数符号、寄存器位域、构建目标与测试数据均直接来源于仓库源码、构建脚本与已归档的验证及矩阵实测报告。

## 1. RT-Thread Nano 在 Alkaid 处理器上的移植架构

RT-Thread Nano 是一款面向资源受限嵌入式处理器的抢占式实时操作系统内核。Alkaid 软件子系统在 `deps/software-level/rt-thread-nano/` 目录下完成内核源码集成、板级支持包（BSP，Board Support Package）适配、RISC-V 处理器移植层（`libcpu/risc-v/alkaid/`）编写以及 FinSH 命令行与性能基准组件接入，其整体分层架构如下图所示：

![RT-Thread Nano 在 Alkaid 处理器上的分层移植与调度架构图](figures/rtthread_nano_arch.png)

如上图所示，整个移植架构自底向上划分为四层：底层为 Alkaid RISC-V 处理器核、CLINT（`0x0200_0000`）、PLIC（`0x0C00_0000`）以及片上存储器（ITCM 128 KiB、DTCM 64 KiB、SRAM 256 KiB）与 APB 外设（UART0 `0x8400_4000`、GPIO0 `0x8400_6000`）；移植与板级层由上下文切换汇编（`context_gcc.S`）、统一中断分发（`interrupt_gcc.S` 与 `trap_common.c`）以及板级初始化（`bsp/board.c`）构成；内核服务层提供自动初始化、32 级优先级抢占式调度、100 Hz 系统节拍、信号量/邮箱通信与小内存动态堆；应用与组件层承载 `applications/main.c`、FinSH/MSH 交互式命令行以及 CoreMark 与 Dhrystone 2.1 基准测试组件。

### 1.1 `rtconfig.h` 裁剪配置与内存约束

Alkaid 针对片上紧耦合存储器（ITCM 128 KiB、DTCM 64 KiB）与片上主静态随机存取存储器（SRAM 256 KiB）的容量约束，在 `deps/software-level/rt-thread-nano/bsp/rtconfig.h` 中对 RT-Thread Nano 内核实施静态裁剪。内核保留线程调度、信号量、邮箱、小内存动态堆、控制台输出与 FinSH 命令行功能，关闭软件定时器线程、互斥量、事件集、消息队列、内存池与完整设备驱动框架以降低代码体积与静态内存占用。关键配置项及其作用如下表所示：

| 配置宏 | 取值 / 状态 | 所属模块 | 工程含义与硬件适配说明 |
| --- | --- | --- | --- |
| `RT_THREAD_PRIORITY_MAX` | `32` | 调度器 | 支持 0 至 31 共 32 级线程优先级，使用单个 32 位位图完成最高优先级就绪线程检索 |
| `RT_TICK_PER_SECOND` | `100` | 系统时钟 | 系统节拍频率为 100 Hz，对应单次节拍周期 10 ms，由 CLINT 定时器周期中断驱动 |
| `RT_ALIGN_SIZE` | `8`（RV64）/ `4`（RV32） | 架构对齐 | 依据 `ARCH_CPU_64BIT` 宏自动选择 8 字节或 4 字节对齐粒度，与寄存器宽度保持一致 |
| `RT_NAME_MAX` | `8` | 内核对象 | 线程、信号量等内核对象的名称长度上限为 8 字节 |
| `RT_USING_COMPONENTS_INIT` | 启用 | 组件初始化 | 允许系统按链接段 `.rti_fn*` 顺序自动调用板级与组件初始化函数 |
| `RT_USING_USER_MAIN` | 启用 | 应用入口 | 启用系统 `main` 线程机制，用户代码可直接编写标准 `main()` 函数 |
| `RT_MAIN_THREAD_STACK_SIZE` | `512` | 主线程 | 主线程栈空间为 512 字节；在 RV64 配置下同时显式定义 `IDLE_THREAD_STACK_SIZE = 512` |
| `RT_USING_OVERFLOW_CHECK` | 启用 | 调试保护 | 在线程切换路径中检测线程栈底魔数是否被覆写破坏，防止栈溢出破坏相邻数据结构 |
| `RT_USING_TIMER_SOFT` | 关闭（`0` 并 `#undef`） | 软件定时器 | 关闭独立软件定时器线程以节省线程栈与调度开销，保留硬定时器链表 |
| `RT_USING_SEMAPHORE` / `RT_USING_MAILBOX` | 启用 | 线程间通信 | 保留轻量级信号量与邮箱机制，关闭互斥量、事件与消息队列 |
| `RT_USING_HEAP` / `RT_USING_SMALL_MEM` | 启用 | 动态内存 | 启用面向小内存场景的链表式动态堆管理器，支持动态创建线程与 FinSH 控制块 |
| `RT_USING_CONSOLE` / `RT_CONSOLEBUF_SIZE` | 启用 / `256` | 控制台 | 启用 `rt_kprintf` 格式化输出，单次格式化缓冲区大小为 256 字节 |
| `RT_USING_DEVICE` | 关闭 | 设备框架 | 控制台与 FinSH 直接对接板级 UART0 轮询接口，不引入通用设备驱动层 |
| `#include "finsh_config.h"` | 启用 | 命令行 | 启用 `RT_USING_FINSH` 与 `FINSH_USING_MSH_ONLY`，关闭传统 C 风格解析器 |

### 1.2 从复位入口到内核调度器启动的初始化链路

在 `deps/software-level/rt-thread-nano/rtthread_nano.mk` 中，编译选项统一注入 `-DRTOS_RTTHREAD=1`，该宏控制底层启动汇编 `deps/software-level/bsp/startup.S` 与内核启动文件 `deps/software-level/rt-thread-nano/src/components.c` 的衔接方式。处理器复位释放后，软件按以下五个阶段完成启动与多任务切换：

1. **底层汇编初始化（`startup.S`）**：程序从 ITCM 起始地址 `0x0800_0000` 处的 `_start` 执行，加载全局指针寄存器 `gp = __global_pointer$` 与初始栈指针 `sp = _sp`（位于 DTCM 顶部 `0x0901_0000`），将 `.data` 段从加载地址复制到运行地址，并清零 DTCM `.bss` 段与 SRAM `.sram.bss` 段。随后依据 `RTOS_RTTHREAD` 宏，将机器模式陷阱向量寄存器 `mtvec` 写入 `SW_handler` 入口地址，跳过裸机 `SystemInit`，直接调用 `entry`。
2. **内核启动总控（`entry()` 与 `rtthread_startup()`）**：在 `components.c` 中，GNU 工具链入口函数 `entry()` 调用 `rtthread_startup()`。该函数首先调用 `rt_hw_interrupt_disable()` 关闭全局机器模式中断（清除 `mstatus.MIE`），防止初始化期间被异步中断打断。
3. **板级硬件与内存堆准备**：`rtthread_startup()` 调用 `rt_hw_board_init()` 完成中断向量表初始化、CLINT 节拍定时器配置、PLIC 外部中断注册、GPIO0 与 UART0 初始化、板级组件自动初始化以及动态堆初始化；随后调用 `rt_show_version()` 通过 UART0 打印 RT-Thread 版本横幅。
4. **内核对象与系统线程创建**：依次调用 `rt_system_timer_init()` 初始化系统定时器链表、`rt_system_scheduler_init()` 初始化 32 级就绪队列、`rt_application_init()` 动态创建名为 `"main"` 的主线程（入口 `main_thread_entry`，栈大小 512 字节，优先级 `RT_THREAD_PRIORITY_MAX / 3 = 10`，时间片 20 节拍），以及调用 `rt_thread_idle_init()` 创建最低优先级的空闲线程。
5. **调度器启动与应用接管**：`rt_system_scheduler_start()` 从就绪队列选取最高优先级线程并调用 `rt_hw_context_switch_to()` 切入首个线程。主线程 `main_thread_entry()` 首先执行 `rt_components_init()` 遍历链接脚本 `link.lds` 中 `__rt_init_start` 至 `__rt_init_end` 之间的 `.rti_fn*` 段（包含 `finsh_system_init` 自动启动命令行线程），随后调用 `applications/main.c` 中的 `main()` 函数。若构建时启用了 `RT_NANO_AUTORUN_COREMARK=1` 或 `RT_NANO_AUTORUN_DHRYSTONE=1`，`main()` 将在系统就绪后自动执行对应的性能基准测试。

### 1.3 板级初始化（`rt_hw_board_init`）与动态堆区间映射

板级初始化函数 `rt_hw_board_init()` 定义于 `deps/software-level/rt-thread-nano/bsp/board.c`，按硬件依赖顺序完成处理器中断架构、片上外设与动态内存堆的配置：

1. **中断分发体系建立**：调用 `rt_hw_interrupt_init()` 将 `trap_common.c` 中长度为 32 的中断描述符表 `rv32irq_table[32]` 全部指向默认处理函数 `rt_hw_interrupt_handle`；调用 `rt_hw_ticksetup()` 注册并使能机器模式定时器中断（`MachineTimer_IRQn = 7`）；安装机器模式软件中断处理函数 `swi_handler`（`MachineSoftware_IRQn = 3`，内部调用 `CLINT_ClearSWIRQ()` 清除 `MSIP` 挂起位）并执行 `__enable_sw_irq()`；调用 `plic_init()` 初始化平台级中断控制器（基地址 `0x0C00_0000`），使能外部中断并向 `MachineExternal_IRQn = 11` 注册包装函数 `plic_dispatch_wrapper`，由其转发至 `plic_dispatch()`。
2. **外设引脚与串口初始化**：调用 `gpio_enable_output(GPIO0, 0xFFFFFFFF)` 与 `gpio_write(GPIO0, 0xFFFFFFFF, 0)` 将 GPIO0 全部引脚配置为输出低电平；当启用 `RT_USING_CONSOLE` 时调用 `nano_uart_init()` 配置 UART0。
3. **板级组件与动态堆初始化**：当启用 `RT_USING_COMPONENTS_INIT` 时调用 `rt_components_board_init()`；当同时启用 `RT_USING_USER_MAIN` 与 `RT_USING_HEAP` 时，调用 `rt_system_heap_init((void *)HEAP_BEGIN, (void *)HEAP_END)` 初始化小内存动态堆。

在链接脚本 `deps/software-level/bsp/link.lds` 中，Alkaid 的片上存储区划分为三个物理段：

| 存储区域 | 起始地址 | 容量 | 主要承载段与关键链接符号 |
| --- | --- | --- | --- |
| `itcm` | `0x0800_0000` | 128 KiB | `.init`、`.text`、`FSymTab`（`__fsymtab_start` 至 `__fsymtab_end`）、`VSymTab`、`.rti_fn*`（`__rt_init_start` 至 `__rt_init_end`）、`.itcm.rodata` |
| `dtcm` | `0x0900_0000` | 64 KiB | `.data`、`.rodata`、`.sdata`（`__global_pointer$ = . + 0x800`）、`.bss`（结束符号 `_end`）、`.stack`（默认 `__stack_size = 4K`，栈顶 `_sp = __rt_rvstack = 0x0901_0000`） |
| `sram` | `0x8000_0000` | 256 KiB | `.sram.text`（含 `xprintf` 代码）、`.sram.rodata`、`.tohost`、`.sram.data`、`.sram.bss`、`.heap`（`_heap_start` 起分配 16 KiB 至 `_heap_end`） |

在 `board.c` 中，宏 `HEAP_BEGIN` 绑定外部链接符号 `&_end`，宏 `HEAP_END` 绑定 `&_heap_end`。在当前多段链接布局下，`_end` 位于 DTCM 区域 `.bss` 段末尾，而 `_heap_end` 位于 SRAM 区域 `.heap` 段末尾；动态堆管理器在初始化时会依据两者的地址差写入首尾内存块控制头，因此若将全部数据段集中于同一连续 RAM 空间时可直接复用 `_end` 至 `_heap_end`，而在 ITCM/DTCM/SRAM 分离映射下需确保实际分配区间不跨越 DTCM 与 SRAM 之间的未映射空洞，或在独立 SRAM 堆配置中使用 `_heap_start` 作为堆起始地址。

### 1.4 基于 CLINT `MTIME`/`MTIMECMP` 的系统节拍定时器接入

Alkaid 的核内本地中断控制器（CLINT，Core-Local Interruptor）映射于基地址 `ALKAID_CLINT_BASE = 0x0200_0000`，其在 `deps/software-level/bsp/include/clint.h` 中定义的三个寄存器偏移为：`MSIP`（偏移 `0x0000`，32 位软件中断触发寄存器）、`MTIMECMP`（偏移 `0x4000`，64 位定时器比较值寄存器）与 `MTIME`（偏移 `0xBFF8`，64 位自由递增计数器）。

RT-Thread Nano 的系统节拍接入流程如下：

1. **节拍周期计算**：`board.c` 定义 `SYSTICK_TICK_CONST = SOC_TIMER_FREQ / RT_TICK_PER_SECOND`。其中 `SOC_TIMER_FREQ` 在 `sys_defs.h` 中等价于 `SYSTEM_CLOCK`，而 `rtthread_nano.mk` 通过编译参数 `RT_NANO_SYSTEM_CLOCK_MHZ`（默认 `100`，Vivado FPGA 导出时自动与 `PIPELINE_TARGET_CLK_MHZ` 保持同步，分别为 50 MHz、100 MHz 或 150 MHz）向全部编译单元注入 `-DSYSTEM_CLOCK=$(RT_NANO_SYSTEM_CLOCK_HZ)UL`。在默认 100 MHz 时钟与 100 Hz 节拍下，每次节拍间隔为 $100{,}000{,}000 / 100 = 1{,}000{,}000$ 个周期。
2. **定时中断初始化（`rt_hw_ticksetup`）**：调用 `SysTick_Config(SYSTICK_TICK_CONST)` 将 `CLINT->MTIME` 清零、将 `CLINT->MTIMECMP` 设为 `ticks` 并置位 `mie.MTIE`（`bit 7`）；随后调用 `rt_hw_interrupt_install(MachineTimer_IRQn, timer_irq_handler, RT_NULL, "timerirq")` 完成句柄绑定并再次确认定时器中断使能。
3. **中断重载与防溢出保护（`timer_irq_handler`）**：当 `CLINT->MTIME >= CLINT->MTIMECMP` 时，硬件拉高机器模式定时器中断信号。进入 `timer_irq_handler()` 后，首先调用 `SysTick_Reload(SYSTICK_TICK_CONST)` 清除中断挂起并安排下一次中断：函数读取当前 `cur_ticks = CLINT->MTIME`，计算 `reload_ticks = ticks + cur_ticks`；在正常无溢出分支（`reload_ticks > cur_ticks`）直接写入 `CLINT->MTIMECMP = reload_ticks`，若发生 64 位无符号加法回绕则将 `CLINT->MTIME` 归零并令 `CLINT->MTIMECMP = ticks`。重载完成后调用 `rt_tick_increase()` 递增全局节拍计数、检查超时定时器并递减当前线程时间片；当时间片耗尽或更高优先级线程就绪时，内核在中断上下文中触发调度请求。

### 1.5 基于 UART0 的控制台输出与 FinSH 交互式命令行接入

RT-Thread Nano 控制台与 FinSH 命令行复用 APB 总线上的 UART0 外设（基地址 `UART0_BASE = ALKAID_PERIPH_BASE + 0x04000 = 0x8400_4000`，其中 `ALKAID_PERIPH_BASE = 0x8400_0000`）。

- **串口参数与输出适配**：`nano_uart_init()` 调用 `uart_init(CONSOLE_UART, 115200)`、`uart_config_stopbit(CONSOLE_UART, UART_STOP_BIT_1)` 与 `uart_disable_paritybit(CONSOLE_UART)`，配置为 115200 bps、8 位数据、1 位停止位、无校验。控制台底层输出函数 `rt_hw_console_output(const char *str)` 逐字节扫描字符串，遇到换行符 `'\n'` 时自动先向 UART0 写入回车符 `'\r'` 再写入 `'\n'`，保证串口终端与仿真日志换行对齐。
- **命令行字符读取与处理器让出**：在 `RT_USING_FINSH` 使能条件下，`board.c` 实现 `rt_hw_console_getchar()`。该函数查询 UART0 线路状态寄存器（`CONSOLE_UART->LSR & 0x1`）：若接收数据就绪则调用 `uart_read(CONSOLE_UART)` 返回字符；若当前无输入则调用 `rt_thread_mdelay(10)` 挂起 10 ms（1 个系统节拍）并返回 `-1`，避免轮询空转独占处理器时间，从而允许低优先级线程或空闲线程正常运行。
- **FinSH/MSH 线程与命令符号表**：`finsh_config.h` 启用 `FINSH_USING_MSH` 与 `FINSH_USING_MSH_ONLY`，配置 `FINSH_THREAD_PRIORITY = 21` 与 `FINSH_THREAD_STACK_SIZE = 4096`。`finsh_system_init()` 在 `rt_components_init()` 阶段由组件自动初始化机制执行，加载链接脚本导出的 `__fsymtab_start` 至 `__fsymtab_end` 命令表并创建 `"tshell"` 线程。CoreMark 与 Dhrystone 组件分别通过 `MSH_CMD_EXPORT(coremark, ...)` 与 `MSH_CMD_EXPORT_ALIAS(dhrystone_cmd, dhrystone, ...)` 将测试入口注册至 `FSymTab`，用户可在串口交互终端中直接输入 `coremark [iterations]` 或 `dhrystone [runs]` 触发运行。

## 2. RISC-V 处理器上下文切换与中断分发机制

Alkaid 的 RT-Thread Nano 处理器移植层位于 `deps/software-level/rt-thread-nano/libcpu/risc-v/alkaid/`，包含 `cpuport.h`、`cpuport.c`、`rt_hw_stack_frame.h`、`context_gcc.S`、`interrupt_gcc.S`、`trap_gcc.S` 与 `trap_common.c` 七个文件。该移植层通过条件宏同时兼容 RV32 与 RV64 架构以及可选浮点扩展（`ARCH_RISCV_FPU`）与嵌入式精简寄存器集（`__riscv_32e`）。

### 2.1 RV32/RV64 线程栈帧布局

`cpuport.h` 根据 `ARCH_CPU_64BIT` 宏统一抽象访存指令与寄存器字节宽度：在 RV64 下定义 `STORE = sd`、`LOAD = ld`、`REGBYTES = 8`；在 RV32 下定义 `STORE = sw`、`LOAD = lw`、`REGBYTES = 4`。标准整数寄存器配置下，每个线程被挂起或被中断打断时，其栈顶均保存一个固定包含 32 个 `rt_ubase_t` 槽位的 `struct rt_hw_stack_frame` 结构体（RV32 占 128 字节，RV64 占 256 字节；若启用单/双精度浮点单元，则在整数栈帧上方额外预留 32 个浮点寄存器槽 `f0`–`f31`）。

线程栈帧各槽位相对当前栈指针 `sp` 的偏移与用途如下表所示：

| 槽位索引 | 相对 `sp` 偏移 | 结构体成员 | 对应硬件寄存器 | 保存与恢复规则说明 |
| --- | --- | --- | --- | --- |
| `0` | `0 * REGBYTES` | `epc` | `mepc` | 恢复执行时的目标程序计数器；主动切换时存入返回地址 `x1/ra`，中断切换时存入 `csrr mepc` |
| `1` | `1 * REGBYTES` | `ra` | `x1`（`ra`） | 函数返回地址；新线程初始化时写入退出函数 `texit` |
| `2` | `2 * REGBYTES` | `mstatus` | `mstatus` | 线程状态快照，主要携带 `MPIE`（`bit 7`，`0x80`）与 `MPP`（`bits [12:11]`，`0x1800`） |
| `3` | `3 * REGBYTES` | `gp` | `x3`（`gp`） | 全局指针在系统启动后保持静态不变，汇编切换路径保留槽位而不重复读写 |
| `4` | `4 * REGBYTES` | `tp` | `x4`（`tp`） | 线程指针寄存器 |
| `5`–`7` | `5..7 * REGBYTES` | `t0`–`t2` | `x5`–`x7` | 临时寄存器 `t0`–`t2` |
| `8`–`9` | `8..9 * REGBYTES` | `s0_fp`、`s1` | `x8`–`x9` | 被调用者保存寄存器 `s0/fp`、`s1` |
| `10`–`17` | `10..17 * REGBYTES` | `a0`–`a7` | `x10`–`x17` | 参数与返回值寄存器；新线程初始化时将线程入口参数 `parameter` 写入 `a0` |
| `18`–`27` | `18..27 * REGBYTES` | `s2`–`s11` | `x18`–`x27` | 被调用者保存寄存器 `s2`–`s11`（`__riscv_32e` 配置下省略 `x16`–`x31`） |
| `28`–`31` | `28..31 * REGBYTES` | `t3`–`t6` | `x28`–`x31` | 临时寄存器 `t3`–`t6` |

硬件零寄存器 `x0` 恒为 0 无需保存，栈指针 `x2`（`sp`）则直接保存在线程控制块字段 `thread->sp` 中，因此原本属于 `x0`、`x2` 的槽位 0 与槽位 2 被复用于存放 `epc` 与 `mstatus`，使通用寄存器编号 `x(i)`（$i \ge 4$）与栈槽偏移 `i * REGBYTES(sp)` 严格一一对应，简化了汇编寻址。

### 2.2 线程栈初始化与首次调度启动（`rt_hw_stack_init` 与 `rt_hw_context_switch_to`）

创建新线程时，内核调用 `cpuport.c` 中的 `rt_hw_stack_init(tentry, parameter, stack_addr, texit)` 在线程栈顶伪造一次中断返回现场：

1. 将传入栈顶指针 `stack_addr` 向上调整一个字宽后按 `REGBYTES` 向下对齐，再减去 `sizeof(struct rt_hw_stack_frame)` 得到初始栈指针 `stk`。
2. 遍历整个栈帧写入哨兵字 `0xdeadbeef`，便于调试阶段识别未初始化寄存器槽位。
3. 填充四个关键字段：`frame->epc = (rt_ubase_t)tentry`（线程入口地址）、`frame->a0 = (rt_ubase_t)parameter`（入口参数）、`frame->ra = (rt_ubase_t)texit`（线程函数返回时的退出钩子）以及 `frame->mstatus = 0x1880`（若开启 FPU 则为 `0x7880`，额外置位 `FS = 2'b11`）。数值 `0x1880` 的二进制含义为 `MPP[12:11] = 2'b11`（机器模式）且 `MPIE[7] = 1'b1`（`mret` 返回后自动开启全局中断 `MIE`）。

当 `rt_system_scheduler_start()` 启动首个线程时，调用 `context_gcc.S` 中的 `rt_hw_context_switch_to(rt_ubase_t to)`：该函数从 `a0` 指向的 `&to_thread->sp` 加载目标线程栈指针至 `sp`，读取槽 2 写入 `mstatus`，随即跳转至公共恢复出口 `rt_hw_context_switch_exit` 完成全部寄存器出栈并执行 `mret` 跳入首个线程入口。

### 2.3 线程级上下文切换与 `mstatus.MPIE/MPP` 恢复原理

在线程上下文中因延时、阻塞或主动让出触发调度时，内核调用 `rt_hw_context_switch(rt_ubase_t from, rt_ubase_t to)`（`a0 = &from_thread->sp`，`a1 = &to_thread->sp`）。其汇编执行逻辑分为保存当前线程现场与恢复目标线程现场两段：

1. **保存切出线程现场**：先将 `sp` 向下移动 `32 * REGBYTES` 并将新栈顶写回 `*(rt_ubase_t *)a0`；将当前返回地址 `x1`（`ra`）同时写入 `0 * REGBYTES(sp)`（`epc`）与 `1 * REGBYTES(sp)`（`ra`），确保该线程下次被切回时 `mret` 直接从 `rt_hw_context_switch` 的调用点下一条指令继续执行。
2. **捕获当前中断使能状态并映射至 `MPIE`**：汇编执行 `csrr a0, mstatus` 与 `andi a0, a0, 8` 提取当前 `mstatus.MIE`（`bit 3`）；若 `MIE == 1` 则将 `a0` 置为 `0x80`（即 `MPIE` 位 `bit 7`），否则为 `0`，并存入槽 2（`2 * REGBYTES(sp)`）。随后依次保存 `x4` 至 `x31`。
3. **加载目标线程栈并由 `mret` 原子恢复状态**：执行 `LOAD sp, (a1)` 切换至目标线程栈指针，跳入 `rt_hw_context_switch_exit`。出口代码依次执行：
   - 从 `0 * REGBYTES(sp)` 恢复 `mepc`，从 `1 * REGBYTES(sp)` 恢复 `x1`。
   - 将常数 `0x1800`（无 FPU）或 `0x7800`（有 FPU）写入 `mstatus`，强制设定 `MPP = 2'b11` 并清零当前 `MIE` 与 `MPIE`；随后从 `2 * REGBYTES(sp)` 加载目标线程保存的 `mstatus` 片段并以 `csrs mstatus, a0` 置位其 `MPIE` 位。
   - 恢复 `x4`–`x31`，将 `sp` 回调 `32 * REGBYTES`，最后执行 `mret` 指令。硬件在 `mret` 周期内原子执行三项操作：令 `PC <- mepc`、令 `mstatus.MIE <- mstatus.MPIE`（同时 `MPIE <- 1`）、保持处理器处于 `MPP` 指定的机器特权级。由此实现“切入线程指令流”与“恢复该线程中断开关状态”的同步完成，避免在恢复通用寄存器中途被中断重入。

### 2.4 统一中断入口 `SW_handler` 与中断内延迟切换机制

当异步中断（CLINT 定时/软件中断、PLIC 外部中断）或同步异常发生时，处理器硬件自动将当前 `PC` 存入 `mepc`、记录原因至 `mcause`、将 `MIE` 备份至 `MPIE` 并清零 `MIE`，随后跳转至 `mtvec` 指向的 `SW_handler`（定义于 `interrupt_gcc.S`）。

`SW_handler` 与 `trap_gcc.S`、`trap_common.c`、`cpuport.c` 协同完成中断处理与延迟线程切换：

1. **保存被中断线程现场并切换中断栈**：入口处再次执行 `csrci mstatus, 0x8` 确保关中断，在当前线程栈上分配 `32 * REGBYTES` 空间，保存 `x5`、`x1` 以及 `x4`–`x31`，并向槽 2 写入常数 `0x80`（确保返回线程后重新开启 `MIE`）。随后执行 `move s0, sp` 暂存当前线程栈顶，再执行 `la sp, _sp` 切换至 DTCM 顶部的独立中断栈，防止深层中断服务例程耗尽普通线程的 512 字节小栈。
2. **中断嵌套计数与向量分发**：调用 `rt_interrupt_enter()` 递增中断嵌套深度，调用 `rt_hw_do_after_save_above`（位于 `trap_gcc.S`）。该函数读取 `a0 = mcause`、`a1 = mepc`、`a2 = s0` 并调用 `rt_rv32_system_irq_handler(mcause, mepc, sp)`。`trap_common.c` 通过最高位掩码 `MCAUSE_INTERRUPT_MASK` 判定事件类型：若为同步异常（最高位为 0），则调用 `rt_show_stack_frame()` 打印寄存器现场；若为异步中断（最高位为 1），则取低 5 位 `irq_id = mcause & 0x1F` 查表调用 `rv32irq_table[irq_id].handler(irq_id, param)`。执行完毕后调用 `rt_interrupt_leave()` 退出中断嵌套，并执行 `move sp, s0` 切回被中断线程栈。
3. **中断内延迟上下文切换（`rt_hw_context_switch_interrupt`）**：在中断服务例程（例如 `timer_irq_handler` 调用 `rt_tick_increase()`）内部触发调度时，内核不会立即切换栈，而是调用 `cpuport.c` 中的 `rt_hw_context_switch_interrupt(from, to)`。该函数仅在非 SMP 模式下记录三个全局易失变量：若 `rt_thread_switch_interrupt_flag == 0` 则保存 `rt_interrupt_from_thread = from`，更新 `rt_interrupt_to_thread = to`，并将 `rt_thread_switch_interrupt_flag` 置为 `1`。
4. **中断返回前完成栈与 `mepc` 切换**：回到 `SW_handler` 后，汇编检测 `rt_thread_switch_interrupt_flag`：
   - 若标志为 `0`，直接跳转至 `spurious_interrupt` 标号恢复原线程寄存器并执行 `mret` 返回。
   - 若标志为 `1`，先清零标志，读取当前 `mepc` 存入原线程栈帧槽 0（`0 * REGBYTES(sp)`），将原线程 `sp` 写入 `*rt_interrupt_from_thread`；再从 `*rt_interrupt_to_thread` 加载目标线程 `sp`，从目标线程栈帧槽 0 取出目标 `epc` 写入 `mepc`，最后进入 `spurious_interrupt` 恢复目标线程的 `x1`、`mstatus`（`0x1800 | slot[2]`）与 `x4`–`x31` 并执行 `mret`。

该延迟切换机制将单次中断期间可能发生的多次调度请求合并为中断退出前的一次栈指针替换，兼顾了中断服务例程的执行效率与寄存器现场的一致性。

## 3. 性能基准测试移植与度量方法

Alkaid 软件仓库集成了 CoreMark 1.0 与 Dhrystone 2.1 两套工业标准嵌入式处理器性能基准，分别支持裸机运行（`deps/software-level/test/coremark/` 与 `deps/software-level/test/dhrystone/`）以及作为 RT-Thread Nano 组件运行（`deps/software-level/rt-thread-nano/components/CoreMark/` 与 `components/Dhrystone/`）。

### 3.1 CoreMark 移植结构与周期计数机制

CoreMark 的平台适配代码集中于 `core_portme.h` 与 `core_portme.c`。两套移植在计时源、内存分配方式与种子配置上保持统一设计，同时针对运行环境差异做了定向适配：

- **基于周期计数 CSR 的精确计时**：`start_time()` 与 `stop_time()` 均调用 BSP 函数 `get_cycle_value()`（实现于 `deps/software-level/bsp/lib/utils.c`）记录起止时刻 `t0`、`t1`，`get_time()` 返回无符号 64 位差值 `t1 - t0`。在 RV64 模式下，`get_cycle_value()` 直接执行单条 `read_csr(cycle)` 获取 64 位周期计数；在 RV32 模式下，该函数先后读取 `cycle` 低 32 位与 `cycleh` 高 32 位拼接成 64 位 `uint64_t` 周期值（在 Alkaid 处理器中 `cycle`/`cycleh` 与机器模式周期计数器 `mcycle`/`mcycleh` 同步递增）。
- **时间换算与无硬件浮点适配**：在 RT-Thread Nano 版本中，`time_in_secs(CORE_TICKS ticks)` 直接返回 `((secs_ret)ticks) / (secs_ret)CPU_FREQ_HZ`；在裸机版本 `deps/software-level/test/coremark/core_portme.c` 中，为降低 RV32 软浮点库执行 64 位无符号整数转双精度浮点的开销，函数先将 `ticks` 与 `CPU_FREQ_HZ` 同除以 `scale = 256` 缩减为 32 位整数后再执行浮点除法。
- **静态内存与易失种子配置**：两套移植均配置 `MEM_METHOD = MEM_STATIC`、`MEM_LOCATION = "STATIC"`（避免堆分配波动影响基准结果）、`MULTITHREAD = 1` 与 `SEED_METHOD = SEED_VOLATILE`，并在 `PERFORMANCE_RUN = 1` 下设定默认种子 `seed1_volatile = 0x0`、`seed2_volatile = 0x0`、`seed3_volatile = 0x66`（对应 2000 字节性能运行集）。裸机版本在 `coremark.mk` 中默认配置 `-DITERATIONS=1` 以便在仿真器中快速回归；RT-Thread Nano 版本在 `core_portme.h` 中默认 `ITERATIONS = 1000`，同时在 `core_main.c` 末尾实现命令行解析函数 `coremark(int argc, char *argv[])`，允许通过 FinSH 输入 `coremark <N>` 动态改写 `seed4_volatile` 或传入 `0` 启用自动校准。

### 3.2 编译器优化选项与位操作扩展配置

Alkaid 的指令集架构字符串由 `make.conf` 中的 `DEFAULT_RISCV_ARCH` 动态拼接生成：

```makefile
DEFAULT_RISCV_ARCH ?= rv$(XLEN)im$(if $(filter 1,$(ENABLE_A)),a,)$(if $(filter 1,$(ENABLE_C)),c,)$(if $(filter 1,$(ENABLE_ZBA)),_zba,)$(if $(filter 1,$(ENABLE_ZBB)),_zbb,)$(if $(filter 1,$(ENABLE_ZBC)),_zbc,)$(if $(filter 1,$(ENABLE_ZBS)),_zbs,)_zicsr
```

当启用 `ENABLE_ZBA=1`、`ENABLE_ZBB=1`、`ENABLE_ZBS=1`、`ENABLE_ZBC=1` 时，GCC 自动生成地址移位加（`sh1add`/`sh2add`/`sh3add`）、基础位操作（`clz`/`ctz`/`min`/`max`/`ror`/`rev8`/`orc.b`）、单比特操作（`bset`/`bclr`/`binv`/`bext`）与无进位乘法（`clmul`/`clmulh`/`clmulr`）指令，缩短 CoreMark 状态机解析、链表排序与 CRC16 计算中的位运算指令序列。

在 `deps/software-level/test/coremark/coremark.mk` 与 `deps/software-level/rt-thread-nano/rtthread_nano.mk` 中，面向 Alkaid 轻度乱序单发射流水线特性配置了一组系统化的 GCC `-O3` 编译优化选项：

- **激进循环展开与跨函数内联**：启用 `-funroll-loops -funroll-all-loops`、`-finline-functions -finline-small-functions -findirect-inlining -finline-functions-called-once`，并将内联阈值提高至 `--param max-inline-insns-auto=4000`、`--param large-function-insns=4000`、`--param inline-unit-growth=4000` 与 `-finline-limit=4000`，消除热点小函数的调用与返回开销。
- **分支结构与对齐优化**：启用 `-falign-functions=4 -falign-jumps=4 -falign-loops=4` 对齐跳转目标，使用 `-fno-crossjumping` 避免编译器合并尾代码破坏分支预测器局部历史模式，关闭 `-fno-if-conversion`、`-fno-if-conversion2` 与 `-fno-branch-count-reg` 以适配 Alkaid 分支预测与执行单元延迟特征。
- **寄存器分配与字长差异适配**：启用 `-frename-registers`、`-fweb` 与 `-fomit-frame-pointer` 减少伪数据相关与栈帧维护指令；在 `XLEN=64` 模式下额外追加 `-fno-builtin` 与 `-fno-web -ftree-dse`，规避 64 位裸机环境下标准库内建替换与特定数据流优化异常。

### 3.3 四组 CRC 校验机制与实测指标分析

CoreMark 在每次运行结束后，依据 `(seed1, seed2, seed3)` 查表确定标准参考索引 `known_id`。在 2000 字节性能运行模式下（`seed1 = 0x0, seed2 = 0x0, seed3 = 0x66`），对应 `known_id = 3`，程序依次核验四组 16 位 CRC 校验值：

| 校验项 | 对应工作负载算法 | `known_id = 3` 预期校验值 | 校验意义 |
| --- | --- | --- | --- |
| `crclist` | 链表查找、排序与反转（`core_list_join.c`） | `0xe714` | 验证指针访存、条件分支与内存读写一致性 |
| `crcmatrix` | 矩阵乘加与常数运算（`core_matrix.c`） | `0x1fd7` | 验证乘除法单元、循环计数与数组索引正确性 |
| `crcstate` | 有限状态机字符串解析（`core_state.c`） | `0x8e3a` | 验证 `switch-case` 跳转表与字节加载操作 |
| `crcfinal` | 全工作负载汇总校验（`results[0].crc`） | `0xe714` | 验证最终聚合状态与数据类型位宽检查零错误 |

依据仓库已归档的 `docs/design/vivado_a200t_matrix_report.md`，在统一 100 MHz 仿真时钟（`PIPELINE_TARGET_CLK_MHZ=100`、`SYSTEM_CLOCK=100000000UL`）、`XLEN=32`、单次迭代（`ITERATIONS=1`）条件下，Alkaid 三级（P3）、四级（P4）、五级（P5）流水线默认档与性能档（开启 `Zba/Zbb/Zbs/Zbc`、非对齐访存、64 项 1 路 LSU L0 Cache、CSR 读预译码及增强 BPU/TAGE）的实测 CoreMark 指标汇总如下（单次迭代运行时间不足 10 秒，用于同频横向性能对照而非官方认证报告分值）：

| 流水线档位 | 总周期数（`Total ticks`） | 仿真时间（s） | `Iterations/Sec` | `Iterations/MHz` | 分支预测准确率 | 四组 CRC 校验值 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| P3 默认档 | 287,139 | 0.002869 | 348.461195 | 3.48461195 | 92.3977% | `e714 / 1fd7 / 8e3a / e714` |
| P3 性能档 | 231,023 | 0.002309 | 433.065410 | 4.33065410 | 92.5179% | `e714 / 1fd7 / 8e3a / e714` |
| P4 默认档 | 297,080 | 0.002969 | 336.745689 | 3.36745689 | 92.3977% | `e714 / 1fd7 / 8e3a / e714` |
| P4 性能档 | 239,743 | 0.002396 | 417.334401 | 4.17334401 | 92.5200% | `e714 / 1fd7 / 8e3a / e714` |
| P5 默认档 | 300,948 | 0.003008 | 332.446808 | 3.32446808 | 92.3028% | `e714 / 1fd7 / 8e3a / e714` |
| P5 性能档 | 243,451 | 0.002432 | 411.184210 | 4.11184210 | 92.5284% | `e714 / 1fd7 / 8e3a / e714` |

对比同级流水线数据可见，启用位操作扩展、LSU L0 Cache 与增强分支预测器后，P5 档位的单次迭代周期数由 300,948 降至 243,451，每兆赫兹性能由 `3.3245 Iterations/MHz` 提升至 `4.1118 Iterations/MHz`，增幅达 23.68%；同时在开启处理器核外部 ICache（2048 行 1 路，8 KiB）与 DCache（1024 行 2 路，4 KiB）及 1 级 AXI 乒乓缓存后，所有对照配置均保持四组 CRC 严格一致。

### 3.4 Dhrystone 2.1 移植与 DMIPS/MHz 度量

Dhrystone 2.1 在 RT-Thread Nano 下的移植位于 `deps/software-level/rt-thread-nano/components/Dhrystone/dhry_1.c`，通过编译宏 `-DALKAID_DHRY -DNOENUM -DDHRY_ITERS=$(RT_NANO_DHRY_ITERS)`（默认 `2000` 次迭代）启用 Alkaid 适配路径：

1. **静态结构体分配**：启用 `ALKAID_DHRY` 后，使用静态变量 `Static_Ptr_Glob` 与 `Static_Next_Ptr_Glob` 替代标准库的 `malloc()`，消除堆分配对测量周期的干扰。
2. **周期计数与整数化指标计算**：迭代前后调用 `get_cycle_value()` 记录 `Begin_Time` 与 `End_Time`，计算总周期 `Cycles = End_Time - Begin_Time`。为避免无 FPU 配置下引入浮点精度误差，程序直接采用 64 位整数运算求解每秒运行次数（`DPS`）与千倍 `DMIPS/MHz` 指标（以 VAX 11/780 标称值 `1757 Dhrystones/s = 1 DMIPS` 归一化）：
   $$\text{DPS} = \left\lfloor \frac{\text{Number\_Of\_Runs} \times \text{CPU\_FREQ\_HZ}}{\text{Cycles}} \right\rfloor, \quad \text{DMIPS/MHz} \times 1000 = \left\lfloor \frac{\text{Number\_Of\_Runs} \times 10^9}{\text{Cycles} \times 1757} \right\rfloor$$
3. **结果核验与结构化输出**：运行结束后打印全部 18 项变量终值与预期值对照（包括 `Int_Glob = 5`、`Bool_Glob = 1`、`Ch_1_Glob = 'A'`、`Ch_2_Glob = 'B'`、`Arr_2_Glob[8][7] = Number_Of_Runs + 10` 以及 `Str_1_Loc`/`Str_2_Loc` 字符串），并输出机器可解析行 `DHRYSTONE_METRIC: RUNS=... CYCLES=... DPS=... DMIPS_MHZ_X1000=...`，便于自动化回归脚本提取指标。

## 4. 软硬件协同验证与回归体系

Alkaid 的验证与调试体系由仓库顶层 `Makefile`、`make.conf` 与 `verif/Makefile` 共同支撑，涵盖 Verilator 快速仿真、RISC-V ISA 架构回归、基准与 RTOS 回归、VCS/URG 分层覆盖率与 Spike 参考对照，以及 JTAG Debug Module 自动化测试与 OpenOCD+GDB 联合调试五类能力。整体工作流如下图所示：

![Alkaid 软硬件协同验证、基准回归与 JTAG 联合调试流程图](figures/sw_verif_flow.png)

如图所示，全局参数配置（`make.conf`）统一驱动 RISC-V 交叉编译、镜像拆分（`split_memory.sh`）与仿真模型构建，并分流进入四条并行验证通路：通路一（RISC-V ISA 架构回归，对应第 4.2 节）、通路二（基准测试与 RTOS 回归，对应第 3 节与第 4.3 节）、通路三（分层覆盖率与 Spike 参考对照，对应第 4.3 节）以及通路四（JTAG DM 自动化测试与 OpenOCD/GDB 联合调试，对应第 4.4 节与第 4.5 节），所有通路最终汇入统一的波形观测、Flash 烧录与发布门禁判定体系。

### 4.1 Verilator 仿真构建与运行流

全局配置文件 `make.conf` 将默认仿真器设为 `SIM_TOOL := verilator5`，并通过统一参数集控制 RTL 条件编译宏与软件工具链参数（包括 `XLEN=32/64`、`PIPELINE_STAGES=3/4/5`、`ENABLE_A/C/ZBA/ZBB/ZBS/ZBC`、`ENABLE_ICACHE/DCACHE/LSU_HOT_CACHE`、`DUMPWAVE=0/1` 等）。顶层 `Makefile` 提供四类 Verilator 编译入口以适配不同测试形态：

| 构建目标 | 关键编译宏与参数 | 适用场景 |
| --- | --- | --- |
| `alkaid` | `PC_WRITE_TOHOST=0` | 常规汇编与单程序交互仿真 |
| `alkaid_test` | `PC_WRITE_TOHOST=1` | RISC-V ISA 官方测试集回归，监控 `tohost` 写入自动判定通过或失败 |
| `alkaid_no_timeout` | 向 `tb_top.sv` 顶部注入 `` `define DISABLE_TIMEOUT ``，且 `ENABLE_UART_SIM=1` | CoreMark、Dhrystone 与 RT-Thread Nano 等长周期程序运行，开启仿真端 UART0 串口字符实时打印 |
| `riscv_dv_verilator_compile` | `SIM_OPTIONS_COMMON=--coverage`、`ENABLE_UART_SIM=0`、`VERILATOR_CXX_OPT=-O1` | 配合 `riscv-dv` 随机程序执行带覆盖率采集与 `+commit_dbg +mem_write_dbg` 日志记录的独立仿真 |

软件镜像经 `riscv64-unknown-elf-gcc` 编译链接生成 ELF 文件后，由 `objcopy -O verilog` 转换为 Verilog Hex 格式，再由 `deps/tools/split_memory.sh` 按 `link.lds` 地址空间拆分为 `main_itcm.verilog`、`main_dtcm.verilog` 等分段镜像供仿真平台加载。

### 4.2 RISC-V ISA 架构测试集回归

顶层 `Makefile` 中的 `compile_test_src` 与 `test_all` 目标构成完整的指令集一致性回归流水线。`deps/software-level/test/isa_test/test_src/` 目录完整包含 RV32 与 RV64 两套测试源码，覆盖以下测试类别：

- **基础与乘除法测试**：`rv32/64ui`（基础整数指令，当 `ENABLE_MISALIGNED_DATA != 1` 时自动排除 `ma_data` 非对齐访存用例）、`rv32/64um`（乘除法扩展）、`rv32/64mi`（机器模式特权、CSR 与异常中断测试）。
- **可选标准扩展测试**：由 `make.conf` 开关按需纳入回归集合，包括 `ENABLE_A=1` 对应的 `ua`（原子指令扩展）、`ENABLE_C=1` 对应的 `uc`（16 位压缩指令扩展），以及 `ENABLE_ZBA/ZBB/ZBS/ZBC=1` 对应的 `uzba`、`uzbb`、`uzbs`、`uzbc` 四组位操作扩展测试。

执行 `make test_all`（可通过 `TESTCASE=ui,um,zba` 指定子集）时，构建系统首先并行编译全部汇编用例并执行双存储区镜像拆分，随后逐例运行 Verilator 仿真并输出日志至 `build/test_out/rv<XLEN>*.log`，最后调用 `deps/tools/find_test_fail.sh` 扫描全部日志生成 `build/regress.res` 汇总判定结果。

### 4.3 分层覆盖率回归、Spike 对照与基准自动化回归

针对流片级与多流水线发布验证，仓库在 `verif/` 目录下构建了由 `verif/scripts/verif_case_manager.py`、`regression_task_plan.py` 与 `run_regression.py` 驱动的分层验证与覆盖率合并体系（详细统计见 `docs/design/verification_report.md`）：

- **三流水线独立验证与任务规模**：`p3`（`REGRESSION_STAGES=3`）、`p4`（`REGRESSION_STAGES=4`）与 `p5`（`REGRESSION_STAGES=5`）分别在 `build/verif/pipelines/p{3,4,5}` 下独立完成综合展开（elaboration）与回归验证。逻辑用例注册表共有 405 项逻辑用例，按适用配置展开为 1210 项可执行条目，包含 SoC 参考采集与覆盖率合并在内的完整覆盖率任务计划共计 1309 项。其中涵盖 111 项模块级定向测试、28 项访存参数测试、252 项 `riscv-dv` 随机程序（RV32 与 RV64 各 126 项，覆盖 21 类指令模式）、192 项排序编译组合（8 种排序算法 × 8 种编译配置 × 3 种流水线）以及 515 项边界条件与补充程序。
- **Spike 参考模型双轨对照**：全部裸机验证程序使用 `verif/programs/program_runtime.S`，运行结束时向内存写入连续 8 个 32 位程序结果校验字（`program_signature`）与 `tohost`。验证运行器通过 `MEM_WRITE_DBG` 捕获 RTL 提交记录，并与 Spike 参考模型在同一地址区间的提交记录逐字比对，仅在内部失败数为零、`tohost` 成功、处理器核活性检查（`SYSTEM_CHECK_PASS`）与 8 字校验和全部一致时记录 PASS。
- **覆盖率合并门禁与当前实测参考**：`verif/Makefile` 通过 VCS/URG 将各配置模块、系统与程序 VDB 合并为单配置 `merge_soc` 与跨配置 `merge_all`（不加载任何覆盖率豁免文件）。在当前工作区可读取的精简覆盖率参考库（`build/verif/pipelines_cov_min`）中，p3、p4、p5 的原始行覆盖率分别为 96.69%、97.33% 与 98.24%，断言覆盖率均为 100.00%，加载合法参数排除文件后行覆盖率均达到 100.00%；正式发布仍以 1309 项完整回归及 `merge_all` 行与功能组双 100% 为准。
- **CoreMark 与 RT-Thread Nano 自动化探针**：顶层 `make coremark` 与 `make rt_thread_nano` 在启动仿真前，通过 `objdump -d` 自动解析反汇编中 `<main>` 或 `<core_mark>` 调用 `<start_time>` 与 `<stop_time>` 的指令地址，生成 `+coremark_start_pc=<addr> +coremark_stop_pc=<addr>` 仿真参数；当开启 `BRANCH_STATS=1` 或 `BRANCH_DBG=1` 时额外注入 `+branch_stats_live` 或 `+branch_dbg`，在计时窗口内精确统计分支预测命中率与误预测明细。

### 4.4 JTAG Debug Module 自动化测试用例（`JTAG_CASE=all`）

Alkaid 集成符合 RISC-V External Debug Support v0.13.2 规范的 JTAG 调试模块（`ENABLE_JTAG_DM=1`，5 位指令寄存器，`IDCODE = 0x1e200a6d`）。顶层目标 `make jtag_compile` 使用 Verilator 编译 `tb_jtag_dm.sv`、`tb_qspi_flash_model.sv` 与 C++ 驱动 `tb_jtag_dm.cc` 生成仿真可执行文件 `build/jtag_dm_verilator/Vtb_jtag_dm`。执行 `make jtag_test JTAG_CASE=all` 将按序自动运行 T1 至 T6 六组测试，全部通过后输出 `JTAG_DM_TEST_PASS (case=all)`：

| 用例编号 | `JTAG_CASE` 参数 | 验证对象与关键检查点 |
| --- | --- | --- |
| `T1` | `tap` | 复位 JTAG TAP 状态机，读取并校验 `IDCODE = 0x1e200a6d`、`DTMCS` 版本与 `DMSTATUS` 就绪状态 |
| `T2` | `abstract` | 发起挂起请求（`haltreq`）等待处理器进入调试模式，通过 Abstract Command 读写 `dpc`、通用寄存器及 CSR |
| `T3` | `sba` | 通过 System Bus Access（SBA）执行片上内存单字读写、突发写入（`sba_write_burst32`）以及非法地址错误响应检查 |
| `T4` | `progbuf` | 向 Program Buffer 注入 4 条调试指令序列并执行，核验通用寄存器 `x6` 与 SRAM 地址 `0x8000_2100` 写入值一致 |
| `T5` | `step` | 置位 `dcsr.step` 单步标志，连续执行单步调试并逐拍核验 `dpc` 递增、`x7` 寄存器变化与退出原因 `cause` |
| `T6` | `flash` | 联合 BootROM 下载模式与 Micron MT25QL128ABA 仿真模型完成五阶段验证：`T6a` 校验 `READ_JEDEC == 0x0020BA18`、`T6b` 执行 4 KiB 扇区擦除（`ERASE_4K`）、`T6c` 写入跨页 ALKB 镜像（`PROGRAM`）、`T6d` 回读校验（`VERIFY`）、`T6e` 释放复位验证 4-4-4 QPI 模式冷启动并写回 `tohost` |

### 4.5 OpenOCD 与 GDB 联合调试及 Flash 烧录流程

除自动化自检外，`Vtb_jtag_dm` 内置 `remote_bitbang`（RBB）TCP 服务端，支持与 OpenOCD 及 RISC-V GDB 构成完整的软硬件交互式源码级调试环境。OpenOCD 配置文件 `deps/hardware-level/src/alkaid/debug/alkaid_openocd.cfg` 将适配器驱动设为 `remote_bitbang`，声明 `alkaid.cpu` 目标（`-irlen 5 -expected-id 0x1e200a6d`），并配置内存访问优先级为 `riscv set_mem_access sysbus progbuf abstract`，优先通过低开销的 SBA 通道读写片上存储。

联合调试链路涉及四个默认本地端口：Verilator RBB 监听 `127.0.0.1:9824`（`JTAG_RBB_PORT`），OpenOCD 分别对外暴露 GDB 服务端口 `3333`（`OPENOCD_GDB_PORT`）、Telnet 控制端口 `4444`（`OPENOCD_TELNET_PORT`）与 TCL RPC 端口 `6666`（`OPENOCD_TCL_PORT`）。开发者可使用以下两种方式启动调试：

1. **联合启动**：执行 `make jtag_openocd_gdb GDB_ELF=path/to/app.elf`。Makefile 脚本在后台依次启动 `Vtb_jtag_dm --rbb-start-halted` 与 OpenOCD，通过 Python 端口探测等待 `9824` 与 `3333` 就绪后自动启动 GDB，执行 `target extended-remote localhost:3333` 与 `info registers`，并在退出时通过 `trap cleanup` 自动回收后台仿真与 OpenOCD 进程。
2. **三终端分离调试**：分别在三个终端执行 `make jtag_sim`、`make jtag_openocd` 与 `make jtag_gdb GDB_ELF=path/to/app.elf`，便于独立查看仿真日志、OpenOCD 协议交互与 GDB 断点单步。
3. **QSPI Flash 在线烧录**：在 OpenOCD 或 RBB 服务运行期间，执行 `make jtag_flash_download FLASH_ELF=build/app.elf`（默认通过 `openocd-rpc` 连接 `6666` 端口，亦可通过 `FLASH_BACKEND=rbb` 直连 `9824` 端口），由 `deps/tools/jtag_flash_download.py` 将程序镜像烧录至 16 MiB Micron MT25Q Flash 末尾 2 MiB 应用分区（偏移 `SOC_FLASH_APP_OFFSET = 0x00E0_0000`），并按 `FLASH_VERIFY=1` 与 `FLASH_REBOOT=1` 自动执行回读校验与复位冷启动。

## 5. 典型工程实例分析

### 5.1 工程实例一：CLINT 定时中断触发下双线程上下文切换的栈帧与寄存器流转

本实例追踪 RV32 配置（`REGBYTES = 4`，单栈帧 128 字节，无 FPU）、系统时钟 100 MHz（`SYSTICK_TICK_CONST = 1,000,000`）下，正在运行的 `main` 线程（线程 A，优先级 10，剩余时间片 1 节拍）在 CLINT 定时中断触发后被同级或高优先级就绪线程 `tshell`（线程 B，经 `rt_thread_mdelay(10)` 定时到期唤醒）抢占切换的完整硬件与汇编流转过程。

假设中断到达前瞬间，线程 A 执行至指令地址 `PC = 0x0800_1240`，当前栈指针 `sp = 0x0900_4B80`，全局中断开启（`mstatus.MIE = 1`，即 `mstatus = 0x0000_1888`）；线程 B 上次主动挂起时其控制块保存的栈顶指针 `thread_B->sp = 0x0900_5F00`，该栈帧槽 0 存有返回地址 `0x0800_26A4`，槽 2 存有 `0x0000_0080`（`MPIE = 1`）。

| 阶段 | 执行位置与触发事件 | `mepc` / `mcause` | `mstatus` 关键位 | `sp` 与全局切换变量状态 | 栈帧与寄存器关键动作 |
| --- | --- | --- | --- | --- | --- |
| 1. 中断触发 | `CLINT->MTIME` 递增至 `1,000,000 == MTIMECMP`，硬件响应 `MachineTimer_IRQn` | `mepc = 0x0800_1240`，`mcause = 0x8000_0007` | `MPIE <- 1`，`MIE <- 0`，`MPP <- 11` | `sp = 0x0900_4B80`，`flag = 0` | 处理器冲刷流水线并跳转至 `mtvec = SW_handler` |
| 2. 现场压栈与切换中断栈 | `SW_handler` 入口（`interrupt_gcc.S` 第 19–98 行） | 不变 | `csrci mstatus, 0x8` 维持 `MIE = 0` | `sp` 先减 `128` 至 `0x0900_4B00`，存 `s0 = 0x0900_4B00`，再切至中断栈 `sp = _sp = 0x0901_0000` | 将 `x1`、`x4`–`x31` 存入 `0x0900_4B00` 栈帧，槽 2 写入 `0x80`（`MPIE = 1`） |
| 3. 定时服务与延迟切换登记 | `rt_hw_do_after_save_above` → `rt_rv32_system_irq_handler` → `timer_irq_handler` | 传参 `a0 = 0x8000_0007`，`a1 = 0x0800_1240`，`a2 = 0x0900_4B00` | `MIE = 0` | `sp` 运行于中断栈 `_sp` 之下；调度器调用 `rt_hw_context_switch_interrupt` 置 `flag = 1`、`from = &thread_A->sp`、`to = &thread_B->sp` | `SysTick_Reload(1,000,000)` 将 `MTIMECMP` 更新为 `2,000,000` 清除中断挂起；`rt_tick_increase()` 唤醒线程 B 并触发调度 |
| 4. 切回线程栈并替换指针 | `SW_handler` 第 107–128 行检测到 `flag == 1` | 先读 `mepc = 0x0800_1240` 写入线程 A 槽 0；切栈后加载线程 B 槽 0 更新 `mepc = 0x0800_26A4` | `MIE = 0` | `flag` 清零；`*from` 写入 `0x0900_4B00`；`sp` 从 `*to` 加载为 `0x0900_5F00` | 完成线程 A 控制块栈指针保存与线程 B 控制块栈指针加载 |
| 5. 现场恢复与 `mret` 返回 | `spurious_interrupt` 出口（`interrupt_gcc.S` 第 130–210 行） | `mepc = 0x0800_26A4` | `csrs mstatus, 0x1800` 与 `csrs mstatus, slot[2]` 构造 `MPP = 11, MPIE = 1`；`mret` 后 `MIE <- 1` | `sp` 恢复 `x1`、`x4`–`x31` 后加 `128` 回到 `0x0900_5F80` | 处理器从 `0x0800_26A4` 恢复执行线程 B，全局中断同步重新打开 |

该实例体现了 `interrupt_gcc.S` 中的两项设计特点：第一，中断服务例程全程在 DTCM 顶部的独立中断栈 `_sp` 上运行，使 512 字节小栈的 `main` 线程在发生中断嵌套或复杂 `rt_kprintf` 回调时不会溢出；第二，线程 A 的断点地址 `mepc` 直到确认需要切换（`rt_thread_switch_interrupt_flag == 1`）时才写入槽 0，常规无切换中断可直接跳过两次栈帧 `epc` 访存，缩短了节拍中断响应路径。

### 5.2 工程实例二：RV32 五级流水线配置下 CoreMark 编译、仿真与结果校验

本实例基于仓库顶层 `Makefile` 与 `vivado_a200t_matrix_report.md` 的统一 100 MHz 测试规范，对比展示 RV32 五级流水线（`XLEN=32`、`PIPELINE_STAGES=5`）在默认配置与性能配置下的 CoreMark 编译、Verilator 仿真执行与结果核验全流程。

#### 1. 构建与仿真执行命令

默认档（关闭位操作扩展、非对齐访存、LSU L0 Cache 与增强 BPU）与性能档（全部启用）分别通过以下命令自动完成 Verilator 模型编译、CoreMark 交叉编译、内存镜像拆分、探针地址提取与仿真运行：

```bash
# P5 默认档（100 MHz 统一仿真基准）
make coremark XLEN=32 PIPELINE_STAGES=5 PIPELINE_TARGET_CLK_MHZ=100 \
    ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 ENABLE_ZBC=0 \
    ENABLE_MISALIGNED_DATA=0 ENABLE_LSU_HOT_CACHE=0 \
    ENABLE_CSR_READ_PREDECODE=0 ENABLE_BPU_ENHANCED=0 ENABLE_BPU_TAGE=0 \
    BRANCH_STATS=1 DUMPWAVE=0

# P5 性能档（开启位操作扩展、64 项 1 路 LSU L0 Cache 与增强 BPU/TAGE）
make coremark XLEN=32 PIPELINE_STAGES=5 PIPELINE_TARGET_CLK_MHZ=100 \
    ENABLE_ZBA=1 ENABLE_ZBB=1 ENABLE_ZBS=1 ENABLE_ZBC=1 \
    ENABLE_MISALIGNED_DATA=1 ENABLE_LSU_HOT_CACHE=1 LSU_HOT_CACHE_DEPTH=64 LSU_HOT_CACHE_WAYS=1 \
    ENABLE_CSR_READ_PREDECODE=1 ENABLE_BPU_ENHANCED=1 ENABLE_BPU_TAGE=1 \
    BRANCH_STATS=1 DUMPWAVE=0
```

#### 2. 自动化构建与探针注入过程

命令执行期间，构建系统依次完成四个动作：

1. **仿真器构建（`alkaid_no_timeout`）**：复制 `tb_verilator` 至 `build/alkaid_tb/`，向 `tb_top.sv` 首行插入 `` `define DISABLE_TIMEOUT ``，以 `ENABLE_UART_SIM=1` 与对应硬件参数编译 Verilator 5 模型。
2. **基准交叉编译（`coremark.mk`）**：以 `riscv64-unknown-elf-gcc` 编译 6 个 CoreMark 源文件与 BSP 库，默认档采用 `-march=rv32im_zicsr -mabi=ilp32`，性能档自动切换为 `-march=rv32im_zba_zbb_zbc_zbs_zicsr -mabi=ilp32`，并叠加 `-O3 -funroll-loops -funroll-all-loops -fno-crossjumping` 等优化标志。
3. **镜像拆分与计时探针提取**：`split_memory.sh` 将 `build/coremark_tmp/main.verilog` 拆分为 `main_itcm.verilog` 与 `main_dtcm.verilog`；`awk` 解析 `objdump -d` 输出中 `<main>` 调用 `<start_time>` 与 `<stop_time>` 的指令 PC，拼装 `+coremark_start_pc=... +coremark_stop_pc=... +branch_stats_live` 传入仿真器。
4. **仿真输出与四组 CRC 核验**：仿真平台通过 UART0 虚拟接收模块实时输出基准日志。两档配置的关键实测结果对照如下表所示：

| 核验维度 | P5 默认档实测输出 | P5 性能档实测输出 | 变化幅度 / 核验结论 |
| --- | --- | --- | --- |
| 目标架构串 | `rv32im_zicsr` | `rv32im_zba_zbb_zbc_zbs_zicsr` | 性能档启用四类位操作指令集 |
| 迭代配置与内存位置 | `Iterations = 1`，`STATIC`，`CoreMark Size = 666` | `Iterations = 1`，`STATIC`，`CoreMark Size = 666` | 两组工作负载严格等价 |
| `Total ticks`（周期数） | `300,948` | `243,451` | 周期数减少 57,497（下降 19.11%） |
| `Total time (secs)` | `0.003008` | `0.002432` | 统一 100 MHz 换算 |
| `Iterations/Sec` | `332.446808` | `411.184210` | 吞吐率提升 23.68% |
| `Iterations/MHz` | `3.32446808` | `4.11184210` | 满足五级流水线性能对照门禁 |
| 分支预测准确率 | `92.3028%` | `92.5284%` | 增强 BPU/TAGE 提升 0.2256 个百分点 |
| 四组 CRC 校验 | `crclist=0xe714`、`crcmatrix=0x1fd7`、`crcstate=0x8e3a`、`crcfinal=0xe714` | `crclist=0xe714`、`crcmatrix=0x1fd7`、`crcstate=0x8e3a`、`crcfinal=0xe714` | 全部匹配 `known_id = 3` 参考值，零错误通过 |

上述实例表明，Alkaid 的软件构建系统、处理器微架构参数、周期计数 CSR 与 Verilator 仿真探针构成了自动化的软硬件协同验证链路，既能以四组 CRC 保障微架构优化与位操作扩展的指令执行正确性，也能在同一 100 MHz 基准下量化定位各硬件特性的性能收益。

### 5.3 工程实例三：Verilator、OpenOCD 与 GDB 协同调试及 QSPI Flash 烧录验证流程

本实例对应图 `sw_verif_flow.png` 中的通路四，演示在默认 32 位五级流水线配置（`ENABLE_JTAG_DM = 1`）下，依次完成 JTAG 调试子系统全自动回归、Verilator 与 OpenOCD/GDB 交互式断点调试以及经由 OpenOCD RPC 烧录外部 QSPI Flash 应用分区（偏移 `0x00E0_0000`）并冷启动验收的完整工程操作序列。

#### 1. JTAG 调试模块六组自动化回归（`T1` 至 `T6`）

```bash
# 编译 Vtb_jtag_dm 并按序运行 tap / abstract / sba / progbuf / step / flash 六组用例
make jtag_test JTAG_CASE=all
```

仿真器输出 `JTAG_DM_TEST_PASS (case=all)`，确认 TAP 器件码 `0x1e200a6d`、抽象指令、SBA 突发、程序缓存、单步调试以及 Micron MT25QL128ABA（JEDEC ID `0x0020BA18`）的 4-4-4 QPI 冷启动链路均通过校验。

#### 2. Verilator、OpenOCD 与 GDB 三端联合源码级调试

在分离终端中依次建立 `remote_bitbang` 仿真服务端、OpenOCD 协议网关与 GDB 调试客户端（或直接使用 `make jtag_openocd_gdb GDB_ELF=build/coremark_tmp/main.elf` 一键启动）：

```bash
# 终端 1：启动 Verilator RBB 仿真服务端（监听 127.0.0.1:9824，复位后保持暂停）
make jtag_sim JTAG_RBB_START_HALTED=1

# 终端 2：启动 OpenOCD 调试服务（连接 :9824，对外开放 GDB :3333 与 TCL RPC :6666）
make jtag_openocd

# 终端 3：启动 RISC-V GDB 并加载 ELF 符号表连接 :3333
make jtag_gdb GDB_ELF=build/coremark_tmp/main.elf
```

连接成功后，在 GDB 交互提示符中可执行如下典型调试命令，验证 SBA 内存加载、硬件/软件断点与寄存器读取：

```gdb
(gdb) load                         # 优先经 SBA (sysbus) 将代码与数据段载入 ITCM/DTCM/SRAM
(gdb) break main                   # 在 main 入口设置断点
(gdb) continue                     # 经 dmcontrol.resumereq 恢复处理器核运行直至命中断点
(gdb) info registers pc sp mstatus # 经抽象指令读取 dpc、x2 与 mstatus 核验运行现场
(gdb) x/4wx 0x08000000             # 经 SBA 回读 ITCM 入口前 4 条指令机器码
```

#### 3. 经由 OpenOCD Tcl RPC 在线烧录 QSPI Flash 并冷启动验收

保持终端 1 与终端 2 运行，在终端 3 调用统一烧录工具将应用程序打包为 `ALKB` 格式并写入 Flash 末 2 MiB 应用分区（`0x00E0_0000`）：

```bash
make jtag_flash_download FLASH_ELF=build/coremark_tmp/main.elf     FLASH_BACKEND=openocd-rpc FLASH_ADDR=0x00E00000 FLASH_VERIFY=1 FLASH_REBOOT=1
```

烧录工具先校验目标区间完全位于 `[0x00E0_0000, 0x0100_0000)` 之内，再经 `127.0.0.1:6666` 驱动 OpenOCD 调用 BootROM 尾部下载入口（`0x0001_0F80`）与 DTCM 邮箱（`0x0900_3F00`）分块完成扇区擦除、页编程与逐字节回读校验，最后触发 `ndmreset` 令处理器核从 BootROM（`0x0001_0000`）以 4-4-4 QPI 模式自动加载新镜像并跳转执行。
