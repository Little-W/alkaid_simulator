[返回 SoC 系统级总索引](00_soc_system_overview.md)

# 第 08 章 软件板级支持包（BSP）与底层驱动架构设计

## 1. 软件分层架构总览与源码目录组织

### 1.1 五层软件分层架构

Alkaid 处理器片上系统的底层软件板级支持包（Board Support Package，BSP）位于 `deps/software-level/bsp/` 目录下，承担硬件寄存器抽象、冷启动运行环境建立、异常与中断分发、片上外设驱动以及上层裸机程序与实时操作系统适配等职责。整个 BSP 软件栈按照自底向上的依赖关系划分为五个层次，各层职责边界清晰、单向依赖底层接口，其整体结构如下图所示。

![Alkaid 软件板级支持包（BSP）五层软件架构与模块映射](figures/sw_bsp_stack.png)

五个软件层次的职责划分如下所述：

1. **第一层（硬件寄存器与指令集抽象层）**：由 `encoding.h`、`csr_features.h`、`trap_code.h`、`sys_defs.h` 与 `gcc_defs.h` 共同构成。该层完成 RISC-V 标准控制状态寄存器（Control and Status Register，CSR）地址编码与位域掩码定义、内存映射输入输出（Memory-Mapped I/O，MMIO）外设基地址与寄存器结构体封装，以及 GCC 编译器内联属性、位域移位宏与内存屏障抽象。
2. **第二层（BSP 启动与中断异常处理层）**：由 `startup.S`、`trap_entry.S`、`int_handler.c`、`link.lds` 及构建脚本 `bsp.mk` 组成。该层负责上电冷复位后的汇编引导、全局指针与堆栈指针建立、数据段搬运与未初始化数据段清零、异常与中断上下文保存恢复、向量表查表分流以及片上存储空间的链接布局。
3. **第三层（外设驱动层）**：由 `lib/` 目录下的外设驱动源文件和 `include/` 目录下的对应头文件组成，涵盖 UART、SPI、I2C、GPIO、PWM 高级定时器、Pinmux 引脚复用、PLIC 平台级中断控制器以及 CLINT 核内本地中断控制器八个硬件模块，向上层提供统一的参数校验、寄存器读写与中断控制接口。
4. **第四层（标准输出与仿真控制层）**：由 `xprintf.c`、`sim_ctrl.c` 与 `utils.c` 及其头文件构成。该层通过函数指针机制将格式化标准输出重定向至硬件串口或仿真标准输出寄存器，并提供仿真结束通知、波形转储开关、处理器周期计数读取、微秒级忙等待以及 RV64 独立内存字符串基础函数。
5. **第五层（上层裸机应用与实时操作系统接口层）**：包含板级系统服务模块 `platform.c`（`SystemInit`、`get_cpu_freq`、`delay_1ms`）、位于 `c_src/` 目录下的裸机测试与应用代码，以及面向 RT-Thread 与 RT-Thread Nano 实时操作系统的构建脚本 `SConscript`、中断入口切换宏 `RTOS_RTTHREAD` 和链接段表符号支持。

### 1.2 源码目录与文件清单

`deps/software-level/bsp/` 目录共包含 35 个源码与配置文件，具体包括顶层启动与构建文件 5 个、`include/` 头文件 18 个以及 `lib/` 驱动实现文件 12 个。全部文件的归属层次与功能定位汇总如下表。

| 文件路径 | 所属软件层次 | 关键符号与功能说明 |
| --- | --- | --- |
| `startup.S` | 第 2 层（启动与中断层） | 定义 `.init` 段入口 `_start`，完成 `gp`/`sp` 初始化、`.data` 搬运、`.bss`/`.sram.bss` 清零、`mtvec` 配置及跳转 `main`/`entry` |
| `trap_entry.S` | 第 2 层（启动与中断层） | 定义 `.text.vector` 段 `vector_table[0..26]` 与总入口 `trap_entry`，负责 17 槽栈帧保护及 `cause3`/`7`/`11` 二次分流 |
| `link.lds` | 第 2 层（启动与中断层） | 声明 `itcm`/`dtcm`/`sram` 三个存储区域，定义全部输出段对齐规则、RT-Thread 符号表及边界导出符号 |
| `bsp.mk` | 第 2 层（启动与中断层） | 裸机交叉编译规则文件，集成 `make.conf` 架构选项、无标准库链接配置、镜像转换与 `split_memory.sh` 切分调用 |
| `SConscript` | 第 5 层（应用与 RTOS 层） | RT-Thread SCons 构建组件描述脚本，递归搜集 `.c`/`.S` 源码并注册 `Libraries` 编译组与头文件搜索路径 |
| `include/encoding.h` | 第 1 层（硬件寄存器层） | 由 `riscv-opcodes` 生成的标准 RISC-V CSR 编号、位域掩码（`MSTATUS_*`、`MIE_*`、`MIP_*`）与指令编码宏定义 |
| `include/csr_features.h` | 第 1 层（硬件寄存器层） | 定义 `rv_csr_t`、`CSR_*_Type` 位域联合体、7 个 `__RV_CSR_*` 原子操作宏、中断控制与 64 位计数器抗翻转读取接口 |
| `include/gcc_defs.h` | 第 1 层（硬件寄存器层） | 封装 `__IOM`/`__IM`/`__OM` 易失访问限定符、`__WEAK`、`__STATIC_FORCEINLINE`、`_VAL2FLD`/`_FLD2VAL` 与内存屏障 |
| `include/sys_defs.h` | 第 1 层（硬件寄存器层） | 定义系统时钟（100 MHz）、CLINT/PLIC/APB 外设基地址、外设寄存器结构体、`__RISCV_XLEN` 及 `printf` 到 `xprintf` 的重定向宏 |
| `include/trap_code.h` | 第 1 层（硬件寄存器层） | 定义 14 个 RV32 异常与中断 `mcause` 编码常量（`TRAP_MACH_SW`、`TRAP_MACH_TIMER`、`TRAP_MACH_EXT` 等） |
| `include/clint.h` | 第 3 层（外设驱动层） | 定义 `CLINT_Type` 寄存器映射与全套内联控制函数（`MSIP`/`MTIMECMP`/`MTIME` 读写、`SysTick_Config`/`SysTick_Reload`） |
| `include/plic.h` / `lib/plic.c` | 第 3 层（外设驱动层） | 定义硬件向量化 `PLIC_type`（11 路中断源）与使能、优先级配置、回调注册和 `plic_dispatch` 分发接口 |
| `include/int_handler.h` / `lib/int_handler.c` | 第 2 层（启动与中断层） | 声明 `IRQn_Type`、`PLIC_IRQn_Type` 枚举及 15 个带 `__attribute__((weak))` 属性的默认中断服务函数 |
| `include/uart.h` / `lib/uart.c` | 第 3 层（外设驱动层） | 封装 UART0/UART1 波特率初始化、帧格式配置、轮询收发、FIFO 清空与三类中断控制接口 |
| `include/spi.h` / `lib/spi.c` | 第 3 层（外设驱动层） | 封装 SPI0 标准单线与四线（Quad）命令地址设置、分频、空周期、事务启动与 FIFO 读写接口 |
| `include/i2c.h` / `lib/i2c.c` | 第 3 层（外设驱动层） | 封装 I2C0/I2C1 预分频、控制器使能、起停读写命令发送、传输状态查询与应答检测接口 |
| `include/gpio.h` / `lib/gpio.c` | 第 3 层（外设驱动层） | 封装 GPIO0/GPIO1 方向设置、输出读写翻转、引脚复用位配置与四类边沿/电平中断控制接口 |
| `include/pwm.h` / `lib/pwm.c` | 第 3 层（外设驱动层） | 封装 4 组高级定时器共 16 路 PWM 输出的时钟源选择、计数模式、预分频、通道阈值与比较动作配置接口 |
| `include/pinmux.h` / `lib/pinmux.c` | 第 3 层（外设驱动层） | 基于 `GPIO0.IOFCFG` 提供外设引脚复用位掩码与按模块切换的专用接口（PWM、UART1、I2C0/1、SPI0） |
| `include/xprintf.h` / `lib/xprintf.c` | 第 4 层（输出与仿真层） | 实现轻量化格式化输出引擎（支持 `%d`/`%u`/`%x`/`%b`/`%o`/`%s`/`%c`/`%f`）及基于 `xfunc_out` 的输出设备绑定 |
| `include/sim_ctrl.h` / `lib/sim_ctrl.c` | 第 4 层（输出与仿真层） | 映射 `0xE000_0000` 仿真控制窗口，提供仿真标准输出绑定、仿真终止触发与波形转储使能接口 |
| `include/utils.h` / `lib/utils.c` | 第 4 层（输出与仿真层） | 提供 `__NOP`/`__EBREAK`/`__ECALL` 内联指令、周期计数器读取、微秒级忙等待、中断控制及 RV64 内存字符串函数 |
| `include/platform.h` / `lib/platform.c` | 第 5 层（应用与 RTOS 层） | 聚合全部 BSP 头文件，实现 `SystemInit`、启动横幅打印、基于 CLINT 的主频测量 `get_cpu_freq` 及毫秒延时 `delay_1ms` |

### 1.3 编译器抽象与硬件寄存器访问规范

为了避免编译器优化消除必要的 MMIO 寄存器读写操作，`gcc_defs.h` 对结构体成员限定符进行了统一封装：只读寄存器成员使用 `__IM`（`volatile const`），只写寄存器成员使用 `__OM`（`volatile`），可读可写寄存器成员使用 `__IOM`（`volatile`）。同时，头文件提供 `_VAL2FLD(field, value)` 与 `_FLD2VAL(field, value)` 两个位域打包解包宏，以及基于空内联汇编内存破坏列表实现的编译器屏障 `__COMPILER_BARRIER()`，用于防止指令重排破坏外设配置时序。分支预测提示宏 `__USUALLY(exp)` 与 `__RARELY(exp)` 分别映射至 `__builtin_expect((exp), 1)` 与 `__builtin_expect((exp), 0)`，被广泛应用于各外设驱动的空指针防御检查路径中。

## 2. 冷启动汇编流程与运行时环境建立

Alkaid 处理器从硬件复位释放到进入用户 `main` 函数（或 RT-Thread `entry` 函数），依次经历 BootROM 阶段引导（外部 Flash 启动场景）、`startup.S` 汇编环境初始化与 `SystemInit` 板级串口初始化三个环节。完整的冷启动执行流与片上存储空间映射关系如下图所示。

![Alkaid 冷启动执行流程与链接脚本物理存储布局](figures/sw_boot_memory_map.png)

### 2.1 BootROM 引导衔接与复位入口

在支持片外 SPI NOR Flash 启动的配置下，位于 `deps/software-level/bootrom/` 的 BootROM 固件固定链接在 `0x0001_0000` 至 `0x0001_0FFF` 的 4 KB 只读存储器窗口内（`bootrom.lds`）。复位后程序从 `_bootrom_start` 启动，先将堆栈指针 `sp` 设置为 DTCM 低 16 KB 顶部地址 `0x0900_4000`，随后调用 `bootrom_main` 完成 `GPIO0.IOFCFG`（`0x8400_601C`）的 SPI0 引脚复用配置（掩码 `0x7FC0_0000`），通过标准 1-1-1 模式或 Micron 4-4-4 QPI 快速读取模式从外部 16 MB Flash 的统一应用分区偏移 `0x00E0_0000`（`SOC_FLASH_APP_OFFSET`，末 2 MB 空间）读取并校验 `ALKB` 镜像头，将各 `PT_LOAD` 段搬运至片上 ITCM、DTCM 或主 SRAM，最后执行 `fence`/`fence.i` 同步并跳转至 ITCM 起始处的 `_start` 入口。此外，`bootrom.lds` 在偏移 `0x0F80`（绝对地址 `0x0001_0F80`）处保留了固定段 `.download_entry`，其入口 `_bootrom_download_entry` 将 `sp` 设为 `0x0900_3F00`（位于 DTCM 邮箱区下方），供 JTAG 调试器直接跳转进入 Flash 烧录流程，执行完成后触发 `ebreak` 返回调试暂停态。在仿真环境直接初始化片上存储器（`INIT_ITCM` / `INIT_DTCM`）时，处理器直接进入 `startup.S` 的 `_start` 入口执行。

### 2.2 startup.S 汇编冷启动逐阶段执行机制

`deps/software-level/bsp/startup.S` 将入口函数 `_start` 放置在 `.init` 输入段中，配合链接脚本中的 `KEEP (*(SORT_NONE(.init)))` 规则确保其严格位于 ITCM 起始地址 `0x0800_0000`，避免被链接器的 `--gc-sections` 垃圾回收机制误删。`_start` 的完整执行序列分为六个阶段：

1. **全局指针 `gp` 与堆栈指针 `sp` 初始化**：
   - 汇编代码使用 `.option push` 与 `.option norelax` 临时关闭链接器松弛（Linker Relaxation）优化，随后执行 `la gp, __global_pointer$`，最后通过 `.option pop` 恢复优化选项。关闭松弛的原因在于：若允许链接器对 `la gp, __global_pointer$` 本身执行相对于 `gp` 的松弛替换，会生成 `addi gp, gp, 0` 的自引用无效指令，导致全局指针无法加载正确基址。
   - 执行 `la sp, _sp` 将堆栈指针初始化为 DTCM 最高边界地址 `0x0901_0000`（由 `link.lds` 导出为 `ORIGIN(dtcm) + LENGTH(dtcm)`）。
   - 若编译时定义了 `SIMULATION` 宏，则紧接着执行 `csrrwi x0, sstatus, 0x0`，清除仿真环境用来判别测试通过或失败的状态标志位（与 `utils.h` 中的 `set_test_pass()` 写入 `0x3`、`set_test_fail()` 写入 `0x1` 相对应）。
2. **已初始化数据段 `.data` 搬运**：
   - 将加载地址符号 `_data_lma`、运行起始地址符号 `_data` 以及运行结束地址符号 `_edata` 分别加载至 `a0`、`a1`、`a2`。
   - 先通过 `beq a0, a1, data_copy_end` 判定加载地址（LMA）与运行地址（VMA）是否重合；在当前 `link.lds` 采用 `>dtcm AT>dtcm` 直接加载模式下，LMA 与 VMA 相等，程序直接跳过搬运循环以节省启动周期。若两者不等且通过 `bgeu a1, a2, data_copy_end` 确认数据段长度非零，则在 `data_copy_loop` 中以 4 字节步长（`lw`/`sw` 配合 `addi +4`）逐字将数据搬运至 DTCM。
3. **双区域未初始化数据段 `.bss` 与 `.sram.bss` 清零**：
   - 第一轮清零面向 DTCM 中的标准未初始化数据段：将 `__bss_start` 与 `_end` 加载至 `a0`、`a1`，若 `a0 < a1`，则按 4 字节步长将 `zero` 寄存器循环写入 `[__bss_start, _end)` 区间。
   - 第二轮清零面向片上主 SRAM 中的大块未初始化数据段：将 `__sram_bss_start` 与 `_sram_bss_end` 加载至 `a0`、`a1`，按相同的 4 字节字清零循环将 `[__sram_bss_start, _sram_bss_end)` 全部归零，保证 C 语言静态变量与全局未初始化数组在进入主函数前处于确定的零值状态。
4. **异常与中断向量基址寄存器 `mtvec` 配置**：
   - 在裸机模式下，将 `trap_entry` 地址加载到 `a0` 并通过 `csrw mtvec, a0` 写入机器模式异常向量基址寄存器。由于 `trap_entry` 在 `trap_entry.S` 中声明了 `.align 2`（4 字节对齐），其最低两位为 `2'b00`，自动工作在 RISC-V 直接（Direct）陷入模式，所有异常与中断统一跳转至 `trap_entry`。
   - 当编译宏 `RTOS_RTTHREAD` 被启用时，代码改为将 RT-Thread 统一中断入口 `SW_handler` 写入 `mtvec`，将上下文切换与中断分发控制权交由实时操作系统内核接管。
5. **板级系统初始化 `SystemInit` 调用**：
   - 在非 `RTOS_RTTHREAD` 模式下，汇编代码通过 `call SystemInit` 调用 `lib/platform.c` 中的板级初始化函数。`SystemInit` 依次执行三步操作：以 115200 波特率初始化 `UART0`（`0x8400_4000`）；调用 `xprintf_uart_init()` 将 `xfunc_out` 回调函数绑定为 `uart_putchar`；在 `SDK_BANNER == 1`（`bsp.mk` 默认开启）时打印编译时间戳与系统时钟频率（`SYSTEM_CLOCK`，默认 100,000,000 Hz）。
6. **主函数跳转与结束循环等待**：
   - 执行 `li a0, 0` 与 `li a1, 0` 为主函数准备空的 `argc` 与 `argv` 参数。
   - 若启用 `RTOS_RTTHREAD`，则调用 `entry` 进入 RT-Thread 启动流程；否则调用 `main` 进入用户裸机程序。
   - 当 `main` 函数返回后，程序落入全局符号 `__alkaid_program_done` 所在的原位跳转循环（`j __alkaid_program_done`），避免程序计数器失控跳转至未定义指令区域。

### 2.3 CSR 特性位域封装与性能计数器读取机制

`include/csr_features.h` 为上层启动检查、中断控制与性能剖析提供了完整的 RISC-V CSR 结构化抽象，自动根据 `sys_defs.h` 中的 `__RISCV_XLEN`（32 位或 64 位）定义寄存器宽度类型 `rv_csr_t`（`uint32_t` 或 `uint64_t`）。

在寄存器特性解析方面，`csr_features.h` 提供了五个位域联合体，支持按位域（`.b`）或整字（`.d`）两种方式访问硬件状态：
- **`CSR_MISA_Type`**：解析处理器核支持的指令集扩展标志（`a` 原子、`b` 位操作、`c` 压缩、`d`/`f` 浮点、`i`/`e` 基础整数、`m` 乘除、`s`/`u` 特权级等）以及最高两位的机器位宽编码 `mxl`（RV32 位于第 30～31 位，RV64 位于第 62～63 位）。软件在启动后读取 `__RV_CSR_READ(CSR_MISA)` 即可动态识别硬件支持的指令集子集。
- **`CSR_MSTATUS_Type`**：封装全局中断使能 `mie`、陷入前中断使能镜像 `mpie`、先前特权级 `mpp`、浮点/扩展状态 `fs`/`xs` 与权限修改位 `mprv`。
- **`CSR_MTVEC_Type`**：划分低 2 位中断模式字段 `mode` 与高位向量基址字段 `addr`。
- **`CSR_MCAUSE_Type`**：封装低 12 位异常与中断编码 `exccode` 以及最高位陷入类型标志 `interrupt`（0 表示同步异常，1 表示异步中断）。
- **`CSR_MCOUNTINHIBIT_Type`**：通过 `cy`（第 0 位）与 `ir`（第 2 位）独立控制 `mcycle` 周期计数器与 `minstret` 退休指令计数器的启停，配合 `__enable_mcycle_counter()`、`__disable_mcycle_counter()`、`__enable_minstret_counter()`、`__disable_minstret_counter()` 与 `__enable_all_counter()`/`__disable_all_counter()` 实现低功耗计数门控。

在原子访问与 64 位计数读取方面，`csr_features.h` 通过内联汇编封装了 7 个基础宏（`__RV_CSR_SWAP`、`__RV_CSR_READ`、`__RV_CSR_WRITE`、`__RV_CSR_READ_SET`、`__RV_CSR_SET`、`__RV_CSR_READ_CLEAR`、`__RV_CSR_CLEAR`），并在输出约束中附加 `"memory"` 破坏说明以防止跨 CSR 访问的访存重排。针对 RV32 架构读取 64 位硬件计数器（`mcycle`、`minstret`、`time`）时可能发生的低 32 位向高 32 位进位撕裂问题，`__get_rv_cycle()`、`__get_rv_instret()` 与 `__get_rv_time()` 均采用“读高字 `high0` → 读低字 `low` → 再读高字 `high`”的双重采样校验算法：若检测到 `high0 != high`，则说明采样期间发生了低 32 位翻转，立即重读一次低字 `low` 并与最新的 `high` 拼接为完整 64 位数值；在 RV64 模式下则直接单次读取 64 位寄存器返回。

## 3. 链接脚本与物理存储空间布局

### 3.1 片上存储区域划分与硬件映射关系

`deps/software-level/bsp/link.lds` 规定目标架构为 `OUTPUT_ARCH("riscv")`、入口符号为 `ENTRY(_start)`，并在 `MEMORY` 块中声明了三块片上可读写/可执行存储区域。结合 `bootrom.lds`、`sys_defs.h` 与 `sim_ctrl.h` 中的硬件地址定义，Alkaid 软件视角下的全系统物理地址空间映射如下表所示。

| 逻辑区域名称 | 权限属性 | 起始物理地址 | 结束物理地址 | 链接/窗口容量 | 硬件实体与软件映射说明 |
| --- | --- | --- | --- | --- | --- |
| `rom`（BootROM） | `rx` | `0x0001_0000` | `0x0001_0FFF` | 4 KB | 片上只读引导存储器，含冷启动入口 `_bootrom_start` 与 `0x0001_0F80` 处 JTAG 烧录入口 |
| `CLINT` | MMIO（R/W） | `0x0200_0000` | `0x0200_FFFF` | 64 KB | 核内本地中断控制器，映射 `MSIP`（`+0x0`）、`MTIMECMP`（`+0x4000`）、`MTIME`（`+0xBFF8`） |
| `itcm` | `rxai!w` | `0x0800_0000` | `0x0801_FFFF` | 128 KB（`link.lds`） | 指令紧耦合存储器，存放 `.init`、主代码段 `.text`、`.itcm.rodata` 与构造析构指针表 |
| `dtcm` | `wxa!ri` | `0x0900_0000` | `0x0900_FFFF` | 64 KB（`link.lds`） | 数据紧耦合存储器，存放 `.data`、`.rodata`、短数据段、`.bss` 与向下生长的系统栈 `.stack` |
| `PLIC` | MMIO（R/W） | `0x0C00_0000` | `0x0C00_FFFF` | 64 KB | 平台级中断控制器，映射 11 路外部中断使能、优先级、向量表与硬件仲裁寄存器 |
| `sram` | `rwx` | `0x8000_0000` | `0x8003_FFFF` | 256 KB | 片上主 SRAM，存放 `*xprintf*.o` 代码、`.sram.*` 大容量数据、`.tohost`/`.fromhost` 与 16 KB `.heap` |
| APB 外设窗口 | MMIO（R/W） | `0x8400_0000` | `0x8400_7FFF`（桥接总窗口至 `0x840F_FFFF`） | 有效 32 KB（8 × 4 KB，硬件总窗口 1 MB） | 经 AXI 至 APB 桥接依次映射 PWM（`0x8400_0000`）、SPI0（`0x8400_1000`）、I2C0（`0x8400_2000`）、I2C1（`0x8400_3000`）、UART0（`0x8400_4000`）、UART1（`0x8400_5000`）、GPIO0（`0x8400_6000`，含 Pinmux `IOFCFG 0x8400_601C`）与 GPIO1（`0x8400_7000`） |
| `SIM_CTRL` | MMIO（W） | `0xE000_0000` | `0xE000_000F` | 16 B（有效 3 字） | 仿真环境专用控制寄存器，含仿真结束、标准输出字符打印与波形转储开关寄存器 |

工程配置中有一项重要的容量边界差异需要在构建与部署时加以关注：`link.lds` 为 `itcm` 与 `dtcm` 声明了 128 KB 与 64 KB 的上限空间（`_sp` 固定位于 `0x0901_0000`），而 `deps/tools/split_memory.py` 中 `MEMORY_REGIONS` 针对 Phase 1+ 硬件镜像切分配置的默认窗口容量为 ITCM 32 KB（`0x0800_0000` 起）、DTCM 16 KB（`0x0900_0000` 起）以及 SRAM 256 KB（`0x8000_0000` 起）。因此，在部署至 32 KB ITCM / 16 KB DTCM 的硬件实现时，软件代码与静态数据实际占用不得超出对应硬件物理容量，否则切分脚本将截断或忽略越界地址的初始化数据。

### 3.2 输出段布局、对齐约束与导出边界符号

`link.lds` 通过精细的输入段分流策略优化了指令紧耦合存储器的空间利用率：它将格式化打印库 `*xprintf*.o` 的代码段显式排除在 ITCM 的 `.text` 之外，转而归入片上主 SRAM 的 `.sram.text` 中，从而为对延迟敏感的中断处理程序和实时计算代码保留更多 ITCM 容量。各输出段的归属、对齐规则、包含内容及导出符号汇总如下表。

| 输出段名称 | VMA / LMA 区域 | 对齐约束 | 包含输入段与特殊规则 | 导出边界与功能符号 |
| --- | --- | --- | --- | --- |
| `.init` | `itcm` / `itcm` | 4 B | `KEEP(*(SORT_NONE(.init)))`，固定放置 `startup.S` 入口 | `_start` |
| `.text` | `itcm` / `itcm` | 8 B（表段） | `.itcm.text*`、`.text.unlikely*`、`.text.startup*`、除 `*xprintf*.o` 外的 `.text*`；包含 RT-Thread `UtestTcTab`、`FSymTab`、`VSymTab`、`.rti_fn*`、`RTMSymTab` | `__rt_utest_tc_tab_start/end`、`__fsymtab_start/end`、`__vsymtab_start/end`、`__rt_init_start/end`、`__rtmsymtab_start/end` |
| `.itcm.rodata` | `itcm` / `itcm` | 8 B | `.itcm.rodata*` | `__etext`、`_etext`、`etext` |
| `.preinit_array` ～ `.dtors` | `itcm` / `itcm` | 4 B / 8 B | C/C++ 全局构造函数与析构函数指针数组（按初始化优先级排序） | `__preinit_array_start/end`、`__init_array_start/end`、`__fini_array_start/end` |
| `.dalign` | `dtcm` / `dtcm` | 8 B | 空对齐占位段，标记 DTCM 数据区起点 | `_data` |
| `.data` | `dtcm` / `dtcm` | 8 B | `.rdata`、`.rodata*`、`.dtcm.data*`、`.data*`、`.sdata*`、`.srodata*` | `_data_lma = LOADADDR(.data)`、`__global_pointer$ = . + 0x800`、`_edata`、`edata` |
| `.bss (NOLOAD)` | `dtcm` | 8 B | `.dtcm.bss*`、`.sbss*`、`.bss*`、`COMMON` | `_fbss`、`__bss_start`、`_end`、`end` |
| `.stack (NOLOAD)` | `dtcm` | 16 B | 预留 `__stack_size`（默认 `4K`）栈空间，满足 RISC-V ABI 16 字节栈对齐要求 | `__stack_bottom`、`_sp = ORIGIN(dtcm) + LENGTH(dtcm)`、`__stack_top`、`__rt_rvstack` |
| `.sram.text` | `sram` / `sram` | 8 B | `.sram.text*` 以及从 ITCM 剥离的 `*xprintf*.o(.text .text.*)` | — |
| `.sram.rodata` | `sram` / `sram` | 8 B | `.sram.rodata*` | — |
| `.tohost (NOLOAD)` | `sram` | 64 B | `KEEP(*(.tohost*))`、`KEEP(*(.fromhost*))`，供仿真器 HTIF 轮询 | — |
| `.sram.data` | `sram` / `sram` | 8 B | `.sram.data*` | — |
| `.sram.bss (NOLOAD)` | `sram` | 8 B | `.sram.bss*` | `__sram_bss_start`、`_sram_bss_end` |
| `.heap (NOLOAD)` | `sram` | 8 B | 预留固定 `16K` 动态堆空间 | `_heap_start`、`_heap_end` |

上述布局中，`__global_pointer$` 定义在 `.data` 之后、`.sdata` 之前并向高地址偏移 `0x800`（2048 字节），使得 RISC-V 有符号 12 位立即数寻址范围 `[-2048, +2047]` 能够完整覆盖前后共 4 KB 的短数据与短只读数据区间，从而允许编译器以单条基于 `gp` 的加载存储指令访问高频小变量。

## 4. 异常与中断处理框架设计

Alkaid 裸机 BSP 的异常与中断处理框架由汇编入口 `trap_entry.S`、默认弱符号回调集合 `int_handler.c`、陷入编码头文件 `trap_code.h` 以及 CLINT/PLIC 驱动共同构成。其完整的上下文压栈布局、向量查表与三路分流流程如下图所示。

![Alkaid 异常与中断上下文保护、mcause 分流及 CLINT / PLIC 完整处理流程](figures/sw_trap_flow.png)

### 4.1 trap_entry.S 上下文保护栈帧布局

当同步异常或异步中断发生时，Alkaid 处理器核硬件自动将当前指令地址写入 `mepc`，将陷入原因写入 `mcause`，将 `mstatus.MIE` 备份至 `mstatus.MPIE` 后关闭全局中断使能 `MIE`，并跳转至 `mtvec` 指向的 `trap_entry`（位于 `.text.vector` 段，4 字节对齐）。

`trap_entry` 首先通过 `addi sp, sp, -32*17` 在当前栈上向下开辟 544 字节的栈帧，随后以 `sw` 指令将全部 16 个调用者保存（Caller-Saved）通用寄存器以及经 `x10` 中转读取的 `mepc` 依次存入栈帧低地址的 17 个 4 字节槽位（偏移 `0*4` 至 `16*4`）。被调用者保存（Callee-Saved）寄存器 `s0`～`s11`（`x8`～`x9`、`x18`～`x27`）依据 RISC-V 调用约定由后续进入的 C 语言处理函数自行保护，从而降低中断入口的访存延迟。栈帧的精确槽位映射如下表所示。

| 相对 `sp` 字节偏移 | 压栈寄存器（ABI 别名） | 寄存器角色与保护说明 |
| --- | --- | --- |
| `sp + 0*4`（`+0`） | `x1`（`ra`） | 返回地址寄存器，因随后执行 `jalr ra, 0(a1)` 而必须压栈保存 |
| `sp + 1*4` ～ `3*4`（`+4` ～ `+12`） | `x5`～`x7`（`t0`～`t2`） | 临时寄存器组 1，分流函数 `cause3`/`7`/`11_handler` 使用 `t0`/`t1` 读取并移位 `mcause` |
| `sp + 4*4` ～ `11*4`（`+16` ～ `+44`） | `x10`～`x17`（`a0`～`a7`） | 参数与返回值寄存器组，向量查表过程占用 `a0`/`a1` |
| `sp + 12*4` ～ `15*4`（`+48` ～ `+60`） | `x28`～`x31`（`t3`～`t6`） | 临时寄存器组 2，调用者保存 |
| `sp + 16*4`（`+64`） | `mepc`（经 `x10` 读写） | 异常或中断返回指令地址，支持中断嵌套或异常处理修改返回点 |
| `sp + 68` ～ `sp + 543` | 预留空白区（476 字节） | 由 `addi sp, sp, -32*17` 统一分配，退出时以 `addi sp, sp, 32*17` 对称回收 |

需要指出源码中的两项实现约束：第一，`trap_entry.S` 顶部固定定义了 `#define REGBYTES 4`、`#define STORE sw`、`#define LOAD lw`，压栈指令与向量表项 `.word` 均面向 RV32 4 字节宽度设计，若在 RV64 模式下使用该汇编入口，需按 8 字节宽度（`sd`/`ld` 与 `.dword`）同步适配；第二，栈帧分配量 `-32*17` 远大于实际保存的 17 个 4 字节槽位（68 字节），在评估系统栈（默认 4 KB）剩余容量时应计入每次陷入消耗 544 字节的栈空间开销。

### 4.2 vector_table 查表与 mcause 异常中断分流机制

完成上下文压栈后，`trap_entry` 执行四条查表指令实现异常与中断的统一分发：

```asm
csrr  a1, mcause        // 读取异常/中断原因寄存器
slli  a1, a1, 2         // RV32 下左移 2 位：自然移出 bit[31] 中断标志，同时将低位编码乘以 4
la    a0, vector_table  // 加载 27 项跳转向量表基地址
add   a1, a0, a1        // 计算目标表项字节地址
lw    a1, 0(a1)         // 取出处理函数指针
jalr  ra, 0(a1)         // 跳转执行对应处理函数
```

对应上图右侧的“路径 A（同步异常处理）”、“路径 B（CLINT 核内中断）”与“路径 C（PLIC 外部中断）”三路分流，在 RV32 架构下，`mcause` 的最高位 `bit[31]` 用于区分异步中断（`1`）与同步异常（`0`），低位为异常/中断编码。执行 `slli a1, a1, 2` 会将 `bit[31]` 移出寄存器范围，同时将低位编码直接转换为 4 字节表项偏移。因此，编码值相同但 `bit[31]` 相反的同步异常与异步中断（编码 3、7、11）会共用 `vector_table` 中的同一个槽位，并在对应的分流函数 `cause3_handler`、`cause7_handler`、`cause11_handler` 中重新读取 `mcause` 并右移 31 位（`srli t1, t0, 31`）完成二次分流。`vector_table[0..26]` 全部 27 个槽位及弱符号默认行为汇总如下表。

| 向量表索引 | `vector_table` 入口符号 | `Interrupt=0`（同步异常，`trap_code.h`） | `Interrupt=1`（异步中断，`trap_code.h`） | 默认实现与弱符号覆写说明 |
| --- | --- | --- | --- | --- |
| 0 | `instruction_addr_misaligned_handler` | 指令地址不对齐（`0x0000_0000`） | — | 弱符号，默认原位死循环 |
| 1 | `instruction_access_fault_handler` | 指令访问错误 | — | 弱符号，默认原位死循环 |
| 2 | `illegal_instruction_handler` | 非法指令（`0x0000_0002`） | — | 弱符号；`SIMULATION` 启用时先调用 `sim_ctrl_init` 与 `xputs` 输出提示后进入死循环 |
| 3 | `cause3_handler` | 断点异常（`0x0000_0003`）→ `ebreak_handler` | 机器软件中断（`0x8000_0003`）→ `machine_software_interrupt_handler`（RT-Thread 下跳 `SW_handler`） | 经 `srli t1, t0, 31` 二次分流；软件中断默认实现在 `int_handler.c` 中调用 `CLINT_ClearSWIRQ()` |
| 4 | `load_misaligned_handler` | 加载地址不对齐（`0x0000_0004`） | — | 弱符号，默认原位死循环 |
| 5 | `load_access_fault_handler` | 加载访问错误 | — | 弱符号，默认原位死循环 |
| 6 | `store_misaligned_handler` | 存储/AMO 地址不对齐（`0x0000_0006`） | — | 弱符号，默认原位死循环 |
| 7 | `cause7_handler` | 存储/AMO 访问错误 → `store_access_fault_handler` | 机器定时器中断（`0x8000_0007`）→ `machine_timer_interrupt_handler` | 经 `srli t1, t0, 31` 二次分流（源码第 136 行存在一条位于跳转之后的不可达冗余跳转指令） |
| 8 / 9 | `environment_call_from_u/s_mode_handler` | U/S 模式环境调用（`0x0000_0008` / `0x0000_0009`） | — | 弱符号，默认原位死循环 |
| 10 / 14 | `reserved_handler` | 保留编码 | — | 弱符号，默认原位死循环 |
| 11 | `cause11_handler` | M 模式环境调用（`0x0000_000B`）→ `ecall_handler` | 机器外部中断（`0x8000_000B`）→ `machine_external_interrupt_handler` | 经 `srli t1, t0, 31` 二次分流；用户覆写外部中断入口以调用 `plic_dispatch()` |
| 12 / 13 / 15 | `instruction/load/store_page_fault_handler` | 指令/加载/存储页错误 | — | 弱符号，默认原位死循环 |
| 16 ～ 19 | `timer0_event_handler` ～ `timer3_event_handler` | — | 预留直连定时器中断槽位 | 弱符号定义于 `int_handler.c`，默认打印调用日志 |
| 20 ～ 26 | `spi`、`i2c0/1`、`uart0/1`、`gpio0/1` 对应中断处理函数 | — | 预留直连外设中断槽位 | 弱符号定义于 `int_handler.c`，默认打印调用日志 |

处理函数通过 `ret` 返回 `trap_entry` 后，汇编代码先从 `16*4(sp)` 恢复 `mepc`，再按序恢复全部 16 个调用者保存通用寄存器，执行 `addi sp, sp, 32*17` 回收栈帧，最后以 `mret` 指令恢复 `mstatus.MIE` 并跳转回 `mepc` 继续执行原程序流。

### 4.3 CLINT 核内定时与软件中断处理流程

对应 `sw_trap_flow.png` 中的路径 B，CLINT（基地址 `0x0200_0000`）管理机器软件中断（`MachineSoftware_IRQn = 3`）与机器定时器中断（`MachineTimer_IRQn = 7`）。其寄存器结构体 `CLINT_Type` 包含三个有效寄存器：`MSIP`（偏移 `0x0000`，32 位，最低位触发/清除软中断）、`MTIMECMP`（偏移 `0x4000`，64 位比较寄存器）与 `MTIME`（偏移 `0xBFF8`，64 位自由运行计数器）。

- **软件中断流程**：软件调用 `CLINT_SetSWIRQ()` 将 `CLINT->MSIP` 第 0 位置 1，在 `mstatus.MIE` 与 `mie.MSIE` 均使能的条件下触发 `mcause = 0x8000_0003`。进入 `machine_software_interrupt_handler()` 后，函数首行即调用 `CLINT_ClearSWIRQ()` 将 `MSIP` 第 0 位清零，防止退出 `mret` 后立即重复陷入。
- **定时器中断流程**：初始化阶段调用 `SysTick_Config(ticks)`，依次清零 `MTIME`、将周期值写入 `MTIMECMP` 并调用 `__enable_timer_irq()` 置位 `mie.MTIE`。当硬件计数器满足 `MTIME >= MTIMECMP` 时产生 `mcause = 0x8000_0007`。用户覆写的 `machine_timer_interrupt_handler()` 需调用 `SysTick_Reload(ticks)` 更新下一次比较值以清除中断挂起；`SysTick_Reload` 内部通过 `reload_ticks > cur_ticks` 判断 64 位加法是否回绕溢出，若发生溢出则主动将 `MTIME` 归零并将 `MTIMECMP` 设为 `ticks`，保证长期运行的周期定时精度。

### 4.4 PLIC 外部中断硬件向量仲裁与分发流程

对应 `sw_trap_flow.png` 中的路径 C，与传统需要软件读写 `claim/complete` 寄存器以获取中断编号再由软件查表分发的标准 SiFive PLIC 不同，Alkaid SoC 实现了支持硬件向量表与上下文参数直接输出的定制 PLIC 控制器（基地址 `0x0C00_0000`，共支持 `PLIC_NUM_SOURCES = 11` 路外设中断源，编号 `0`～`10` 分别对应 `Timer0`～`Timer3`、`SPI`、`I2C0`、`I2C1`、`UART0`、`UART1`、`GPIO0`、`GPIO1`）。其硬件寄存器布局如下表所示。

| 偏移地址 | 寄存器字段（`PLIC_type`） | 位宽与数量 | 功能与访问机制说明 |
| --- | --- | --- | --- |
| `0x0000` | `int_en` | `uint32_t`（bit 0～10 有效） | 11 路外部中断源独立使能位图，`plic_enable_irq` / `plic_disable_irq` 按位操作 |
| `0x0100` | `mvec` | `uint32_t`（只读仲裁输出） | 硬件依据 `int_en` 与 `int_pri` 实时仲裁出的最高优先级待处理中断源对应的 ISR 函数地址（来自 `vectable[id]`） |
| `0x0104` | `marg` | `uint32_t`（只读仲裁输出） | 与 `mvec` 同步输出的该中断源上下文参数指针（来自 `objtable[id]`） |
| `0x1000` ～ `0x100A` | `int_pri[11]` | `uint8_t[11]` | 各外部中断源的 8 位优先级配置数组，通过 `plic_set_priority(irq_id, priority)` 写入 |
| `0x2000` ～ `0x202B` | `vectable[11]` | `uint32_t[11]` | 11 路外部中断回调函数地址表，由 `plic_set_handler` 写入 |
| `0x3000` ～ `0x302B` | `objtable[11]` | `uint32_t[11]` | 11 路外部中断回调参数指针表，由 `plic_set_handler` 同步写入 |

在 Alkaid 的硬件向量 PLIC 模型下，外部中断的“认领（Claim）— 执行 — 完成（Complete）”流程由硬件仲裁与外设源头清零协同完成：
1. **初始化与注册**：上电后调用 `plic_init()` 将全部 11 路中断源的回调重置为 `plic_default_handler`、优先级清零并关闭使能；随后针对目标外设依次调用 `plic_set_handler(irq_id, handler, arg)`、`plic_set_priority(irq_id, prio)` 与 `plic_enable_irq(irq_id)`，并开启处理器核的 `__enable_ext_irq()`（`mie.MEIE`）与 `__enable_irq()`（`mstatus.MIE`）。
2. **中断认领与分发**：外设拉高中断线后，PLIC 硬件比较所有已使能且挂起的中断源优先级，将最高优先级源的 `vectable[id]` 与 `objtable[id]` 锁存至 `mvec` 和 `marg`，并向处理器核拉高 `MEIP`。处理器进入 `machine_external_interrupt_handler()` 后调用 `plic_dispatch()`（在 RT-Thread 下通过 `rt_hw_interrupt_install(MachineExternal_IRQn, plic_dispatch_wrapper, ...)` 间接调用），`plic_dispatch()` 读取 `PLIC->mvec` 与 `PLIC->marg` 即可零软件查表开销地完成中断认领，若 `handler` 非空则直接执行 `handler(arg)`。
3. **中断源清零与完成**：由于 Alkaid PLIC 采用电平敏感仲裁且未设置独立的软件写回完成寄存器，外设 ISR 必须在 `handler(arg)` 返回前操作对应外设的状态或数据寄存器（例如读取 UART 的 `IIR`/`RBR`、读取 GPIO 的 `INTSTATUS`）以撤销外设中断请求电平；当硬件检测到外设中断线拉低后，自动撤除该源的挂起状态并重新仲裁剩余待处理中断，完成整个外部中断处理周期。

## 5. 外设驱动接口与寄存器编程模型

### 5.1 UART 串行通信驱动（uart.h / uart.c）

Alkaid 集成 `UART0`（`0x8400_4000`，使用芯片顶层专用引脚）与 `UART1`（`0x8400_5000`，经 `GPIO0[16:17]` 复用）两路兼容 16550 编程模型的通用异步收发器。`UART_TypeDef` 在相同偏移地址上通过联合体复用寄存器：`+0x00` 复用 `RBR`（读接收缓冲）、`THR`（写发送保持）与 `DLL`（除数锁存低字节，当 `LCR[7]=1` 时访问）；`+0x04` 复用 `IER`（中断使能）与 `DLM`（除数锁存高字节）；`+0x08` 复用 `IIR`（只读中断标识）与 `FCR`（只写 FIFO 控制）；`+0x0C`～`+0x1C` 依次为 `LCR`、`MCR`、`LSR`、`MSR`、`SCR`。

初始化函数 `uart_init(uart, baudrate)` 按公式 `uart_div = SYSTEM_CLOCK / baudrate - 1` 计算波特率分频值，先写入 `LCR = 0x80` 打开除数锁存访问位（DLAB），依次写入 `DLM` 与 `DLL`，随后写入 `FCR = 0xC6`（设置 14 字节接收触发等级并复位清空 TX/RX FIFO），最后写入 `LCR = 0x03` 关闭 DLAB 并配置为 8 位数据位、1 位停止位、无校验格式。发送函数 `uart_write()` 在常规硬件与 Verilator 仿真中轮询 `LSR[5]`（`0x20`，发送保持寄存器空）后再写入 `THR`；若定义了 `SIMULATION_SPIKE` 宏则改调外部 `htif_putc()`，若定义了 `SIMULATION_XLSPIKE` 宏则跳过 `LSR` 轮询直写 `THR`。

| 函数名称 | 参数列表 | 返回值 | 寄存器操作与功能说明 |
| --- | --- | --- | --- |
| `uart_init` | `UART_TypeDef *uart, uint32_t baudrate` | `0` / `-1` | 计算分频并配置 `LCR`/`DLM`/`DLL`/`FCR`，默认 8N1 格式 |
| `uart_config_stopbit` | `UART_TypeDef *uart, UART_STOP_BIT stopbit` | `0` / `-1` | 修改 `LCR[2]`，支持 `UART_STOP_BIT_1`（0）与 `UART_STOP_BIT_2`（1） |
| `uart_enable_paritybit` / `uart_disable_paritybit` | `UART_TypeDef *uart` | `0` / `-1` | 置位或清零 `LCR[3]`（奇偶校验使能位） |
| `uart_set_parity` | `UART_TypeDef *uart, UART_PARITY_BIT paritybit` | `0` / `-1` | 配置 `LCR[5:4]`，支持 `UART_ODD`/`EVEN`/`SPACE`/`MARK` |
| `uart_write` / `uart_read` | `UART_TypeDef *uart [, uint8_t val]` | `0`/`-1` 或 `uint8_t` | 轮询 `LSR[5]` 发送单字节 / 轮询 `LSR[0]` 接收单字节 |
| `uart_set_rx_th` | `UART_TypeDef *uart, uint8_t th` | `0` / `-1` | 写入 `FCR = (th << 6)`，阈值枚举覆盖 1 / 4 / 8 / 14 字节（`0`～`3`） |
| `uart_enable/disable_rx_th_int` | `UART_TypeDef *uart` | `0` / `-1` | 置位或清零 `IER[0]`（接收 FIFO 阈值中断） |
| `uart_enable/disable_tx_empt_int` | `UART_TypeDef *uart` | `0` / `-1` | 置位或清零 `IER[1]`（发送 FIFO 空中断） |
| `uart_enable/disable_rx_err_int` | `UART_TypeDef *uart` | `0` / `-1` | 置位或清零 `IER[2]`（接收线状态错误中断） |
| `uart_get_int_status` / `uart_get_status` | `UART_TypeDef *uart` | 寄存器值 / `-1` | 分别读取 `IIR` 中断标识寄存器与 `LSR` 线路状态寄存器 |
| `uart_clear_tx_fifo` / `uart_clear_rx_fifo` | `UART_TypeDef *uart` | `0` / `-1` | 分别置位 `FCR[2]` 与 `FCR[1]` 清空发送/接收 FIFO |

### 5.2 SPI 串行外设接口主机驱动（spi.h / spi.c）

`SPI0` 挂载于 `0x8400_1000`，支持 4 路片选（`SPI_CSN0`～`SPI_CSN3`）以及标准单线读/写（`SPI_CMD_RD = 0`、`SPI_CMD_WR = 1`）、四线 QPI 读/写（`SPI_CMD_QRD = 2`、`SPI_CMD_QWR = 3`）和软件复位（`SPI_CMD_SWRST = 4`）。`SPI_TypeDef` 依次映射 `STATUS`、`CLKDIV`、`SPICMD`、`SPIADR`、`SPILEN`、`SPIDUM`、`TXFIFO`、保留填充字 `Pad`、`RXFIFO`、`INTCFG` 与 `INTSTA`。

驱动的寄存器编程有两项关键细节：其一，`spi_setup_cmd_addr()` 会将 `cmd` 按 `cmd << (32 - cmdlen)` 左对齐至最高位后再写入 `SPICMD`，同时将 `cmdlen`（低 6 位）与 `addrlen`（第 8～13 位）打包写入 `SPILEN`；其二，`spi_set_datalen()` 以“读-改-写”方式将比特数 `datalen` 写入 `SPILEN[31:16]`，而 `spi_write_fifo()` 与 `spi_read_fifo()` 则按 32 比特向上取整计算字数 `num_words`，分别轮询 `STATUS[31:24] < 8`（TX FIFO 深度上限 8 字）与 `STATUS[23:16] != 0`（RX FIFO 非空）完成数据搬运。

| 函数名称 | 参数列表 | 返回值 | 寄存器操作与功能说明 |
| --- | --- | --- | --- |
| `spi_setup_cmd_addr` | `SPI_TypeDef *spi, uint32_t cmd, uint32_t cmdlen, uint32_t addr, uint32_t addrlen` | `0` / `-1` | 左对齐命令写 `SPICMD`，写 `SPIADR` 及 `SPILEN[13:0]` |
| `spi_setup_clk` | `SPI_TypeDef *spi, uint8_t clkdiv` | `0` / `-1` | 配置时钟分频寄存器 `CLKDIV` |
| `spi_setup_dummy` | `SPI_TypeDef *spi, uint16_t dummy_rd, uint16_t dummy_wr` | `0` / `-1` | 将写空周期与读空周期打包写入 `SPIDUM[31:16]` 与 `[15:0]` |
| `spi_set_datalen` | `SPI_TypeDef *spi, uint32_t datalen` | `0` / `-1` | 保留 `SPILEN[15:0]` 并将数据比特长度写入 `SPILEN[31:16]` |
| `spi_start_transaction` | `SPI_TypeDef *spi, uint32_t trans_type, uint32_t csnum` | `0` / `-1` | 写 `STATUS = (1 << (csnum + 8)) | (1 << trans_type)` 启动传输 |
| `spi_get_status` / `spi_get_int_status` | `SPI_TypeDef *spi` | 寄存器值 / `-1` | 读取 `STATUS`（含 FIFO 计数与忙状态）或 `INTSTA` 中断状态 |
| `spi_write_fifo` / `spi_read_fifo` | `SPI_TypeDef *spi, uint32_t *data, uint32_t datalen` | `0` / `-1` | 按 32 比特字数轮询 FIFO 水位并写入 `TXFIFO` 或读出 `RXFIFO` |
| `spi_enable_interrupt` / `spi_disable_interrupt` | `SPI_TypeDef *spi` | `0` / `-1` | 置位或清零 `INTCFG[31]` 总中断使能位 |
| `spi_set_tx_th` / `spi_set_rx_th` | `SPI_TypeDef *spi, uint8_t th` | `0` / `-1` | 限幅至 `31` 后分别写入 `INTCFG[4:0]` 与 `INTCFG[12:8]` |

### 5.3 I2C 内部集成电路总线驱动（i2c.h / i2c.c）

Alkaid 提供 `I2C0`（`0x8400_2000`）与 `I2C1`（`0x8400_3000`）两个主控制器，结构体 `I2C_TypeDef` 顺序映射 `PRE`（`+0x00`，时钟预分频）、`CTR`（`+0x04`，控制使能：`I2C_CTR_EN = 0x80`、`I2C_CTR_INTEN = 0x40`）、`RX`（`+0x08`，接收字节）、`STATUS`（`+0x0C`）、`TX`（`+0x10`，发送字节）与 `CMD`（`+0x14`，命令字：`I2C_START_WRITE = 0x90`、`I2C_STOP_WRITE = 0x50`、`I2C_START_READ = 0xA0`、`I2C_STOP_READ = 0x60`）。

在应答检测函数 `i2c_get_ack()` 中，驱动首先等待 `STATUS` 的传输进行中标志 `I2C_STATUS_TIP`（bit 1）由 0 变 1（确认硬件已启动当前字节移位），再等待 `TIP` 由 1 回到 0（确认移位结束），最后对低电平有效的应答位 `I2C_STATUS_RXACK`（bit 7）取反返回，返回 `1` 表示收到从设备 ACK，返回 `0` 表示 NACK。

| 函数名称 | 参数列表 | 返回值 | 寄存器操作与功能说明 |
| --- | --- | --- | --- |
| `i2c_setup` | `I2C_TypeDef *i2c, int prescaler, int enable` | `0` / `-1` | 依次写入 `PRE` 预分频值与 `CTR` 控制器/中断使能标志 |
| `i2c_send_data` / `i2c_send_command` | `I2C_TypeDef *i2c, int value` | `0` / `-1` | 写入 `TX` 发送数据或写入 `CMD` 触发起停读写传输 |
| `i2c_get_ack` | `I2C_TypeDef *i2c` | `1`（ACK）/ `0`（NACK）/ `-1` | 等待 `STATUS.TIP` 完成上升与下降沿后返回 `!(STATUS & RXACK)` |
| `i2c_get_status` / `i2c_get_data` | `I2C_TypeDef *i2c` | 寄存器值 / `-1` | 读取 `STATUS` 状态寄存器或 `RX` 接收数据寄存器 |
| `i2c_busy` | `I2C_TypeDef *i2c` | `1`（忙）/ `0`（闲）/ `-1` | 判别 `STATUS` 中 `I2C_STATUS_BUSY`（bit 6）总线忙标志 |

### 5.4 GPIO 通用输入输出驱动（gpio.h / gpio.c）

`GPIO0`（`0x8400_6000`）与 `GPIO1`（`0x8400_7000`）各提供 32 路通用引脚，其寄存器结构体 `GPIO_TypeDef` 包含 `PADDIR`（方向，1 为输出、0 为输入）、`PADIN`（输入采样）、`PADOUT`（输出锁存）、`INTEN`（中断使能）、`INTTYPE0`、`INTTYPE1`、`INTSTATUS`（中断状态，读取清零）与 `IOFCFG`（复用功能选择）。

`gpio_enable_interrupt()` 通过 `INTTYPE1` 与 `INTTYPE0` 两位的组合编码实现四种中断触发方式：`{INTTYPE1, INTTYPE0} = 2'b10` 为上升沿触发（`GPIO_INT_RISE`），`2'b11` 为下降沿触发（`GPIO_INT_FALL`），`2'b00` 为高电平触发（`GPIO_INT_HIGH`），`2'b01` 为低电平触发（`GPIO_INT_LOW`）。中断服务函数调用 `gpio_clear_interrupt()` 读取 `INTSTATUS` 寄存器，既可获取触发中断的引脚掩码，又可触发硬件读取清零机制撤销中断状态。

| 函数名称 | 参数列表 | 返回值 | 寄存器操作与功能说明 |
| --- | --- | --- | --- |
| `gpio_iof_config` | `GPIO_TypeDef *gpio, uint32_t mask` | `0` / `-1` | 按掩码置位 `IOFCFG`，将对应引脚切换至外设复用模式 |
| `gpio_enable_output` / `gpio_enable_input` | `GPIO_TypeDef *gpio, uint32_t mask` | `0` / `-1` | 按掩码置位或清零 `PADDIR`，配置输出或输入方向 |
| `gpio_write` / `gpio_toggle` | `GPIO_TypeDef *gpio, uint32_t mask [, uint32_t value]` | `0` / `-1` | 按 `value` 非零与否置高/拉低 `PADOUT`，或异或翻转输出电平 |
| `gpio_read` | `GPIO_TypeDef *gpio, uint32_t mask` | `PADIN & mask` / `-1` | 读取指定引脚掩码对应的外部输入电平 |
| `gpio_enable_interrupt` | `GPIO_TypeDef *gpio, uint32_t mask, GPIO_INT_TYPE type` | `0` / `-1` | 置位 `INTEN` 并按 4 种触发枚举编码写入 `INTTYPE0`/`INTTYPE1` |
| `gpio_disable_interrupt` / `gpio_clear_interrupt` | `GPIO_TypeDef *gpio [, uint32_t mask]` | `0`/`INTSTATUS`/`-1` | 清零 `INTEN` 掩码，或读出 `INTSTATUS` 以获取并清除中断标志 |

### 5.5 PWM 高级定时器驱动（pwm.h / pwm.c）

高级定时器基地址为 `PWM_BASE = 0x8400_0000`，内置 4 组独立定时器（`PWM_TIMER0`～`PWM_TIMER3`，组间步长 `0x40` 字节），每组包含 4 个独立比较通道（`PWM_TIMER_TH_CHANNEL0`～`3`，通道间步长 `0x04` 字节），合计输出 16 路 PWM 波形。每组定时器内部偏移包含：`+0x00` 命令寄存器（启动 `0x01`、停止 `0x02`、参数更新 `0x04`、计数器复位 `0x08`）、`+0x04` 配置寄存器（`PwmCounterConfig` 位域：输入源、计数触发模式 `ADV_TIMER_INMODE_*`、时钟源选择、锯齿/三角波模式 `ADV_TIMER_SAW`/`NOSAW`、8 位预分频）、`+0x08` 周期阈值寄存器、`+0x0C`～`+0x18` 四路通道阈值与动作寄存器（`PwmChannelThConfig`：16 位阈值与 3 位比较动作 `ADV_TIMER_OP_SET`～`RSTSET` 共 7 种）以及 `+0x2C` 当前计数值寄存器。基地址偏移 `+0x100` 与 `+0x104` 处分别设有全局事件输出配置寄存器 `REG_EVENT_CFG` 与 4 组定时器总使能寄存器 `REG_PWM_TIMER_EN`。

| 函数名称 | 参数列表 | 返回值 | 寄存器操作与功能说明 |
| --- | --- | --- | --- |
| `pwm_timer_en` / `pwm_timer_disable` | `PwmTimerNum nTimer` | `void` | 读-改-写 `REG_PWM_TIMER_EN`（`+0x104`）启停指定定时器时钟 |
| `pwm_timer_all_en` / `pwm_timer_all_disable` | `void` | `void` | 向 `REG_PWM_TIMER_EN` 写入 `0xF` 或 `0x0` 批量启停全部 4 组定时器 |
| `pwm_timer_conf` | `PwmTimerNum nTimer, inputSource, enableIn, FllOrRTC, IncThenDec, PreScaler` | `void` | 填充 `pwm_timer.timerConf` 联合体并写入 `+0x04` 配置寄存器 |
| `pwm_timer_cmd` / `pwm_timer_threshold_set` | `PwmTimerNum timer, CMD / value` | `void` | 内联函数：写入 `+0x00` 控制命令或 `+0x08` 周期上下限阈值 |
| `pwm_timer_channel_config` | `PwmTimerNum nTimer, PwmTimerThChannel channel, uint thCh, uint actCh` | `void` | 填充 `ch_ThConfig` 联合体并写入指定通道阈值与动作寄存器 |
| `pwm_timer_all_channel_config` | `PwmTimerNum nTimer, thCh0..3, actCh0..3` | `void` | 一次性配置单组定时器的全部 4 个 PWM 输出通道 |
| `pwm_timer_read_counter` / `pwm_timer_evt_reg_cfg` | `PwmTimerNum nTimer` / `unsigned int CMD` | `uint` / `void` | 内联函数：读取 `+0x2C` 实时计数值或配置 `+0x100` 事件输出 |

### 5.6 Pinmux 引脚复用管理驱动（pinmux.h / pinmux.c）

Alkaid SoC 不设独立的 Pinmux 外设模块，而是通过 `GPIO0` 的 `IOFCFG` 寄存器（地址 `0x8400_601C`）集中控制外设引脚复用：`IOFCFG` 某一位为 `0` 时对应引脚作为普通 GPIO0 使用，置 `1` 后则由硬件多路复用器自动切换至指定外设信号并交由外设控制方向。`pinmux.c` 持有指向 `GPIO0_BASE` 的静态常量指针，对外封装了通用掩码操作与五个按外设分组的专用切换接口。各引脚的复用映射及 API 汇总如下表。

| 引脚编号范围 | 复用外设与信号定义 | 预定义掩码宏 | 对应复用切换 API |
| --- | --- | --- | --- |
| `GPIO0[0:15]` | PWM 定时器通道 0～3 各 4 位输出（共 16 路） | `PINMUX_GPIO0_PWM_MASK`（及 `CH0`～`CH3` 分掩码） | `pinmux_select_pwm()` |
| `GPIO0[16:17]` | `UART1_RX`（16）、`UART1_TX`（17）；注：`UART0` 使用独立顶层引脚 | `PINMUX_GPIO0_UART1_MASK` | `pinmux_select_uart1()` |
| `GPIO0[18:19]` | `I2C0_SCL`（18）、`I2C0_SDA`（19）（双向开漏） | `PINMUX_GPIO0_I2C0_MASK` | `pinmux_select_i2c0()` |
| `GPIO0[20:21]` | `I2C1_SCL`（20）、`I2C1_SDA`（21）（双向开漏） | `PINMUX_GPIO0_I2C1_MASK` | `pinmux_select_i2c1()` |
| `GPIO0[22:30]` | `SPI0_SCK`（22）、`CSN0`～`CSN3`（23～26）、`DQ0`～`DQ3`（27～30） | `PINMUX_GPIO0_SPI0_MASK` | `pinmux_select_spi0()` |
| `GPIO0[31]` | 仅普通 GPIO0，无外设复用功能 | — | `pinmux_select_gpio0(mask)` / `pinmux_select_all_gpio0()` |

此外，`pinmux_select_gpio0_iof(mask)` 支持部分引脚的精细复用使能，`pinmux_get_gpio0_iof()` 用于回读当前 `GPIO0.IOFCFG` 原始配置值。

### 5.7 CLINT 与 PLIC 中断控制器驱动（clint.h / plic.h / plic.c）

CLINT 驱动以强制内联函数形式完全定义于 `clint.h` 中，消除中断关键路径上的函数调用开销；PLIC 驱动则通过 `plic.h`/`plic.c` 暴露 7 个管理与分发接口，覆盖 `PLIC_IRQn_Type` 定义的 0～10 号全部外部中断源。两者 API 规范汇总如下表。

| 模块 | 函数名称 | 参数列表 | 返回值 | 功能说明 |
| --- | --- | --- | --- | --- |
| CLINT | `CLINT_SetLoadValue` / `CLINT_GetLoadValue` | `uint64_t value` / `void` | `void` / `uint64_t` | 写入或读取 64 位 `CLINT->MTIME` 计数器 |
| CLINT | `CLINT_SetCompareValue` / `CLINT_GetCompareValue` | `uint64_t value` / `void` | `void` / `uint64_t` | 写入或读取 64 位 `CLINT->MTIMECMP` 比较寄存器 |
| CLINT | `CLINT_SetSWIRQ` / `CLINT_ClearSWIRQ` | `void` | `void` | 置位或清零 `CLINT->MSIP[0]` 触发/清除软件中断 |
| CLINT | `CLINT_GetMsipValue` / `CLINT_SetMsipValue` | `void` / `uint32_t msip` | `uint32_t` / `void` | 整字读取或写入 `CLINT->MSIP` 寄存器 |
| CLINT | `SysTick_Config` / `SysTick_Reload` | `uint64_t ticks` | `0UL` | 初始化周期系统节拍并使能 `MTIE`；中断内重装比较值（含 64 位溢出保护） |
| PLIC | `plic_init` | `void` | `void` | 遍历 0～10 号源：注册 `plic_default_handler`、优先级清零并关闭使能 |
| PLIC | `plic_enable_irq` / `plic_disable_irq` | `uint8_t irq_id` | `void` | 校验 `irq_id < 11` 后按位置位或清零 `PLIC->int_en` |
| PLIC | `plic_set_priority` | `uint8_t irq_id, uint8_t priority` | `void` | 写入 `PLIC->int_pri[irq_id]` 配置 8 位优先级 |
| PLIC | `plic_set_handler` | `uint8_t irq_id, void (*handler)(void *), void *arg` | `void` | 将回调地址与参数分别写入 `PLIC->vectable[irq_id]` 与 `objtable[irq_id]` |
| PLIC | `plic_dispatch` / `plic_default_handler` | `void` / `void *arg` | `void` | 读 `PLIC->mvec`/`marg` 并执行回调；默认回调输出未注册提示 |

### 5.8 标准输出、仿真控制、板级服务与运行工具

该组模块位于软件栈第四与第五层，为裸机程序与仿真验证提供控制台打印、仿真交互、时间基准与基础内存操作能力。

- **`xprintf` 格式化输出（`xprintf.h` / `xprintf.c`）**：`sys_defs.h` 通过 `#define printf xprintf` 将全局 `printf` 调用直接映射至轻量化实现 `xprintf`。底层依赖全局函数指针 `void (*xfunc_out)(unsigned char)`，通过宏 `xdev_out(func)` 绑定实际字符输出函数：`xprintf_uart_init()` 绑定至 `UART0` 的 `uart_putchar`，而 `sim_ctrl_init()` 则绑定至仿真标准输出寄存器。`xvprintf()` 支持左对齐、补零、最小宽度、`l`/`L` 长整型修饰、二进制/八进制/十进制/十六进制以及由 `HAS_FLOAT`（默认 `1`）启用的 `%f` / `%.nf` 浮点数打印。
- **`sim_ctrl` 仿真控制（`sim_ctrl.h` / `sim_ctrl.c`）**：直接操作高地址仿真外设窗口：`SIM_END_REG`（`0xE000_0000`）写 `1` 通知仿真器结束测试；`SIM_STDOUT_REG`（`0xE000_0004`）写入字符实现零波特率延迟的仿真控制台打印；`SIM_DUMP_REG`（`0xE000_0008`）写 `1`/`0` 动态开关波形转储。
- **`platform` 板级服务（`platform.h` / `platform.c`）**：除冷启动阶段调用的 `SystemInit()` 与 `SystemBannerPrint()` 外，还提供 `measure_cpu_freq(n)` 与 `get_cpu_freq()`（以 `CLINT_GetLoadValue()` 的 `n` 个节拍作为时间窗，同步差值采样 `CSR_MCYCLE` 并按 `SOC_TIMER_FREQ` 换算实际处理器主频，其中 `get_cpu_freq()` 先以 `n=1` 预热再以 `n=100` 正式测量），以及基于 `CSR_MCYCLE` 与 `SYSTEM_CLOCK` 实现的阻塞式毫秒延时 `delay_1ms(count)`。
- **`utils` 运行工具（`utils.h` / `utils.c`）**：封装 `__NOP()`、`__EBREAK()`、`__ECALL()` 及仿真测试结果宏 `set_test_pass()`/`set_test_fail()`；提供 `get_cycle_value()`（按 `__riscv_xlen` 读取 `cycle`/`cycleh`）、基于 `CPU_FREQ_MHZ` 的微秒级忙等待 `busy_wait(us)` 以及全局与定时中断控制函数 `global_irq_enable/disable()`、`mtime_irq_enable/disable()`。在 `__riscv_xlen == 64` 条件下，因 `bsp.mk` 不链接外部 `-lc` 标准库，`utils.c` 内置了完整的无外部依赖基础内存与字符串函数实现（`memcpy`、`memset`、`memmove`、`memcmp`、`strlen`、`strcmp`、`strncmp`、`strcpy`、`strncpy`、`strcat`），其中 `memset` 使用 `volatile unsigned char *` 指针避免编译器将其优化为自递归调用。

## 6. 构建系统与交叉编译流程

### 6.1 bsp.mk 与 make.conf 的交叉编译配置

Alkaid 裸机软件构建由顶层 `make.conf` 定义架构与工具链变量，由 `deps/software-level/bsp/bsp.mk` 组织源码收集、编译与链接流程。`bsp.mk` 强制要求外部传入 `SIM_ROOT_DIR` 并自动包含 `$(SIM_ROOT_DIR)/make.conf`，随后通过 `wildcard` 自动发现 `$(BSP_DIR)/*.S`、`$(BSP_DIR)/lib/*.c` 以及用户应用目录 `$(C_SRC_DIR)` 下的全部汇编与 C 源文件。

在目标架构与 ABI 参数生成方面，`make.conf` 根据硬件开关动态拼接交叉编译选项：
- **指令集架构选项 `-march=$(DEFAULT_RISCV_ARCH)`**：表达式为 `rv$(XLEN)im[a][c][_zba][_zbb][_zbc][_zbs]_zicsr`，依据 `XLEN`（`32` 或 `64`）与 `ENABLE_A`/`ENABLE_C`/`ENABLE_ZBA`/`ENABLE_ZBB`/`ENABLE_ZBC`/`ENABLE_ZBS` 自动同步软硬件指令集子集，默认强制附带 `_zicsr` 以支持 CSR 读写指令。
- **应用二进制接口选项 `-mabi=$(DEFAULT_RISCV_ABI)`**：当 `XLEN = 64` 时自动选用 `lp64`，当 `XLEN = 32` 时选用 `ilp32`。
- **代码模型选项 `-mcmodel=$(DEFAULT_RISCV_MCMODEL)`**：固定为 `medany`，采用 PC 相对寻址（`auipc` + 偏移），确保程序可同时覆盖低地址 `0x0800_0000`（ITCM/DTCM）与高地址 `0x8000_0000`（SRAM/APB）以及 `0xE000_0000`（仿真控制区）的完整地址空间。

为了在有限的片上存储中控制代码体积并避免标准库冲突，`bsp.mk` 施加了以下关键编译与链接标志：
- **编译标志 `CFLAGS`**：启用 `--sysroot=$(RISCV_SYSROOT)`、`-ffunction-sections -fdata-sections`（配合链接器按函数与数据粒度剔除未引用符号）、`-fno-builtin-printf -fno-builtin-malloc -fno-builtin-memset`（阻止编译器将 `printf`/`memset` 替换为内建符号，确保 `xprintf` 与 `utils.c` 实现生效）以及 `-DSDK_BANNER=1`。
- **链接标志 `LDFLAGS` 与库依赖 `LIBS`**：指定 `-nostartfiles -nostdlib -T $(BSP_DIR)/link.lds -Wl,--gc-sections`，完全接管启动代码与内存布局。当 `XLEN = 64` 时仅链接 `-lgcc`（配合 `utils.c` 内置内存字符串函数，规避部分 RV64 裸机工具链中 `newlib` 缺失或软浮点库冲突问题）；当 `XLEN = 32` 时链接 `-lc -lgcc`。

### 6.2 镜像格式转换与三区域十六进制切分流程

在链接生成 `$(BUILD_DIR)/main.elf` 后，`bsp.mk` 的目标规则自动串联四步后处理命令，产出适配仿真器加载与 FPGA 初始化的完整镜像集合：

1. **原始二进制生成**：执行 `$(OBJCOPY) -O binary main.elf main.bin`，用于外部 Flash 烧录或直接二进制加载。
2. **反汇编列表生成**：执行 `$(OBJDUMP) -d main.elf > main.dump`，保留指令地址、机器码与源码符号映射，便于仿真波形 PC 追踪与性能剖析。
3. **Verilog 十六进制镜像生成**：执行 `$(OBJCOPY) -O verilog main.elf main.verilog`，输出带 `@<hex_address>` 段落标记的字节流文本文件。
4. **片上三区域自动切分**：调用 `$(SIM_ROOT_DIR)/deps/tools/split_memory.sh main.verilog --force`，该脚本转发执行同目录下的 `split_memory.py`。Python 切分器解析 `.verilog`（或 Intel `.hex`）地址流，按 `MEMORY_REGIONS` 将字节数据分别归类至 `itcm`（`0x0800_0000` 起 32 KB）、`dtcm`（`0x0900_0000` 起 16 KB）与 `sram`（`0x8000_0000` 起 256 KB），并输出带相对偏移地址的 `main_itcm.verilog`、`main_dtcm.verilog`、`main_sram.verilog` 以及按小端 32 位字拼接的 `main_itcm.mem`、`main_dtcm.mem`、`main_sram.mem`，直接供 Verilator、VCS 仿真或 FPGA `$readmemh` 初始化使用。

### 6.3 RT-Thread SConscript 组件构建集成

当软件栈切换至 RT-Thread 或 RT-Thread Nano 实时操作系统时，构建系统通过 `deps/software-level/bsp/SConscript` 将整个 BSP 作为独立组件接入 SCons 构建树。脚本调用 `GetCurrentDir()` 获取当前路径后，利用 `os.walk` 递归搜集目录下全部 `.c` 与 `.S` 文件，将当前目录与 `include/` 目录加入 `CPPPATH`，并通过 `DefineGroup('Libraries', src, depend = [''], CPPPATH = CPPPATH)` 向 RT-Thread 主工程导出编译组。在 RT-Thread 的 `rtconfig.py` 中注入 `-DRTOS_RTTHREAD` 宏后，`startup.S` 自动将 `mtvec` 指向 `SW_handler` 并跳转至操作系统入口 `entry`，实现一套 BSP 源码在裸机与 RTOS 两种运行环境间的复用。

## 7. 典型工程实践实例

### 7.1 工程实例一：UART1 串口初始化与 PLIC 外部中断回调注册

本实例以 `UART1`（`0x8400_5000`，外设中断号 `UART1_IRQn = 8`）的接收中断回显应用为例，展示引脚复用配置、串口参数初始化、PLIC 回调注册、弱符号外部中断入口覆写以及中断响应期间的完整硬件寄存器交互流程。

```c
#include "platform.h"

typedef struct {
    UART_TypeDef *uart;
    volatile uint32_t rx_count;
    volatile uint8_t  last_byte;
} uart1_ctx_t;

static uart1_ctx_t g_uart1_ctx = {
    .uart = (UART_TypeDef *)UART1_BASE,
    .rx_count = 0,
    .last_byte = 0
};

/* 1. 覆写 int_handler.c 中的弱符号外部中断总入口，接入 PLIC 硬件向量分发 */
void machine_external_interrupt_handler(void)
{
    plic_dispatch();
}

/* 2. UART1 外部中断回调函数：由 PLIC->mvec / PLIC->marg 自动传入上下文指针 */
static void uart1_rx_isr(void *arg)
{
    uart1_ctx_t *ctx = (uart1_ctx_t *)arg;
    int32_t iir = uart_get_int_status(ctx->uart);

    /* 读取 RBR 清空接收 FIFO 中的数据，撤销 UART1 电平中断请求 */
    if ((iir & 0x01) == 0) {
        while ((uart_get_status(ctx->uart) & 0x01) != 0) {
            uint8_t ch = uart_read(ctx->uart);
            ctx->last_byte = ch;
            ctx->rx_count++;
            uart_write(ctx->uart, ch); /* 回显收到的字节 */
        }
    }
}

int main(void)
{
    /* 步骤 A：将 GPIO0[16:17] 复用为 UART1_RX / UART1_TX */
    pinmux_select_uart1();

    /* 步骤 B：初始化 UART1 为 115200 bps、8N1，设置 RX FIFO 触发阈值为 1 字节 */
    uart_init((UART_TypeDef *)UART1_BASE, 115200);
    uart_set_rx_th((UART_TypeDef *)UART1_BASE, UART_RX_FIFO_TH_1BYTE);

    /* 步骤 C：初始化 PLIC，为 UART1_IRQn(8) 注册回调、设置优先级 2 并使能 */
    plic_init();
    plic_set_handler(UART1_IRQn, uart1_rx_isr, &g_uart1_ctx);
    plic_set_priority(UART1_IRQn, 2);
    plic_enable_irq(UART1_IRQn);

    /* 步骤 D：使能 UART1 接收阈值中断与处理器核外部/全局中断 */
    uart_enable_rx_th_int((UART_TypeDef *)UART1_BASE);
    __enable_ext_irq();
    __enable_irq();

    printf("UART1 PLIC IRQ ready, base=0x%08x\r\n", (unsigned int)UART1_BASE);
    while (1) {
        __NOP();
    }
    return 0;
}
```

从初始化配置到外部串口收到 1 字节数据并完成中断返回，软件与硬件寄存器之间的逐步交互序列如下表所示。

| 执行阶段 | 触发代码或硬件事件 | 访问寄存器与物理地址 | 读写操作与数据值 | 硬件状态变化说明 |
| --- | --- | --- | --- | --- |
| 1. 引脚复用 | `pinmux_select_uart1()` | `GPIO0->IOFCFG`（`0x8400_601C`） | 读-改-写 `|= 0x0003_0000` | `GPIO0[16:17]` 切换至 `UART1_RX`/`TX` |
| 2. 串口波特率与 FIFO | `uart_init(UART1, 115200)` | `UART1->LCR/DLM/DLL/FCR`（`0x8400_5000`～`500C`） | `LCR=0x80`，`DLM=0x03`，`DLL=0x63`（div=867），`FCR=0xC6`，`LCR=0x03` | 100 MHz 时钟下配置为 115200 bps、8N1 格式 |
| 3. 接收阈值配置 | `uart_set_rx_th(UART1, 0)` | `UART1->FCR`（`0x8400_5008`） | 写 `0x0000_0000` | 接收 FIFO 到达 1 字节即置起接收中断 |
| 4. PLIC 回调与优先级 | `plic_set_handler` / `plic_set_priority` / `plic_enable_irq` | `PLIC->vectable[8]`（`0x0C00_2020`）、`objtable[8]`（`0x0C00_3020`）、`int_pri[8]`（`0x0C00_1008`）、`int_en`（`0x0C00_0000`） | 写 `uart1_rx_isr`、`&g_uart1_ctx`、`2`、`|= (1 << 8)` | PLIC 完成 8 号源向量表、参数、优先级与使能注册 |
| 5. 串口与核中断使能 | `uart_enable_rx_th_int` / `__enable_ext_irq` / `__enable_irq` | `UART1->IER`（`0x8400_5004`）、`CSR_MIE`、`CSR_MSTATUS` | `IER |= 0x1`、`MIE |= 0x800`、`MSTATUS |= 0x8` | 依次打开外设中断源、处理器核外部中断与机器模式全局中断三级使能 |
| 6. 外部数据到达陷入 | 外部输入 1 字节进入 RX FIFO | `CSR_MCAUSE`、`CSR_MEPC`、`sp` | 硬件锁存 `mcause=0x8000_000B`，跳转 `trap_entry`，`sp -= 544` | 压栈 16 个调用者保存寄存器与 `mepc`，经 `cause11_handler` 进外部中断入口 |
| 7. PLIC 硬件向量分发 | `plic_dispatch()` | `PLIC->mvec`（`0x0C00_0100`）、`PLIC->marg`（`0x0C00_0104`） | 读得 `uart1_rx_isr` 与 `&g_uart1_ctx` | 硬件仲裁直接给出最高优先级源的回调与参数，发起函数调用 |
| 8. 清除外设中断源与返回 | `uart1_rx_isr()` → `trap_entry` 出栈 | `UART1->IIR/LSR/RBR/THR`、`CSR_MEPC` | 读取 `IIR`/`LSR`/`RBR` 清空接收 FIFO，写 `THR` 回显；出栈恢复 `mepc` 与通用寄存器并 `mret` | 外设中断线拉低后 PLIC 自动撤销挂起，处理器恢复主循环 |

### 7.2 工程实例二：从冷复位到 main 函数执行的地址与内存段迁移追踪

本实例结合 `bootrom.lds`、`link.lds` 与 `startup.S`，以一个在 DTCM 含有 512 字节已初始化数据（含 `.rodata` 与 `.data`）、1024 字节未初始化 `.bss` 且在片上主 SRAM 含有 2048 字节 `.sram.bss` 的典型裸机程序为例，逐阶段追踪处理器程序计数器（PC）、关键架构寄存器与各片上内存段的状态演进。假设链接器为该工程分配的典型符号地址为：`_start = 0x0800_0000`、`trap_entry = 0x0800_0140`、`_data = _data_lma = 0x0900_0000`、`__global_pointer$ = 0x0900_0980`、`_edata = __bss_start = 0x0900_0200`、`_end = 0x0900_0600`、`_sp = 0x0901_0000`、`__sram_bss_start = 0x8000_1200`、`_sram_bss_end = 0x8000_1A00`。

| 阶段序号与名称 | 当前 PC 区间与执行指令 | 关键寄存器状态变化 | 内存段与外设状态变化 |
| --- | --- | --- | --- |
| 阶段 0：BootROM 引导（Flash 启动） | `0x0001_0000`（`_bootrom_start`）→ `bootrom_main` | `sp = 0x0900_4000` | 配置 `GPIO0.IOFCFG` 复用 SPI0，通过 SPI/QPI 将 Flash 镜像搬运至 ITCM（`0x0800_0000`）、DTCM（`0x0900_0000`）与 SRAM（`0x8000_0000`），随后跳转 `0x0800_0000` |
| 阶段 1：全局指针与栈指针建立 | `0x0800_0000`（`_start`）：`la gp, __global_pointer$`、`la sp, _sp` | `gp = 0x0900_0980`，`sp = 0x0901_0000`；仿真模式下 `sstatus = 0x0` | 建立短数据区 `±2 KB` 寻址基址与位于 DTCM 顶端的 4 KB 系统栈（`0x0900_F000`～`0x0901_0000`） |
| 阶段 2：`.data` 段搬运判定 | `0x0800_0014`：`la a0, _data_lma`、`la a1, _data`、`beq a0, a1, data_copy_end` | `a0 = 0x0900_0000`，`a1 = 0x0900_0000`，`a2 = 0x0900_0200` | 因 LMA 与 VMA 相等，跳过搬运循环；DTCM `[0x0900_0000, 0x0900_0200)` 保留已加载的常量与初始值 |
| 阶段 3：DTCM `.bss` 段清零 | `0x0800_0034`：`bss_clear_loop`（循环 256 次，每次步进 4 字节） | `a0` 从 `0x0900_0200` 递增至 `0x0900_0600`，`a1 = 0x0900_0600` | DTCM `[0x0900_0200, 0x0900_0600)` 全部 1024 字节清零 |
| 阶段 4：SRAM `.sram.bss` 段清零 | `0x0800_0050`：`sram_bss_clear_loop`（循环 512 次，每次步进 4 字节） | `a0` 从 `0x8000_1200` 递增至 `0x8000_1A00`，`a1 = 0x8000_1A00` | 片上主 SRAM `[0x8000_1200, 0x8000_1A00)` 全部 2048 字节清零；`.heap` 保留于 `[0x8000_1A00, 0x8000_5A00)` |
| 阶段 5：`mtvec` 中断基址配置 | `0x0800_006C`：`la a0, trap_entry`、`csrw mtvec, a0` | `mtvec = 0x0800_0140`（`mode = 2'b00` 直接模式） | 异常与中断总入口就绪，后续任意同步异常或使能中断均路由至 `trap_entry` |
| 阶段 6：`SystemInit` 板级初始化 | `call SystemInit` → `uart_init` → `xprintf_uart_init` → `SystemBannerPrint` | `sp` 在调用栈帧中短暂下移后恢复为 `0x0901_0000` | `UART0`（`0x8400_4000`）完成 115200 bps 初始化；DTCM 中全局函数指针 `xfunc_out` 指向 `uart_putchar`；执行位于 SRAM `.sram.text` 中的 `xprintf` 输出启动横幅 |
| 阶段 7：进入主函数与循环等待保护 | `li a0, 0; li a1, 0; call main` → `__alkaid_program_done` | `a0 = 0`，`a1 = 0`，`ra` 指向 `__alkaid_program_done` | 正式运行用户 `main()` 业务逻辑；若 `main()` 返回，PC 保持在 `__alkaid_program_done` 的原位跳转指令处 |
