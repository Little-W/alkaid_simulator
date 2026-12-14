# Alkaid 处理器片上系统总体设计与文档索引

## 1. 系统定位与总体架构

Alkaid 是一款基于 RISC-V 开放指令集架构设计的单时钟域处理器 SoC（System on Chip，片上系统），面向嵌入式控制、边缘计算以及 FPGA 原型验证与教学研究场景。系统在统一时钟 `clk` 与低电平有效异步复位 `rst_n`（经片上调试模块非调试复位信号门控为 `soc_rst_n = rst_n & ~dm_ndmreset`）下运行，将 Alkaid 处理器核、核内直连紧耦合存储器（ITCM 与 DTCM）、统一总线 SRAM、片上只读 BootROM、原生 AXI4（Advanced eXtensible Interface 4，高级可扩展接口第四版）总线互联子系统、符合 RISC-V Debug Spec v0.13.2 规范的 JTAG 片上调试子系统、中断控制系统以及 APB（Advanced Peripheral Bus，高级外设总线）外设子系统集成于单一顶层模块 `alkaid_soc_top`。

Alkaid 处理器核采用“轻度乱序单发射、有限乱序完成”的微架构设计。前端按程序顺序单发射指令，利用 2 位 `commit id` 标识在途指令，在数据冒险检查单元（HDU）的约束下允许长延迟执行单元与短延迟执行单元有限乱序完成；后端通过写回仲裁与过期写回过滤维持架构状态一致性。系统默认启用 JTAG 片上调试模块（`ENABLE_JTAG_DM = 1`）以及互联主端 1 级五通道乒乓缓冲（`AXI_PINGPONG_MASTER_STAGES = 1`），以在 150 MHz 综合目标下实现零吞吐回退的时序收敛；同时支持通过顶层参数独立启用核内 LSU L0 Cache、核外 ICache 与 DCache、增强分支预测器、外部 NPU（Neural Processing Unit，神经网络处理单元）异构扩展接口以及稀疏外部 DDR（Double Data Rate，双倍数据速率同步动态随机存取存储器）仿真目标，所有未启用功能均在综合阶段由 `generate` 条件完全隔离。

![Alkaid SoC 整体互联架构图](figures/soc_arch.png)

处理器核内部由前端取指与译码、派遣与冒险检测、通用寄存器堆与执行引擎、加载存储与总线接口四部分构成，其内部微架构如下图所示：

![Alkaid 处理器核内部微架构图](figures/core_arch.png)

## 2. 设计文档总索引

本设计文档目录按处理器数据通路、存储互联、片上调试与软件验证体系划分为 10 章（编号 00 至 09），各章节职责与对应关系如下表所示。

| 文档编号 | 文档链接 | 覆盖模块与主要内容 |
| --- | --- | --- |
| 00 | 本文件 | SoC 系统级架构、参数化配置、三级/四级/五级流水线划分、地址空间规划、JTAG 调试与 BootROM 启动、总线仲裁与中断连接、顶层端口规范 |
| 01 | [取指与分支预测单元设计](01_ifu_bpu.md) | 取指单元、PC（Program Counter，程序计数器）生成与更新机制、ITCM 直连路由器（`ifu_tcm_router`）、压缩指令拼接、基础分支预测器与增强分支预测器设计 |
| 02 | [译码、通用寄存器堆与数据冒险检查单元设计](02_idu_hdu.md) | 指令保留栈、译码器、译码级间寄存器（`idu_id_pipe`）、通用寄存器堆读写结构、数据冒险检查记分牌、二级 WAW 比较树与原子指令锁机制 |
| 03 | [派遣与地址生成单元设计](03_dispatch.md) | 派遣级控制、`commit id` 分配与回收、旁路数据选择、地址生成单元与访存地址预计算 |
| 04 | [执行与写回单元设计](04_exu_wbu.md) | 算术逻辑单元、分支判定单元、乘法与除法单元、执行旁路缓存（`exu_bypass_bank`）、控制状态寄存器通路及多源写回仲裁 |
| 05 | [加载存储单元设计](05_lsu.md) | 访存请求组织、DTCM 直连路由器（`lsu_dtcm_router`）与早期读解耦、字节选通与数据移位、跨边界访存处理、原子存储操作与 LSU L0 Cache |
| 06 | [高速缓存、存储与互联子系统设计](06_cache_memory_subsys.md) | 原生 AXI4 总线互联、6 位分组地址译码与 `DECERR` 响应、核外 ICache 与 DCache、五通道乒乓缓冲、ITCM/DTCM/SRAM 封装、NPU AXI 主机边界及 AXI 至 APB 桥接 |
| 07 | [片上调试与 BootROM 启动子系统设计](07_debug_jtag_bootrom.md) | JTAG DTM/DM v0.13.2、抽象指令与程序缓冲、系统总线访问（SBA）与 M1 仲裁器（`axi_m1_dbg_mux`）、片上只读 BootROM 及 QPI Flash 启动加载流程 |
| 08 | [软件 BSP 架构设计](08_software_bsp_architecture.md) | 裸机启动汇编与链接脚本、ITCM/DTCM/SRAM 内存区域布局、外设驱动抽象层、中断向量分发及片上下载邮箱协议 |
| 09 | [RT-Thread Nano 移植与验证基准测试](09_rtos_benchmarks_verif.md) | RT-Thread Nano 实时操作系统移植、上下文切换与系统节拍适配、回归验证框架及性能基准测试数据 |

## 3. 处理器核微架构与参数化流水线配置

### 3.1 指令集与架构位宽配置

Alkaid 支持 RV32（`XLEN = 32`，默认配置）与 RV64（`XLEN = 64`）两种整数架构位宽。系统总线数据宽度 `BUS_DATA_WIDTH` 与通用寄存器位宽 `REG_DATA_WIDTH` 均跟随 `XLEN`，物理地址宽度 `BUS_ADDR_WIDTH` 默认与 `XLEN` 一致（可通过 `ALKAID_ADDR_WIDTH` 显式覆盖）。复位后的取指起始地址由顶层输入信号 `boot_sel_i` 决定：当 `boot_sel_i = 1` 时从片上 BootROM 基地址 `0x0001_0000` 启动；当 `boot_sel_i = 0` 时从核内直连 ITCM 基地址 `0x0800_0000` 启动。

处理器默认实现基础整数指令集（RV32I 或 RV64I）、整数乘除法扩展（M）与控制状态寄存器指令扩展（Zicsr），其余扩展通过顶层参数独立开关：`ENABLE_A` 控制原子指令扩展（A），`ENABLE_C` 控制 16 位压缩指令扩展（C），`ENABLE_ZBA`、`ENABLE_ZBB`、`ENABLE_ZBS` 与 `ENABLE_ZBC` 分别控制地址生成、基础位操作、单比特位操作与无进位乘法指令集扩展，`ENABLE_MISALIGNED_DATA` 控制硬件跨边界数据访存支持。

### 3.2 关键微架构优化与 150 MHz 时序收敛结构

面向 150 MHz 综合目标，处理器核在前端、冒险检测、执行旁路、加载存储与片上调试边界部署了五项微架构电路优化，在不增加指令执行周期的前提下压缩了关键组合路径级数：

1. **译码级间混合寄存结构（`idu_id_pipe`）**：在五级流水线配置下，将冒险检查与地址计算相关的 22 位窄控制字段（`reg_waddr`、`reg1_raddr`、`reg2_raddr`、`reg_we`、`rs1_re`、`rs2_re`、`ex_info_bus`、`illegal_inst`）与 3 位译码组别编码 `DECINFO_GRP_BUS` 一并提升为直出触发器，消除输出端多路选择器延迟；其余宽载荷（立即数、完整译码总线、预测元数据等）保留共享双 Bank 乒乓结构，配合 1 位乒乓选择寄存器 `payload_bank_sel_q`，使停顿信号 `stall_flag_i` 驱动的直接时钟使能扇出收敛在 26 位规模。
2. **四槽记分牌与二级 WAW 比较树（`hdu`）**：数据冒险检查单元维护 4 个在途槽位，并在分配阶段预合并各槽位有效位与写后写阻塞属性（`fifo_waw_active_q`），通过 4 槽两级均衡比较树完成 WAW 检测（`commit_oh` 与 `rd_we` 分别在第二级与第三级合流）。同时，模块例化两张分布式 LUTRAM（`latest_owner_rs1` 与 `latest_owner_rs2`）记录每个通用寄存器最近分配的 `commit id`，支持双源操作数并行查询。
3. **执行级双 Bank 旁路缓存与复用分支比较（`exu_bypass_bank`）**：模块在执行级寄存最近完成的 ALU（双 Bank 乒乓 `alu_bank0`/`alu_bank1`）、LSU（单 Bank，低字节与高字节分离复位）与 MUL（单 Bank）结果，采用共享两级 6-LUT 预选数据通路（第一级 LUT5 并行完成原始操作数与双 Bank ALU 选择，LUT3 完成 LSU 与 MUL 选择），并将该预选输出直接复用于本地条件分支快速比较器（RV32 下采用 4 组并行字节比较加两级平衡归约）。
4. **DTCM 路由器与早期读解耦（`lsu_dtcm_router` 与 `dtcm_wrapper`）**：`lsu_dtcm_router` 位于执行单元与外部 M1 总线之间，内置 2 项移位队头 DTCM 读缓冲队列与 2 项写响应队列，使发射判据 `dtcm_r_can_issue` 与 `dtcm_w_can_issue` 退化为纯寄存器逻辑，切断 `S_AXI_RREADY`/`S_AXI_BREADY` 反向组合路径以及 `S_AXI_ARADDR -> M_AXI_AWVALID` 跨通道路径。同时，`dtcm_wrapper` 始终赋予处理器核直连读写绝对优先级（`dtcm_gnt_o = 1'b1`），提供同拍同字 RAW 字节旁路，并通过纯寄存器输出 `dtcm_axi_rd_busy_o` 在 AXI 后门读期间抑制派遣级提前读，将早期读控制逻辑与块 RAM 地址多路选择器完全解耦。
5. **片上调试暂停与程序缓冲接口**：处理器核顶层提供 `dbg_halt_req_i`、`dbg_resume_req_i`、`dbg_resethaltreq_i`、`dbg_halted_o` 与 `dbg_resume_ack_o` 五根调试运行控制信号，并开放处于暂停态时的通用寄存器读写端口（`dbg_gpr_*`）、控制状态寄存器读写端口（`dbg_csr_*`）以及 4 条 32 位指令的程序缓冲执行端口（`dbg_progbuf0_i` 至 `dbg_progbuf3_i`、`dbg_progbuf_run_i`、`dbg_progbuf_done_o`）。

### 3.3 参数化三级、四级与五级流水线切换机制

Alkaid 处理器核通过顶层参数 `PIPELINE_STAGES` 支持五级（默认）、四级与三级三种流水线配置。构建脚本 `make.conf` 同时为三种配置设定了差异化的目标时钟频率与逻辑资源预算（五级 200 MHz / 4100 LUT、四级 125 MHz / 3000 LUT、三级 75 MHz / 2500 LUT；SoC 全系统综合采用 150 MHz 收敛配置）。各配置共享取指、译码、数据冒险检查、派遣、执行与写回子模块，由综合期 `generate` 开关决定级间寄存器的保留或直通：

| 流水线配置 | 流水级划分 | 流水线寄存器边界 | 指令保留栈、冒险与分支处理差异 |
| --- | --- | --- | --- |
| 五级流水线（`PIPELINE_STAGES = 5`，默认） | 取指 → 译码 → 派遣 → 执行 → 写回 | 取指输出、译码输出（`idu_id_pipe`）、派遣输出（`dispatch_pipe`）与写回输出均例化寄存器级 | 指令保留栈深度为 3；启用完整 4 槽 `hdu`、`exu_bypass_bank` 本地前递与分支快速比较器、派遣级访存与分支地址预计算；在增强分支预测模式下采用寄存清除控制以隔离冲刷路径 |
| 四级流水线（`PIPELINE_STAGES = 4`） | 取指 → 译码与派遣 → 执行 → 写回 | 取消译码输出寄存器，将译码结果以组合逻辑直接连接至派遣级与 `hdu`；保留取指输出、派遣输出与写回输出寄存器 | 指令保留栈深度为 3；保留完整有限乱序完成与执行旁路能力；关闭 `exu_bypass_bank` 独立分支比较器并复用 ALU 比较标志以压缩面积，同时将分支误预测惩罚缩短 1 拍 |
| 三级流水线（`PIPELINE_STAGES = 3`） | 取指 → 译码、派遣与执行 → 写回 | 同时取消译码输出寄存器与派遣输出寄存器，仅保留取指边界寄存器与写回级紧凑暂存槽 | 指令保留栈缩减为深度为 1 的单项暂存器；关闭执行级本地旁路前递，启用紧凑记分牌与紧凑写回仲裁，并通过专用异常保持状态在异常控制状态寄存器更新完成前阻塞新指令进入 |

以一条条件分支误预测指令的冲刷恢复为例：在五级流水线配置下，指令于第 1 拍在 IFU 取指、第 2 拍在 IDU 译码并打入 `idu_id_pipe`、第 3 拍在 Dispatch 派遣并打入 `dispatch_pipe`、第 4 拍在 EXU 完成分支判决并拉高重定向信号，前端已取入的 3 条后续错误指令被冲刷；切换至四级流水线配置时，译码与派遣合并于第 2 拍完成，EXU 于第 3 拍即得出判决结果，误预测惩罚缩短 1 个时钟周期；切换至三级流水线配置时，译码、派遣与执行合并于第 2 拍完成，误预测惩罚进一步压缩，代价是组合关键路径变长而适用频率降至 75 MHz 级别。

### 3.4 系统级关键配置参数

下表汇总了 `alkaid_soc_top` 与 `config.svh` 中用于裁剪处理器微架构、存储层次、总线缓冲、片上调试与外设规模的主要参数及其在当前 `dev` 分支下的默认值。

| 参数名称 | 默认值 | 功能说明与适用配置 |
| --- | --- | --- |
| `ENABLE_RV64` | `0` | 选择 RV32（`0`）或 RV64（`1`）；启用外部 NPU 接口或仿真 DDR 时必须设为 `1` |
| `PIPELINE_STAGES` | `5` | 选择三级（`3`）、四级（`4`）或五级（`5`）流水线配置 |
| `ENABLE_A` / `ENABLE_C` | `0` / `0` | 分别启用原子指令扩展与 16 位压缩指令扩展 |
| `ENABLE_ZBA` / `ENABLE_ZBB` / `ENABLE_ZBS` / `ENABLE_ZBC` | `0` | 分别启用对应位操作与无进位乘法指令集扩展 |
| `ENABLE_MISALIGNED_DATA` | `0` | 启用硬件跨边界加载与存储拆分支持 |
| `ENABLE_CSR_READ_PREDECODE` | `0` | 启用或关闭控制状态寄存器读地址的预译码通路 |
| `ENABLE_LSU_HOT_CACHE` | `0` | 启用核内 LSU L0 Cache；深度由 `LSU_HOT_CACHE_DEPTH`（默认 `2`）、路数由 `LSU_HOT_CACHE_WAYS`（默认 `1`）控制 |
| `ENABLE_BPU_ENHANCED` / `ENABLE_BPU_TAGE` | `0` / `0` | 启用增强分支预测器（128 项 BTB、256 项 Gshare、深度 2 返回地址栈）及 4 表几何历史预测器（历史长度 4/8/12/16） |
| `ENABLE_ICACHE` | `0` | 在总线互联 M0 入口启用核外 ICache（默认 64 项、1 路、未完成深度 2、预取使能 `1`） |
| `ENABLE_DCACHE` | `0` | 在总线互联 M1 入口启用核外直写型 DCache（默认 64 项、2 路、未完成深度 2、预取使能 `0`） |
| `AXI_PINGPONG_MASTER_STAGES` / `AXI_PINGPONG_SLAVE_STAGES` | `1` / `0` | 分别配置互联主端与从端五通道乒乓缓冲的寄存深度（`0` 为直通，`1` 或 `2` 为对应深度的先进先出缓冲级）；主端默认 `1` 级用于 150 MHz 时序收敛 |
| `INIT_ITCM` / `INIT_DTCM` / `INIT_SRAM` | `0` / `0` / `0` | 分别控制 ITCM、DTCM 与统一总线 SRAM 是否在仿真或综合时加载初始化镜像（默认文件名 `main_itcm.mem`、`main_dtcm.mem`、`main_sram.mem`） |
| `DTCM_REGISTER_RDATA` | `0` | 控制 DTCM 读数据输出是否额外增加一级寄存器 |
| `ENABLE_JTAG_DM` | `1` | 使能符合 RISC-V Debug Spec v0.13.2 的 JTAG DTM/DM 模块与 `axi_m1_dbg_mux` 仲裁通路 |
| `ENABLE_NPU_AXI` | `0` | 启用外部 NPU DMA 主端边界（M2）与 NPU 控制从端（OM3），要求 64 位地址与数据总线 |
| `ENABLE_DDR_SIM` | `0` | 启用高物理地址窗口的稀疏外部 DDR 仿真目标（OM4，默认基地址 `0x0000_0010_0000_0000`，默认容量 2 GiB，默认 8 Bank、行宽 8192 B、时序参数 `tRCD=6`/`tCL=6`/`tRP=6`/`tCCD=2`） |
| `ENABLE_PERIP_*` | UART0 与 GPIO0 为 `1`，其余为 `0` | 独立控制高级定时器、SPI、I2C0、I2C1、UART0、UART1、GPIO0 与 GPIO1 共 8 个 APB 外设的生成开关 |

## 4. 地址空间规划与总线互联架构

### 4.1 物理地址空间规划

系统采用统一物理编址方案，将片上只读 BootROM、核内直连 ITCM/DTCM、统一总线 SRAM、中断控制器、APB 外设寄存器以及可选异构与外部存储目标划分至互不重叠的地址窗口。在当前 `dev` 分支（`643b9466`）下，各目标地址范围、容量与总线端口分配如下表所示。

| 目标模块 | 互联目标端口 | 基地址 | 地址范围 | 窗口容量 | 访问通路与说明 |
| --- | --- | --- | --- | --- | --- |
| DM（预留 AXI 窗口） | DM（`ENABLE_DM_AXI = 0`） | `0x0000_0000` | `0x0000_0000` – `0x0000_0FFF` | 4 KB | 标准 SoC 顶层已接入独立 `jtag_dm_top`，关闭 `ENABLE_DM_AXI`，M1 访问该窗口统一返回 `DECERR` |
| BootROM（`bootrom_axi_slave`） | BOOTROM | `0x0001_0000` | `0x0001_0000` – `0x0001_0FFF` | 4 KB（`BOOTROM_ADDR_WIDTH = 12`） | 1 拍同步只读 ROM；M0 与 M1 可读（`OKAY`），写操作接收完整突发至 `WLAST` 后返回 `SLVERR`（`2'b10`） |
| CLINT（核内本地中断控制器） | OM1 | `0x0200_0000` | `0x0200_0000` – `0x0200_FFFF` | 64 KB（`CLINT_ADDR_WIDTH = 16`） | M1 读写 `msip`（`+0x0000`）、`mtimecmp`（`+0x4000`）与 `mtime`（`+0xBFF8`）寄存器 |
| ITCM（`itcm_wrapper`） | 处理器核直连 + ITCM AXI 后门 | `0x0800_0000` | `0x0800_0000` – `0x0801_FFFF` | 128 KB（默认，`ITCM_ADDR_WIDTH = 17`） | 处理器核 IFU 经 `ifu_tcm_router` 单周期直连取指；M1 与 SBA 经 AXI 后门读写（写端口独占不阻塞取指，读端口 IFU 优先并配 2 位防饥饿计数器） |
| DTCM（`dtcm_wrapper`） | 处理器核直连 + DTCM AXI 后门 | `0x0900_0000` | `0x0900_0000` – `0x0900_FFFF` | 64 KB（默认，`DTCM_ADDR_WIDTH = 16`；竞赛平台 256 KB） | 处理器核 LSU 经 `lsu_dtcm_router` 单周期直连读写（绝对优先）；M1、SBA 与 M2 经 AXI 后门读写 |
| PLIC（平台级中断控制器） | OM2 | `0x0C00_0000` | `0x0C00_0000` – `0x0C00_FFFF` | 64 KB（`PLIC_ADDR_WIDTH = 16`） | M1 读写 11 路外设中断使能、优先级、向量表与应答寄存器 |
| 统一总线 SRAM（`gnrl_ram_pseudo_dual_axi`） | SRAM | `0x8000_0000` | `0x8000_0000` – `0x8003_FFFF` | 256 KB（默认，`SRAM_ADDR_WIDTH = 18`） | 伪双端口主存储器；M0 取指、M1 读写与 M2（启用 NPU 时）DMA 均可访问 |
| APB 外设窗口 | OM0 | `0x8400_0000`（竞赛平台为 `0x8020_0000`） | `0x8400_0000` – `0x840F_FFFF` | 1 MB（`APB_ADDR_WIDTH = 20`） | 经 `axi2apb` 桥接器访问 8 个 4 KB 外设槽位 |
| NPU 控制接口（可选） | OM3 | `0x9000_0000`（`NPU_BASE_ADDR`） | `0x9000_0000` – `0x90FF_FFFF` | 16 MB（默认，`NPU_ADDR_WIDTH = 24`） | 仅在 `ENABLE_NPU_AXI = 1` 且 RV64 配置下有效，由 M1 读写外部 NPU 控制寄存器 |
| 外部仿真 DDR（可选） | OM4 | `0x0000_0010_0000_0000`（`DDR_SIM_BASE_ADDR`） | 64 GiB 起默认 2 GiB | 2 GiB（默认，`DDR_SIM_SIZE_BYTES`） | 仅在 `ENABLE_DDR_SIM = 1` 且 64 位物理地址下有效，最大可扩展至 16 GiB |

### 4.2 APB 外设地址槽位与引脚复用

APB 外设子系统挂载于 `axi2apb` 桥接器之后，包含 8 个固定 4 KB 地址槽位。关闭某个外设参数时，`perip_top` 仍对该槽位返回确定的立即就绪响应（`PREADY = 1`、`PRDATA = 0`、`PSLVERR = 0`）并保持安全引脚电平，防止软件误访问未启用外设槽位而导致总线挂起。

| APB 槽位选择 | 相对偏移地址 | 外设名称 | 默认使能 | 引脚连接与复用说明 |
| --- | --- | --- | --- | --- |
| `PSEL[0]` | `0x00000` – `0x00FFF` | 高级定时器 | 否 | 接收可选低速时钟 `low_speed_clk_i`，输出 4 路事件；4 组共 16 路 PWM（Pulse Width Modulation，脉冲宽度调制）复用到 `GPIO0[0:15]` |
| `PSEL[1]` | `0x01000` – `0x01FFF` | SPI 主控制器 | 否 | 时钟、4 路片选与 4 路双向数据复用到 `GPIO0[22:30]`；BootROM 模式下用于 4-4-4 QPI 读取外部 NOR Flash |
| `PSEL[2]` | `0x02000` – `0x02FFF` | I2C0 | 否 | 时钟与数据开漏引脚复用到 `GPIO0[18:19]` |
| `PSEL[3]` | `0x03000` – `0x03FFF` | I2C1 | 否 | 时钟与数据开漏引脚复用到 `GPIO0[20:21]` |
| `PSEL[4]` | `0x04000` – `0x04FFF` | UART0 | 是 | 使用顶层独立专用收发引脚 `uart0_rxd_i` 与 `uart0_txd_o`，不经 GPIO 复用 |
| `PSEL[5]` | `0x05000` – `0x05FFF` | UART1 | 否 | 接收与发送分别复用到 `GPIO0[16]` 与 `GPIO0[17]` |
| `PSEL[6]` | `0x06000` – `0x06FFF` | GPIO0 | 是 | 32 位通用输入输出，其中位 `[0:30]` 支持上述外设功能复用，位 `[31]` 始终为普通通用引脚 |
| `PSEL[7]` | `0x07000` – `0x07FFF` | GPIO1 | 否 | 32 位独立通用输入输出，不参与专用外设复用 |

### 4.3 地址译码路由、DECERR 响应与外部 NPU 主机边界

系统内部总线互联模块 `axi_interconnect` 采用原生 AXI4 完整五通道接口（AW、W、B、AR、R），内部事务标识符位宽 `BUS_ID_WIDTH` 为 2 位，默认在主端入口插入 1 级五通道乒乓缓冲（`AXI_PINGPONG_MASTER_STAGES = 1`）。其地址译码、错误响应与异构边界机制如下：

1. **6 位分组平衡地址译码与路由实例**：为将 12 至 20 位地址前缀比较收敛至 2 级 6-LUT，`axi_interconnect` 将低 32 位地址按 6 位分组执行并行比较，并在 `C_AXI_ADDR_WIDTH > 32`（RV64）时同步校验高 32 位前缀。不同主端具备不同的合法访问集：M0（取指只读主端）仅路由至统一总线 SRAM 与 BootROM；M1（数据与系统读写主端）路由至全部 10 路从端；M2（NPU DMA 主端）仅路由至统一总线 SRAM 与 DTCM。
   - **实例 A（DTCM 核内直连与后门分流）**：当处理器核 LSU 执行访存地址 `0x0900_0040` 时，`lsu_dtcm_router` 首先比对高 16 位前缀 `0x0900`，命中 DTCM 窗口后直接驱动核内直连端口 `dtcm_re_o`/`dtcm_we_o`，单周期完成读返回且不进入 AXI 交叉开关；若 JTAG SBA 经 M1 访问同一地址 `0x0900_0040`，则由 `axi_interconnect` 命中 `is_m1_dtcm_r`/`is_m1_dtcm_w` 路由至 `dtcm_wrapper` 的 AXI 后门通道。
   - **实例 B（APB 外设写路由）**：当 M1 发起写地址 `0x8400_4000` 时，`axi_interconnect` 匹配 OM0 窗口（`0x8400_0000`–`0x840F_FFFF`），转发至 `axi2apb` 桥接器；桥接器按偏移 `0x04000` 选中 `PSEL[4]`（UART0 槽位），经历建立周期与访问周期两拍后返回 `OKAY`（`2'b00`）写响应。
   - **实例 C（未映射地址 `DECERR` 响应）**：当 M1 发起读地址 `0x2000_0000` 或访问已关闭的 DM 窗口 `0x0000_0000` 时，全部 10 路从端匹配标志均为低，`is_m1_decerr_r` 置高。互联内置的 `DECERR` 应答逻辑接收该笔事务并在不挂起总线的前提下返回 `M1_RRESP = 2'b11`（`DECERR`）与全零数据；对未映射地址的写事务同理，在接收完整突发至 `WLAST` 后返回 `M1_BRESP = 2'b11`（`DECERR`）。M0 访问 SRAM 与 BootROM 之外的地址同样触发 `is_m0_decerr_r` 并返回 `DECERR`。
2. **外部 NPU AXI 主机边界（`npu_axi_master_boundary`）**：当 `ENABLE_NPU_AXI = 1` 且 `ENABLE_RV64 = 1` 时，外部 NPU 携带 8 位事务 ID、64 位物理地址与 64 位数据的 DMA 请求首先进入 `npu_axi_master_boundary`。该边界模块内置与 `AXI_PINGPONG_MASTER_STAGES` 同深度的 8 位 ID 五通道 `axi_full_pingpong` 缓冲，将送入互联 M2 的内部 ID 固定置零（`M_AXI_ARID = 0`、`M_AXI_AWID = 0`），同时在边界寄存器 `read_id_q` 与 `write_id_q` 中锁存原始 8 位 ID 并在返回 `RID`/`BID` 时无损还原。为确保 M2 每次仅承载一笔在途写事务并防止后续写数据越过当前 `WLAST`，边界模块通过寄存标志 `write_admitted_q` 在写地址握手（`s_aw_fire`）时置位、在下游写响应握手（`m_b_capture`）时清零，门控上游 `AW` 准入而不引入额外组合反馈路径。该通路位于处理器核 DCache 外部，属于非一致性访存路径。

下图以直通模式（`AXI_PINGPONG_MASTER_STAGES = 0`）为例，展示了 M0 从统一总线 SRAM（`0x8000_0000`、`0x8000_0004`）连续取指、M1 经 AXI 后门读取 DTCM（`0x0900_0000`）、M1 经 `axi2apb` 向 UART0（`0x8400_4000`）写入寄存器，以及 M1 访问未映射地址 `0x2000_0000` 收到 `DECERR` 响应的典型总线时序；在默认 `AXI_PINGPONG_MASTER_STAGES = 1` 配置下，请求与响应通道各增加 1 拍乒乓寄存切片延迟，总线握手机制与响应语义保持不变。

![Alkaid SoC 总线访问时序图](figures/soc_bus_timing.png)

对照上述波形，四类总线事务的逐拍过程如下：T1 至 T2 拍 M0 经 `AR` 通道连续发起统一 SRAM 取指地址 `0x8000_0000` 与 `0x8000_0004`，T2 至 T3 拍在 `R` 通道背靠背返回指令 `Inst0` 与 `Inst1`；T3 拍 M1 经 `AR` 通道发起 DTCM 后门读地址 `0x0900_0000`，T4 拍返回 `OKAY` 与数据；T5 拍 M1 同步发起 UART0 写地址 `0x8400_4000` 与写数据，T6 至 T7 拍 `axi2apb` 驱动 `PSEL[4]` 在偏移 `0x04000` 处依次完成 `SETUP` 与 `ACCESS` 两拍访问，T8 拍向 M1 返回 `OKAY` 写响应；T10 拍 M1 发起未映射读地址 `0x2000_0000`，T11 拍互联矩阵直接返回 `DECERR`（`2'b11`）响应结束事务。

## 5. 片上调试与 BootROM 启动子系统

### 5.1 JTAG DTM/DM v0.13.2 与 M1 调试仲裁通路

当 `ENABLE_JTAG_DM = 1`（默认开启）时，SoC 顶层例化调试子系统封装 `jtag_dm_top` 与 2:1 AXI4-Full 仲裁多路器 `axi_m1_dbg_mux`：

- **调试传输模块（`jtag_dtm`）**：实现 IEEE 1149.1 JTAG TAP 状态机与 RISC-V Debug Spec v0.13.2 传输层，默认器件标识码为 `IDCODE_VALUE = 32'h1E20_0A6D`，指令寄存器位宽 5 位（支持 `IDCODE = 5'h01`、`DTMCS = 5'h10`、`DMI = 5'h11`、`BYPASS = 5'h1F`），DMI 地址位宽 `ABITS = 7`（移位链总宽 41 位）。模块采用系统时钟域多级触发器过采样 `jtag_tck_i`、`jtag_tms_i`、`jtag_tdi_i` 与 `jtag_trst_n_i`，无需跨时钟域异步 FIFO 或下降沿触发器。
- **调试模块（`jtag_dm`）**：实现 `dmcontrol`、`dmstatus`、`hartinfo` 等标准调试寄存器。其中 `ndmreset_o` 仅复位处理器核、片上存储、互联与外设（`soc_rst_n = rst_n & ~dm_ndmreset`），不复位调试模块本体，从而支持复位即暂停（`resethaltreq`）。模块支持三类调试手段：通过 Access Register（`cmdtype = 0`）抽象指令直接读写 32 个通用寄存器（`0x1000`–`0x101F`）与控制状态寄存器（`0x0000`–`0x0FFF`，含 `dcsr`/`dpc`/`dscratch0`/`dscratch1`）；通过 4 条指令的程序缓冲（`progbuf0`–`progbuf3` 加隐式 `ebreak`）在暂停态执行任意指令序列；通过系统总线访问（SBA）AXI4-Full 主端在不暂停处理器核的情况下直接读写全片存储与外设空间。
- **M1 处理器核与 SBA 仲裁流程（`axi_m1_dbg_mux`）**：模块将处理器核 M1 接至从端 `S0`、JTAG DM SBA 接至从端 `S1`，合路输出至 `axi_interconnect` 的 M1 入口。为避免 `jtag_dm` 逻辑拖慢处理器核访存关键路径，`S1` 侧在 AW、W、AR、B、R 五个通道均内置单拍寄存切片；内部维护 4 位在途写计数器 `s0_wr_cnt_q`、4 位在途读计数器 `s0_rd_cnt_q` 以及四状态机（`ARB_S0`、`ARB_DRAIN_S0`、`ARB_S1_WR`、`ARB_S1_RD`），并用单比特预译码寄存器 `s0_en_q` 与 `grant_s1_q` 驱动多路选择。
  - **仲裁数值实例**：假设第 T0 拍处理器核经 `S0` 发出 2 笔写事务尚未收到写响应（`s0_wr_cnt_q = 2`、`s0_rd_cnt_q = 0`），此时调试主机通过 SBA 发起 1 笔写 `0x8000_1000` 的请求。第 T1 拍请求被 `S1` 侧 AW/W 寄存切片锁存，`s1_req_wr` 拉高，仲裁器因 `s0_idle = 0` 从 `ARB_S0` 转入 `ARB_DRAIN_S0` 并拉低 `s0_en_q` 屏蔽处理器核新请求；第 T2 至 T3 拍处理器核的 2 笔在途写响应依次返回，`s0_wr_cnt_q` 递减至 `0`（`s0_idle = 1`）；第 T4 拍状态机切入 `ARB_S1_WR` 并置高 `grant_s1_q`，将锁存的 SBA 写事务送入交叉开关；在下游 `M_AXI_BVALID` 返回并被 `S1` 响应切片捕获（`s1_b_cap = 1`）后的下一拍，状态机立即切回 `ARB_S0` 恢复处理器核零周期直通访问。

### 5.2 BootROM 启动流程与外部 Flash 应用偏移

当 `boot_sel_i = 1` 时，处理器核复位后从 `0x0001_0000` 处的 4 KB 片上只读 BootROM（`bootrom_axi_slave`）取指启动。BootROM 固件完成以下引导与下载流程：

1. **GPIO 引脚复用与 SPI 控制器初始化**：向 `GPIO0_IOFCFG`（`0x8400_601C`）写入掩码 `0x7FC0_0000`，将 `GPIO0[22:30]` 复用至 APB SPI 主控制器（`0x8400_1000`），并配置分频器 `SPI_CLKDIV = 2`（使串行时钟半周期为 3 个系统时钟周期，确保两级 GPIO 输入同步器稳定采样）。
2. **下载邮箱检测**：检查位于 DTCM 固定地址 `0x0900_3F00` 的下载邮箱魔数 `DLMB`（`0x444C4D42`）；若调试器已写入有效魔数，则进入 JTAG Flash 下载服务循环，支持 4 KB 扇区擦除、页编程、校验、读取 JEDEC ID 与软重启五类命令。
3. **QPI 模式应用镜像加载**：正常启动时，BootROM 默认启用 4-4-4 QPI 快速读取模式（依次发送 `0x35` 进入 QPI、`0xEB` 配合 10 拍空周期执行四线快速读、读取完毕后发送 `0xF5` 退出 QPI；亦可通过编译宏 `BOOTROM_USE_QPI = 0` 回退至 1-1-1 标准 `0x03` 读取）。镜像读取起始地址由参数 `SOC_FLASH_APP_OFFSET` 指定，默认值为 **`0x00E0_0000`**（应用分区大小 `SOC_FLASH_APP_SIZE = 0x0020_0000`，即 2 MB，低端 14 MB 空间保留给板级 FPGA 比特流镜像）。BootROM 校验头部的 `ALKB`（`0x414C4B42`）魔数后，按镜像头指定的目标地址与长度将代码段与数据段搬运至片上 ITCM、DTCM 或统一总线 SRAM，最终跳转至应用入口地址执行。

## 6. 中断与异常处理体系

系统由 PLIC 与 CLINT 共同构成中断与异常处理体系。外设子系统输出的 11 路中断事件按固定位序拼接为中断向量 `irq_vec[10:0]`，从低到高依次为：`irq_vec[3:0]` 对应高级定时器 4 路事件、`irq_vec[4]` 对应 SPI 事件、`irq_vec[5]` 对应 I2C0 中断、`irq_vec[6]` 对应 I2C1 中断、`irq_vec[7]` 对应 UART0 事件、`irq_vec[8]` 对应 UART1 事件、`irq_vec[9]` 对应 GPIO0 中断、`irq_vec[10]` 对应 GPIO1 中断。当任意外设关闭时，其对应中断位固定置零。

PLIC 接收全部 11 路外设中断向量，依据软件通过 OM2 配置的优先级与阈值产生单一外部中断请求信号送入 CLINT；同时 `irq_vec[7:0]` 送入处理器核的中断输入端口。CLINT 除通过 OM1 提供软件中断与定时中断寄存器访问外，还通过核内直连控制接口与处理器核交换指令提交信息、同步异常标志（非法指令、环境调用、断点、跨边界取指与访存异常）、异常返回指令标志以及控制状态寄存器读写通路，在触发异常或中断时向取指单元输出目标入口地址并驱动流水线冲刷。

以五级流水线配置下 UART0 外设触发机器模式外部中断（对应 `irq_vec[7]`，假设全局中断使能 `mstatus.MIE` 与外部中断使能 `mie.MEIE` 均已置位，`mtvec` 指向 `0x8000_0040`）为例，下图展示了外设中断经 PLIC 仲裁送入 CLINT、处理器核屏蔽当拍提交并最终通过 `int_jump_o` 切换取指至中断服务程序的完整系统级协同过程。

![Alkaid SoC 外设中断仲裁与跳转时序图](figures/soc_irq_apb_timing.png)

结合波形图，各阶段逐拍协同行为如下：

1. **APB 两拍外设访问（T1 至 T2）**：T1 拍 `axi2apb` 进入 `SETUP` 阶段拉高 `PSEL[4]` 并保持 `PENABLE = 0`；T2 拍进入 `ACCESS` 阶段拉高 `PENABLE = 1` 并等待外设返回 `PREADY = 1`，完成对 UART0 寄存器的读写配置。
2. **外设请求与 PLIC 优先级仲裁（T3 至 T4）**：T3 拍 UART0 触发中断使 `irq_vec[7]` 拉高；PLIC 将所有使能且挂起的外设中断源进行优先级仲裁并与阈值比较，于 T4 拍拉高送往 CLINT 的外部中断请求信号 `clint_ext_int_req`。
3. **中断捕获、屏蔽提交与冲刷（T5）**：CLINT 在空闲态采样到有效外部中断后，于 T5 拍拉高 `int_assert_o` 并记录被中断指令的下一顺序地址。处理器核收到 `int_assert_o` 后立即拉低提交使能 `core_commit_en` 以屏蔽当拍提交与新指令发射，同时驱动 `CU_FLUSH` 冲刷流水线。
4. **特权寄存器上下文保存（T6 至 T8）**：T6 至 T8 拍 CLINT 状态机通过 `clint_we_o` 依次经 `MEPC`、`MSTATUS` 与 `MCAUSE` 三拍完成控制状态寄存器写入（保存返回地址至 `mepc`、保存中断使能位并关闭全局中断至 `mstatus`、写入机器模式外部中断原因码至 `mcause`），同时在 `int_addr_o` 上保持中断向量入口地址 `0x8000_0040`。
5. **中断跳转与入口取指恢复（T9 至 T11）**：T9 拍 CLINT 写完 `mcause` 后返回空闲态并拉高单拍跳转脉冲 `int_jump_o`；T10 拍取指单元以最高优先级将 `pc_o` 更新至 `0x8000_0040`（波形低 16 位显示 `0x0040`）并恢复提交使能；T11 拍存储器经 `M0_RDATA` 返回中断服务程序首条指令 `ISR0`。

## 7. 顶层接口与端口规范

按照接口协议属性，本节将 `alkaid_soc_top` 顶层端口拆分为系统控制、调试与板级外设引脚，标准 AXI4 外部 NPU DMA 从端接收接口，以及标准 AXI4 外部 NPU 控制主端输出接口三张表格，另将片上内部非标准扩展接口单独列出说明。所有握手信号中 `VALID` 与 `READY` 均按方向分行描述。

### 7.1 系统时钟、复位、启动选择、JTAG 与板级外设端口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 系统主时钟，驱动处理器核、调试模块、互联、片上存储与外设桥 | 上升沿有效 | 无暂停状态；时钟停止时全系统状态保持 |
| `rst_n` | 模块输入 | 1 | 系统全局上电异步复位 | 低电平有效 | 置低时清空所有在途总线事务、调试模块、流水线寄存器与控制状态 |
| `boot_sel_i` | 模块输入 | 1 | 启动源选择引脚：`1` 从 BootROM（`0x0001_0000`）启动，`0` 从 ITCM（`0x0800_0000`）启动 | 在复位释放时采样有效 | 复位期间决定取指单元初始 PC 装载值 |
| `low_speed_clk_i` | 模块输入 | 1 | 外设高级定时器的可选低速参考时钟 | 上升沿有效 | `ENABLE_PERIP_TIMER = 0` 时未连接有效逻辑；复位期间不影响主时钟域复位状态 |
| `jtag_tck_i` | 模块输入 | 1 | JTAG 测试时钟输入 | 经系统时钟域多级触发器过采样 | `ENABLE_JTAG_DM = 0` 时忽略输入；系统频率须高于 JTAG 时钟频率以保证采样稳定 |
| `jtag_tms_i` | 模块输入 | 1 | JTAG 测试模式选择输入 | 随 `jtag_tck_i` 上升沿采样 | `ENABLE_JTAG_DM = 0` 时忽略输入；外部建议默认上拉 |
| `jtag_tdi_i` | 模块输入 | 1 | JTAG 串行测试数据输入 | 随 `jtag_tck_i` 上升沿采样 | `ENABLE_JTAG_DM = 0` 时忽略输入 |
| `jtag_tdo_o` | 模块输出 | 1 | JTAG 串行测试数据输出 | 持续驱动 | `ENABLE_JTAG_DM = 0` 或复位后固定输出 `1'b0` |
| `jtag_trst_n_i` | 模块输入 | 1 | JTAG TAP 复位输入 | 低电平有效，经系统时钟域同步 | 置低时将 JTAG TAP 状态机复位至 `TEST_LOGIC_RESET`；`ENABLE_JTAG_DM = 0` 时忽略 |
| `uart0_rxd_i` | 模块输入 | 1 | UART0 专用串行数据接收引脚 | 异步串行帧起始位低电平有效 | `ENABLE_PERIP_UART0 = 0` 时忽略输入；复位后接收逻辑清空 |
| `uart0_txd_o` | 模块输出 | 1 | UART0 专用串行数据发送引脚 | 持续驱动 | `ENABLE_PERIP_UART0 = 0` 或复位后维持空闲高电平 `1'b1` |
| `gpio0_in_i` | 模块输入 | 32 | GPIO0 外部引脚电平输入（含复用外设输入） | 经内部两级同步器采样后有效 | `ENABLE_PERIP_GPIO0 = 0` 时直通至同步信号但不产生中断 |
| `gpio0_out_o` | 模块输出 | 32 | GPIO0 外部引脚输出数据（软件控制或外设复用输出） | 对应引脚配置为输出方向时驱动外部 | 复位后软件输出寄存器清零；外设关闭时对应复用输出保持安全空闲电平 |
| `gpio0_dir_o` | 模块输出 | 32 | GPIO0 板级三态方向控制（适配 FPGA 三态习惯：高电平表示输入或高阻，低电平表示输出） | 持续有效 | 复位后默认高电平（输入或高阻态），防止上电引脚冲突 |
| `gpio1_in_i` | 模块输入 | 32 | GPIO1 外部引脚电平输入 | 经内部同步器采样后有效 | `ENABLE_PERIP_GPIO1 = 0` 时不产生中断 |
| `gpio1_out_o` | 模块输出 | 32 | GPIO1 外部引脚输出数据 | 对应引脚配置为输出方向时驱动外部 | 复位后或外设关闭时输出全零 |
| `gpio1_dir_o` | 模块输出 | 32 | GPIO1 板级三态方向控制（高电平表示输入或高阻，低电平表示输出） | 持续有效 | 复位后或外设关闭时输出全高电平（输入或高阻态） |

### 7.2 标准 AXI4 端口：外部 NPU DMA 从端接收接口

该组端口仅在 `ENABLE_NPU_AXI = 1` 且 `ENABLE_RV64 = 1` 时激活，用于接收外部 NPU 发起的非一致性统一总线 SRAM 与 DTCM 读写请求，并通过 `npu_axi_master_boundary` 维持 8 位外部事务标识符无损返回。当 `ENABLE_NPU_AXI = 0` 时，所有输出就绪与有效信号固定为 `0`。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `NPU_DMA_AXI_AWID` | 模块输入 | 8 | 写事务标识符 | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWADDR` | 模块输入 | 64 | 写事务物理地址（限定统一总线 SRAM 与 DTCM 窗口） | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；地址超出允许窗口时不予授权；复位时忽略 |
| `NPU_DMA_AXI_AWLEN` | 模块输入 | 8 | 写突发长度（传输拍数减一） | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWSIZE` | 模块输入 | 3 | 写单拍字节大小编码 | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWBURST` | 模块输入 | 2 | 写突发类型 | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWLOCK` | 模块输入 | 1 | 写原子锁定标志 | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWCACHE` | 模块输入 | 4 | 写存储属性编码 | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWPROT` | 模块输入 | 3 | 写访问权限编码 | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWQOS` | 模块输入 | 4 | 写服务质量优先级 | `NPU_DMA_AXI_AWVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_AWVALID` | 模块输入 | 1 | 写地址通道有效标志 | 高电平有效，与 `NPU_DMA_AXI_AWREADY` 同高完成握手 | 置高后在握手前不得撤回；复位时外部主端应置低 |
| `NPU_DMA_AXI_AWREADY` | 模块输出 | 1 | 写地址通道就绪标志 | 高电平有效，与 `NPU_DMA_AXI_AWVALID` 同高完成握手 | 受 `write_admitted_q` 与目标忙状态反压；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_WDATA` | 模块输入 | 64 | 写通道数据 | `NPU_DMA_AXI_WVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_WSTRB` | 模块输入 | 8 | 写字节选通掩码 | `NPU_DMA_AXI_WVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_WLAST` | 模块输入 | 1 | 写突发最后一拍标志 | `NPU_DMA_AXI_WVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_WVALID` | 模块输入 | 1 | 写数据通道有效标志 | 高电平有效，与 `NPU_DMA_AXI_WREADY` 同高完成握手 | 置高后在握手前不得撤回；复位时外部主端应置低 |
| `NPU_DMA_AXI_WREADY` | 模块输出 | 1 | 写数据通道就绪标志 | 高电平有效，与 `NPU_DMA_AXI_WVALID` 同高完成握手 | 目标未就绪时拉低反压；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_BID` | 模块输出 | 8 | 写响应事务标识符（还原原 8 位标识符） | `NPU_DMA_AXI_BVALID` 为高 | `BREADY` 为低时保持不变；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_BRESP` | 模块输出 | 2 | 写响应状态编码 | `NPU_DMA_AXI_BVALID` 为高 | `BREADY` 为低时保持不变；返回目标响应状态；复位后输出 `0` |
| `NPU_DMA_AXI_BVALID` | 模块输出 | 1 | 写响应通道有效标志 | 高电平有效，与 `NPU_DMA_AXI_BREADY` 同高完成握手 | `BREADY` 为低时保持为高；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_BREADY` | 模块输入 | 1 | 写响应通道就绪标志 | 高电平有效，与 `NPU_DMA_AXI_BVALID` 同高完成握手 | 拉低时暂停写响应释放并阻塞下一笔写事务；复位时忽略 |
| `NPU_DMA_AXI_ARID` | 模块输入 | 8 | 读事务标识符 | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARADDR` | 模块输入 | 64 | 读事务物理地址（限定统一总线 SRAM 与 DTCM 窗口） | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；地址超出允许窗口时不予授权；复位时忽略 |
| `NPU_DMA_AXI_ARLEN` | 模块输入 | 8 | 读突发长度（传输拍数减一） | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARSIZE` | 模块输入 | 3 | 读单拍字节大小编码 | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARBURST` | 模块输入 | 2 | 读突发类型 | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARLOCK` | 模块输入 | 1 | 读原子锁定标志 | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARCACHE` | 模块输入 | 4 | 读存储属性编码 | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARPROT` | 模块输入 | 3 | 读访问权限编码 | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARQOS` | 模块输入 | 4 | 读服务质量优先级 | `NPU_DMA_AXI_ARVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_DMA_AXI_ARVALID` | 模块输入 | 1 | 读地址通道有效标志 | 高电平有效，与 `NPU_DMA_AXI_ARREADY` 同高完成握手 | 置高后在握手前不得撤回；复位时外部主端应置低 |
| `NPU_DMA_AXI_ARREADY` | 模块输出 | 1 | 读地址通道就绪标志 | 高电平有效，与 `NPU_DMA_AXI_ARVALID` 同高完成握手 | 读事务在途或目标忙时拉低反压；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_RID` | 模块输出 | 8 | 读数据事务标识符（还原原 8 位标识符） | `NPU_DMA_AXI_RVALID` 为高 | `RREADY` 为低时保持不变；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_RDATA` | 模块输出 | 64 | 读通道返回数据 | `NPU_DMA_AXI_RVALID` 为高 | `RREADY` 为低时保持不变；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_RRESP` | 模块输出 | 2 | 读响应状态编码 | `NPU_DMA_AXI_RVALID` 为高 | `RREADY` 为低时保持不变；返回目标响应状态；复位后输出 `0` |
| `NPU_DMA_AXI_RLAST` | 模块输出 | 1 | 读突发最后一拍标志 | `NPU_DMA_AXI_RVALID` 为高 | `RREADY` 为低时保持不变；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_RVALID` | 模块输出 | 1 | 读数据通道有效标志 | 高电平有效，与 `NPU_DMA_AXI_RREADY` 同高完成握手 | `RREADY` 为低时保持为高；接口未启用或复位后输出 `0` |
| `NPU_DMA_AXI_RREADY` | 模块输入 | 1 | 读数据通道就绪标志 | 高电平有效，与 `NPU_DMA_AXI_RVALID` 同高完成握手 | 拉低时暂停读数据输出并保持在途状态；复位时忽略 |

### 7.3 标准 AXI4 端口：外部 NPU 控制主端输出接口

该组端口连接总线互联 OM3 目标端口，用于在 `ENABLE_NPU_AXI = 1` 且 `ENABLE_RV64 = 1` 时承载处理器核 M1 对外部 NPU 控制寄存器的读写访问，输出标识符高位零扩展至 8 位。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `NPU_CTRL_AXI_AWID` | 模块输出 | 8 | 写事务标识符（低位来自内部 2 位标识符，高位补零） | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWADDR` | 模块输出 | 64 | 写事务物理地址（位于 `NPU_BASE_ADDR` 窗口内） | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWLEN` | 模块输出 | 8 | 写突发长度 | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWSIZE` | 模块输出 | 3 | 写单拍字节大小编码 | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWBURST` | 模块输出 | 2 | 写突发类型 | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWLOCK` | 模块输出 | 1 | 写原子锁定标志 | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWCACHE` | 模块输出 | 4 | 写存储属性编码 | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWPROT` | 模块输出 | 3 | 写访问权限编码 | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWQOS` | 模块输出 | 4 | 写服务质量优先级 | `NPU_CTRL_AXI_AWVALID` 为高 | `AWREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_AWVALID` | 模块输出 | 1 | 写地址通道有效标志 | 高电平有效，与 `NPU_CTRL_AXI_AWREADY` 同高完成握手 | `AWREADY` 为低时保持为高；接口未启用或复位后输出 `0` |
| `NPU_CTRL_AXI_AWREADY` | 模块输入 | 1 | 写地址通道就绪标志 | 高电平有效，与 `NPU_CTRL_AXI_AWVALID` 同高完成握手 | 拉低时暂停处理器核写地址发射；接口未启用时忽略 |
| `NPU_CTRL_AXI_WDATA` | 模块输出 | 64 | 写通道数据 | `NPU_CTRL_AXI_WVALID` 为高 | `WREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_WSTRB` | 模块输出 | 8 | 写字节选通掩码 | `NPU_CTRL_AXI_WVALID` 为高 | `WREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_WLAST` | 模块输出 | 1 | 写突发最后一拍标志 | `NPU_CTRL_AXI_WVALID` 为高 | `WREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_WVALID` | 模块输出 | 1 | 写数据通道有效标志 | 高电平有效，与 `NPU_CTRL_AXI_WREADY` 同高完成握手 | `WREADY` 为低时保持为高；接口未启用或复位后输出 `0` |
| `NPU_CTRL_AXI_WREADY` | 模块输入 | 1 | 写数据通道就绪标志 | 高电平有效，与 `NPU_CTRL_AXI_WVALID` 同高完成握手 | 拉低时暂停处理器核写数据发射；接口未启用时忽略 |
| `NPU_CTRL_AXI_BID` | 模块输入 | 8 | 写响应事务标识符（内部截取低 2 位） | `NPU_CTRL_AXI_BVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_CTRL_AXI_BRESP` | 模块输入 | 2 | 写响应状态编码 | `NPU_CTRL_AXI_BVALID` 为高 | 错误响应透传至处理器核 M1；复位时忽略 |
| `NPU_CTRL_AXI_BVALID` | 模块输入 | 1 | 写响应通道有效标志 | 高电平有效，与 `NPU_CTRL_AXI_BREADY` 同高完成握手 | 置高后在握手前不得撤回；接口未启用时忽略 |
| `NPU_CTRL_AXI_BREADY` | 模块输出 | 1 | 写响应通道就绪标志 | 高电平有效，与 `NPU_CTRL_AXI_BVALID` 同高完成握手 | 内部主端或乒乓缓冲满时拉低反压；复位后输出 `0` |
| `NPU_CTRL_AXI_ARID` | 模块输出 | 8 | 读事务标识符（低位来自内部 2 位标识符，高位补零） | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARADDR` | 模块输出 | 64 | 读事务物理地址（位于 `NPU_BASE_ADDR` 窗口内） | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARLEN` | 模块输出 | 8 | 读突发长度 | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARSIZE` | 模块输出 | 3 | 读单拍字节大小编码 | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARBURST` | 模块输出 | 2 | 读突发类型 | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARLOCK` | 模块输出 | 1 | 读原子锁定标志 | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARCACHE` | 模块输出 | 4 | 读存储属性编码 | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARPROT` | 模块输出 | 3 | 读访问权限编码 | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARQOS` | 模块输出 | 4 | 读服务质量优先级 | `NPU_CTRL_AXI_ARVALID` 为高 | `ARREADY` 为低时保持不变；复位后输出 `0` |
| `NPU_CTRL_AXI_ARVALID` | 模块输出 | 1 | 读地址通道有效标志 | 高电平有效，与 `NPU_CTRL_AXI_ARREADY` 同高完成握手 | `ARREADY` 为低时保持为高；接口未启用或复位后输出 `0` |
| `NPU_CTRL_AXI_ARREADY` | 模块输入 | 1 | 读地址通道就绪标志 | 高电平有效，与 `NPU_CTRL_AXI_ARVALID` 同高完成握手 | 拉低时暂停处理器核读地址发射；接口未启用时忽略 |
| `NPU_CTRL_AXI_RID` | 模块输入 | 8 | 读数据事务标识符（内部截取低 2 位） | `NPU_CTRL_AXI_RVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_CTRL_AXI_RDATA` | 模块输入 | 64 | 读通道返回数据 | `NPU_CTRL_AXI_RVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_CTRL_AXI_RRESP` | 模块输入 | 2 | 读响应状态编码 | `NPU_CTRL_AXI_RVALID` 为高 | 错误响应透传至处理器核 M1；复位时忽略 |
| `NPU_CTRL_AXI_RLAST` | 模块输入 | 1 | 读突发最后一拍标志 | `NPU_CTRL_AXI_RVALID` 为高 | 反压期间须保持稳定；复位时忽略 |
| `NPU_CTRL_AXI_RVALID` | 模块输入 | 1 | 读数据通道有效标志 | 高电平有效，与 `NPU_CTRL_AXI_RREADY` 同高完成握手 | 置高后在握手前不得撤回；接口未启用时忽略 |
| `NPU_CTRL_AXI_RREADY` | 模块输出 | 1 | 读数据通道就绪标志 | 高电平有效，与 `NPU_CTRL_AXI_RVALID` 同高完成握手 | 内部主端或乒乓缓冲满时拉低反压；复位后输出 `0` |

### 7.4 片上内部非标准扩展接口说明

SoC 顶层除标准 AXI4 总线通道外，在片上模块互联边界还包含四组内部专用信号：第一组为处理器核直连 ITCM/DTCM 的单周期本地访问通道及 DTCM 后门读忙指示信号；第二组为统一总线 SRAM 输出的读数据辅助旁路信号，用于在内部互联直通路径下减少组合多路选择级数；第三组为处理器核与 CLINT 之间的直连中断与控制状态寄存器控制信号；第四组为 `jtag_dm_top` 与处理器核之间的调试暂停、抽象寄存器访问及程序缓冲控制信号。主要片上内部扩展信号如下表所示。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `core_itcm_req` / `core_itcm_addr` / `core_itcm_rdata` | 处理器核与 ITCM 互联 | 1 / `ITCM_ADDR_WIDTH` / `BUS_DATA_WIDTH` | 处理器核 IFU 直连 ITCM 单周期取指通道 | `core_itcm_req` 与 `core_itcm_gnt` 同高握手 | 下一拍拉高 `core_itcm_rvalid` 返回指令；AXI 后门防饥饿窗口期间拉低 `core_itcm_gnt` |
| `core_dtcm_re` / `core_dtcm_we` / `dtcm_axi_rd_busy_o` | 处理器核与 DTCM 互联 | 1 / 1 / 1 | 处理器核 LSU 直连 DTCM 读写通道与后门读忙标志 | `core_dtcm_gnt` 恒为 `1'b1` | `dtcm_axi_rd_busy_o` 为纯寄存器输出，在 AXI 后门读期间抑制派遣级提前读；复位后清零 |
| `SRAM_AXI_RDATA_RAW` | 统一总线 SRAM 输出至互联 | `BUS_DATA_WIDTH` | 统一总线 SRAM 块 RAM 原始读数据输出 | 读响应当拍有效 | 仅作内部辅助通道，不替代标准 `RVALID`/`RREADY` 握手；复位后无效 |
| `SRAM_AXI_RDATA_FIFO_HEAD` / `NONEMPTY` | 统一总线 SRAM 输出至互联 | `BUS_DATA_WIDTH` / 1 | 统一总线 SRAM 内部读缓冲队头数据与非空标志 | `NONEMPTY` 为高时队头有效 | 反压缓冲非空时保持队头稳定；复位后清空 |
| `clint_int_assert_i` / `clint_int_jump_i` / `clint_int_addr_i` | CLINT 输出至处理器核 | 1 / 1 / `INST_ADDR_WIDTH` | 指示待处理异常或中断并传递跳转脉冲与入口地址 | 高电平有效 | `clint_int_assert_i` 保持直至控制状态寄存器更新完成；执行级暂停时延后生效跳转；复位后清零 |
| `dbg_halt_req` / `dbg_halted` / `dbg_progbuf_run` | 调试模块与处理器核互联 | 1 / 1 / 1 | JTAG 调试暂停请求、暂停态反馈与程序缓冲启动握手 | 高电平有效 | `ENABLE_JTAG_DM = 0` 时由顶层绑零；`ndmreset` 期间 `dbg_resethaltreq` 可保持复位即暂停 |
