# 6. 高速缓存、存储与互联子系统

[返回 SoC 系统级总索引](00_soc_system_overview.md)

本章结合当前 `dev` 分支（提交 `643b9466`）的 RTL 实现，系统阐述 Alkaid 处理器片上存储层级、紧耦合存储器封装、可选 AXI4-Lite 指令与数据高速缓存、移位队头五通道弹性乒乓缓冲、三主十从 AXI4-Full 互联矩阵、外部异构加速器主机接入边界、片上与仿真存储控制器以及 APB 外设与中断汇聚子系统的电路机理、时序交互与具体数值实例。

## 6.1 子系统总体结构与统一物理地址空间

Alkaid 片上存储与互联子系统采用“核内直连紧耦合通道与片上 AXI4-Full 共享总线并行”的双路径拓扑。处理器核的取指单元（IFU）与加载存储单元（LSU）分别通过专用直连端口访问指令紧耦合存储器（ITCM）与数据紧耦合存储器（DTCM），在常规指令提取与局部栈数据访问场景下绕过总线仲裁开销；当目标地址位于统一片上 SRAM、启动只读存储器（BootROM）、APB 外设、中断控制器、异构加速器控制口或外部仿真 DDR 空间时，请求经由主端可选缓存与移位队头弹性乒乓缓冲进入三主十从 `axi_interconnect` 互联矩阵。可选外部神经网络处理器（NPU）DMA 主机（M2）通过 `npu_axi_master_boundary` 接入互联矩阵，专门用于访问统一片上 SRAM 与 DTCM 两个从端口。

![Alkaid 高速缓存、存储与总线互联子系统架构图](figures/cache_subsys_arch.png)

结合上图架构，数据流与控制流在子系统内沿以下五条主要路径协同运转：

1. **处理器核直连紧耦合路径**：IFU 经 `ifu_tcm_router` 直连 `itcm_wrapper` 读端口，LSU 经 `lsu_dtcm_router` 直连 `dtcm_wrapper` 读写端口；二者同时在 AXI4 互联矩阵后端保留后门从端口（`S2` 与 `S3`），供 JTAG 系统总线访问（SBA）与处理器核代码加载使用。
2. **主端可选缓存与切拍路径**：M0（IFU 只读通道）按参数 `ENABLE_ICACHE` 选装 `axi_lite_ro_cache` 并经 `axi_full_read_pingpong` 切拍后进入互联矩阵；M1（LSU 与 JTAG SBA 经 `axi_m1_dbg_mux` 仲裁后的读写通道）按参数 `ENABLE_DCACHE` 选装 `axi_lite_rw_cache` 并经 `axi_full_pingpong` 切拍后进入互联矩阵；M1 向统一 SRAM 窗口发起写事务时向 ICache 输出 `m0_icache_invalidate` 失效脉冲。
3. **三主十从互联矩阵路径**：`axi_interconnect` 对 M0、M1 与 M2 分别执行静态合法窗口译码与仲裁，针对 M1 未命中任何已启用从端口的越界事务触发内置 `DECERR` 状态机响应，防止总线死锁。
4. **异构加速器边界路径**：当 `ENABLE_NPU_AXI = 1` 且处于 64 位地址与数据模式时，外部 NPU 主机经 `npu_axi_master_boundary` 完成 8 位至 2 位事务 ID 映射、单写准入门控与五通道弹性切拍后接入互联矩阵 M2 端口，其控制寄存器则挂载于 `OM3_AXI`（从端口 `[8]`）。
5. **存储从端与外设中断路径**：后端挂载统一 SRAM（`S0`）、BootROM（`S1`）、可选仿真 DDR（`S9`）、AXI2APB 桥接与 8 槽位外设子系统（`S5`）、CLINT（`S6`）以及 PLIC（`S7`）；外设子系统输出 11 位中断向量 `irq_vec[10:0]` 至 PLIC 仲裁后驱动 CLINT 中断状态机。

### 6.1.1 统一物理地址空间映射

互联矩阵 `axi_interconnect` 面向 M1 主机统一译码 10 个从端口地址窗口（`SLAVE_COUNT = 10`）。在 `alkaid_soc_top.sv` 中，标准 SoC 顶层已接入独立的 JTAG 调试子系统，参数 `ENABLE_DM_AXI` 固定置为 `1'b0`，从而使 `0x0000_0000` 处的调试模块 AXI 窗口保持关闭状态，避免处理器误访未挂接地址造成总线挂起。表 6-1 列出当前 RTL 实现的完整物理地址空间分配。

| 从端口索引 | 目标模块 | 起始地址 | 地址位宽与容量 | 可访问主机 | 可缓存属性与访问说明 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `[0]` | 统一片上 SRAM（`pdram_axi_controller`） | `0x8000_0000` | 18 位（256 KiB） | M0、M1、M2 | 唯一可缓存窗口，支持 ICache 与 DCache |
| `[1]` | 启动只读存储器（`bootrom_axi_slave`） | `0x0001_0000` | 12 位（4 KiB） | M0、M1 | 非缓存只读，写事务吸纳至 `WLAST` 后返回 `SLVERR`（`2'b10`） |
| `[2]` | 指令紧耦合存储器（`itcm_wrapper`） | `0x0800_0000` | 17 位（128 KiB） | M1（AXI 后门） | 非缓存，IFU 经直连读口访问，M1 经 AXI 后门加载与校验 |
| `[3]` | 数据紧耦合存储器（`dtcm_wrapper`） | `0x0900_0000` | 16 位（64 KiB） / 18 位（256 KiB，`JYD_PLATFORM`） | M1、M2（AXI 后门） | 非缓存，LSU 经直连口绝对优先读写，M1/M2 经 AXI 后门访问 |
| `[4]` | 调试模块接口（`DM_AXI`） | `0x0000_0000` | 12 位（4 KiB，停机入口 `0x0000_0800`） | M1（默认关闭） | 顶层配置 `ENABLE_DM_AXI = 1'b0`，访问统一返回 `DECERR` |
| `[5]` | APB 桥接与外设（`OM0_AXI`） | `0x8400_0000`（`JYD_PLATFORM` 为 `0x8020_0000`） | 20 位（1 MiB） | M1 | 非缓存，经 `axi2apb` 拆分为 8 个 4 KiB 外设槽位 |
| `[6]` | 核内本地中断控制器（`OM1_AXI`，CLINT） | `0x0200_0000` | 16 位（64 KiB） | M1 | 非缓存，提供 `msip`、`mtimecmp` 与 `mtime` 寄存器 |
| `[7]` | 平台级中断控制器（`OM2_AXI`，PLIC） | `0x0C00_0000` | 16 位（64 KiB） | M1 | 非缓存，仲裁 11 路 APB 外设中断向量 |
| `[8]` | NPU 控制接口（`OM3_AXI`） | `0x9000_0000` | 24 位（16 MiB） | M1（可选） | 非缓存，`ENABLE_NPU_AXI = 1` 且 64 位地址/数据时启用 |
| `[9]` | 仿真 DDR 控制器（`OM4`，`ddr_sim_axi_controller`） | `0x0000_0010_0000_0000` | 64 GiB 窗口（默认 2 GiB，上限 16 GiB） | M1（可选） | 非缓存，`ENABLE_DDR_SIM = 1` 且 64 位地址时启用 |

### 6.1.2 关键编译期配置参数

表 6-2 汇总 `config.svh` 与 `alkaid_soc_top.sv` 中决定存储容量、总线标识符位宽、高速缓存规模以及 150 MHz 流水线切拍深度的编译期参数默认值。

| 参数名称 | 默认值 | 取值说明与硬件影响 |
| :--- | :--- | :--- |
| `BUS_ID_WIDTH` / `COMMIT_ID_WIDTH` | `2` / `2` | 片上 AXI4 内部事务 ID 与处理器核在途指令提交编号均为 2 位宽 |
| `ITCM_ADDR_WIDTH` | `17` | ITCM 字节地址位宽，对应 128 KiB 片上指令紧耦合存储器（基址 `0x0800_0000`） |
| `DTCM_ADDR_WIDTH` | `16`（`JYD_PLATFORM` 为 `18`） | DTCM 字节地址位宽，标准平台为 64 KiB，教学板平台为 256 KiB（基址 `0x0900_0000`） |
| `SRAM_ADDR_WIDTH` | `18` | 统一片上 SRAM 字节地址位宽，对应 256 KiB 容量（基址 `0x8000_0000`） |
| `BOOTROM_ADDR_WIDTH` | `12` | BootROM 字节地址位宽，对应 4 KiB 启动程序空间（基址 `0x0001_0000`） |
| `AXI_PINGPONG_MASTER_STAGES` | `1` | 主端（M0、M1、NPU 边界）默认插入 1 级移位队头弹性缓冲以收敛 150 MHz 时序 |
| `AXI_PINGPONG_SLAVE_STAGES` | `0` | 从端口默认直通，可在更高频率目标下按需增至 1 级或 2 级 |
| `ENABLE_ICACHE` / `ENABLE_DCACHE` | `0` / `0` | 默认关闭可选 AXI4-Lite 缓存；启用后仅缓存 `0x8000_0000` 统一 SRAM 窗口 |
| `ICACHE_ENTRIES` / `ICACHE_WAYS` / `ICACHE_OUTSTANDING_DEPTH` / `ICACHE_PREFETCH` | `64` / `1` / `2` / `1` | ICache 默认 64 行直接映射、深度 2 未完成队列；`ICACHE_PREFETCH` 参数保留于顶层，`u_ctrl` 内部按需取指 |
| `DCACHE_ENTRIES` / `DCACHE_WAYS` / `DCACHE_OUTSTANDING_DEPTH` / `DCACHE_PREFETCH` | `64` / `2` / `2` / `0` | DCache 默认 64 行 2 路组相联、写通无脏位、深度 2 未完成队列，默认关闭顺序预取 |
| `DTCM_REGISTER_RDATA` | `0` | 控制 DTCM 读输出是否增加额外寄存级；为 `0` 时支持五级 RV32 派遣级早期 DTCM 读 |
| `ENABLE_NPU_AXI` / `ENABLE_DDR_SIM` | `0` / `0` | 可选异构加速器与仿真 DDR 通道开关，均要求 64 位地址模式（`ENABLE_RV64 = 1`） |

## 6.2 紧耦合存储器扩容与双通路访问机制

为满足完整嵌入式程序与大型数据段在片上零等待运行的需求，本设计对 ITCM 与 DTCM 存储器封装进行了容量扩展，并针对处理器核直连通路与 AXI4 后门通路并发访问设计了确定性仲裁与时序解耦逻辑。两个封装模块内部均例化伪双端口存储器 `gnrl_ram_pseudo_dual`（`ram_inst`），在 AXI4 读写突发地址递增路径上采用两段进位选择低 8 位加法器（`aw_addr_lo_sum` 与 `ar_addr_lo_sum`）：先计算低 8 位字节地址与突发步长（`1 << size`）之和并提取进位 `aw_addr_lo_carry`/`ar_addr_lo_carry`，高位段仅在低 8 位溢出时执行加 1 操作，从而将 `FIXED` 与 `INCR` 突发模式下的地址进位链缩短至低 8 位加高位条件递增两级结构。

### 6.2.1 指令紧耦合存储器封装（`itcm_wrapper`）

`itcm_wrapper` 将 ITCM 容量扩展至 128 KiB（`ITCM_ADDR_WIDTH = 17`，基址 `0x0800_0000` 至 `0x0801_FFFF`），采用读写端口物理分离与读端口防饥饿仲裁的硬件架构：

1. **写端口专用于 AXI4 后门加载**：伪双端口 RAM 的写端口完全分配给 AXI4 写通道状态机（`W_IDLE -> W_DATA -> W_RESP`），支持单拍与 `INCR` 突发写入以及按字节写掩码更新。由于写端口与读端口相互独立，外部调试器（SBA）或 LSU 通过 AXI4 后门向 ITCM 灌装代码段时不会阻塞 IFU 正常取指。
2. **读端口带 2 拍防饥饿机制的二选一仲裁**：伪双端口 RAM 的读端口由 IFU 直连读请求（`itcm_req_i`）与 AXI4 后门读通道（`axi_rd_want_q`）共享。常规周期下 IFU 直连读拥有默认优先权；模块内部维护 2 位防饥饿等待计数器 `axi_rd_wait_cnt_q`，每当 AXI4 后门读请求因 IFU 连续取指被阻塞 1 拍时计数器加 1，当计数达到 2 个时钟周期（`axi_rd_wait_cnt_q >= 2'd2`）时置位 `axi_rd_force`，强制将读端口让出 1 拍给 AXI4 后门，同时将 IFU 授权 `itcm_gnt_o` 临时拉低 1 拍，防止调试器或自检程序读取 ITCM 时发生永久饥饿。
3. **直连请求与突发控制路径解耦**：模块通过寄存器标志 `axi_rd_issued_q` 跟踪已向 RAM 发射但尚未被下游 `S_AXI_RREADY` 接收的读拍，将 IFU 组合请求信号 `itcm_req_i` 从 AXI4 读突发地址寄存器 `ar_addr_q` 与节拍计数器 `ar_cnt_q` 的时钟使能（CE）路径上完全剥离，避免取指关键路径与总线突发控制发生组合耦合。

下表以 IFU 持续顺序取指（`0x0800_0100`、`0x0800_0104`、`0x0800_0108`）期间，M1 经 AXI4 后门发起单拍读 `0x0800_0400` 为例，展示 `itcm_wrapper` 读端口防饥饿仲裁的逐拍状态变化：

| 周期 | IFU 请求与授权 | AXI 后门状态（`axi_rd_want_q` / `axi_rd_issued_q`） | `axi_rd_wait_cnt_q` / `axi_rd_force` | RAM 读端口实际归属与响应行为 |
| :--- | :--- | :--- | :--- | :--- |
| T0 | `itcm_req_i = 1`（`0x0100`），`itcm_gnt_o = 1` | `0 / 0`，本拍 `S_AXI_AR` 握手锁存 `0x0400` | `2'd0 / 0` | IFU 获取读端口读 `0x0100`；时钟沿置位 `axi_rd_want_q = 1` |
| T1 | `itcm_req_i = 1`（`0x0104`），`itcm_gnt_o = 1` | `1 / 0`（等待端口） | `2'd0 / 0` | IFU 优先读 `0x0104`；AXI 后门被阻塞第 1 拍，计数器增至 `2'd1` |
| T2 | `itcm_req_i = 1`（`0x0108`），`itcm_gnt_o = 1` | `1 / 0`（等待端口） | `2'd1 / 0` | IFU 优先读 `0x0108`；AXI 后门被阻塞第 2 拍，计数器增至 `2'd2` |
| T3 | `itcm_req_i = 1`（`0x010C`），`itcm_gnt_o = 0` | `1 / 0`（强制获批） | `2'd2 / 1` | `axi_rd_force = 1` 强制授权 AXI 后门读 `0x0400`；时钟沿置位 `axi_rd_issued_q = 1` 并清零等待计数 |
| T4 | `itcm_req_i = 1`（`0x010C`），`itcm_gnt_o = 1` | `1 / 1`，`S_AXI_RVALID = 1` 返回 `0x0400` 数据 | `2'd0 / 0` | IFU 立即恢复读 `0x010C`；`S_AXI_RREADY = 1` 握手后清除 `axi_rd_want_q` 与 `axi_rd_issued_q` |

### 6.2.2 数据紧耦合存储器封装（`dtcm_wrapper`）

`dtcm_wrapper` 在标准平台上提供 64 KiB 容量（`DTCM_ADDR_WIDTH = 16`，`0x0900_0000` 至 `0x0900_FFFF`），在 `JYD_PLATFORM` 平台上扩容至 256 KiB（`DTCM_ADDR_WIDTH = 18`，`0x0900_0000` 至 `0x0903_FFFF`）。其双通路访问、字节级写后读旁路与早期读抑制机制如下：

1. **处理器直连绝对优先**：LSU 直连读写通道始终获得最高访问权限，授权信号 `dtcm_gnt_o` 恒定输出 `1'b1`。当 LSU 正在执行直连写操作（`dtcm_we_i = 1'b1`）时，AXI4 后门写通道通过 `S_AXI_WREADY = (w_state_q == W_DATA) && !dtcm_we_i` 实施反压；当 LSU 正在执行直连读操作（`dtcm_re_i = 1'b1`）时，AXI4 后门读通道仅在 `axi_rd_want_q && !axi_rd_issued_q && !dtcm_re_i` 条件下获取 RAM 读端口。
2. **同周期同字字节级写后读旁路**：当 LSU 在同一时钟周期对同一存储字同时发起直连读与直连写时，模块通过 `raw_hit_d = dtcm_we_i && (core_rword == core_wword)` 在组合阶段提前生成命中信号并寄存为 `raw_hit_q`，同时寄存写数据 `raw_wdata_q` 与写掩码 `raw_wstrb_q`。在次拍 RAM 输出读出字时，按 `raw_wstrb_q` 将新写入的字节直接覆盖至 RAM 读出字上。由于 `raw_hit_d` 的生成不依赖 `dtcm_re_i`，该旁路判定路径与读使能路径相互独立，减少了关键路径逻辑级数。
3. **纯寄存器后门读忙指示与早期读抑制**：模块输出纯寄存器信号 `dtcm_axi_rd_busy_o`（直接由 `axi_rd_want_q` 驱动），送往处理器核内 `lsu_dtcm_router` 与 `dispatch`。在 AXI4 后门读活跃期间，该信号抑制派遣级投机性的早期 DTCM 读操作，消除后门读回传路径与 LSU 组合读使能之间的竞态风险。

**双通路并发与同拍 RAW 旁路数值实例**：假设 DTCM 地址 `0x0900_0040` 原存数据为 `32'h1234_5678`。在 T0 拍，LSU 经直连端口向 `0x0900_0042` 执行半字写入（`dtcm_we_i = 1`，`core_wword = 14'h0010`，`dtcm_wstrb_i = 4'b1100`，`dtcm_wdata_i = 32'hABCD_0000`），同拍 LSU 早期读对同一字发起直连读（`dtcm_re_i = 1`，`core_rword = 14'h0010`），而外部 SBA 经 AXI4 后门正等待读 `0x0900_0080`（`axi_rd_want_q = 1`）。此时 `dtcm_wrapper` 并行完成三项动作：第一，拉低 AXI 后门读选通使 SBA 读顺延至下一空闲拍，并维持 `dtcm_axi_rd_busy_o = 1`；第二，写入 RAM 高两字节的同时判定 `raw_hit_d = 1` 并锁存 `raw_wstrb_q = 4'b1100`、`raw_wdata_q = 32'hABCD_0000`；第三，在 T1 拍将 RAM 读出的旧字 `32'h1234_5678` 与寄存写字节按掩码合并，向 LSU 输出最新字 `32'hABCD_5678`，兼顾单周期直连读写吞吐与数据一致性。

## 6.3 可选 AXI4-Lite 指令与数据高速缓存

当顶层参数 `ENABLE_ICACHE` 或 `ENABLE_DCACHE` 置为 `1` 时，系统分别在互联矩阵 M0 与 M1 入口例化 `axi_lite_ro_cache` 与 `axi_lite_rw_cache`。两个缓存模块均严格限定仅对统一片上 SRAM 窗口（基址 `0x8000_0000`，窗口位宽 `CACHE_ADDR_WIDTH = 18`）执行缓存；凡目标地址落于 ITCM、DTCM、BootROM、APB 外设、CLINT、PLIC、NPU 控制口或仿真 DDR 区间的事务，均自动识别为非缓存事务并直接向下游转发。

### 6.3.1 只读指令缓存（`axi_lite_ro_cache`）微架构与失效扫描机制

`axi_lite_ro_cache` 由三个子模块纯连线组成：`u_ctrl`（`axi_lite_ro_cache_ctrl`）负责请求接纳、标签比对、未命中重填与失效状态机；`u_tag_valid_ram` 采用分布式 LUTRAM 存储标签与有效位；`u_data_ram` 采用同步 BRAM 存储指令字。其关键流水与状态控制机理如下：

1. **输入滑槽与一拍对齐探测流水**：上游 `S_AXI_AR` 请求先经单槽滑槽寄存器 `request_q` 缓冲，随后发起一拍同步探测（寄存状态 `probe_valid_q`、`probe_id_q`、`probe_addr_q`、`probe_cacheable_q`、`probe_hit_q`、`probe_hit_way_q`）。由于 `u_tag_valid_ram` 为异步读、`u_data_ram` 为 1 拍同步读，探测阶段在当拍完成标签比对并锁存命中标志，次拍恰好与同步数据 BRAM 输出对齐，命中时立即将读出字送入上游返回通道。
2. **深度 2 未命中队列与响应保序队列**：当探测未命中或事务为非缓存读时，控制器将请求压入 `u_miss_fifo`（深度 `OUTSTANDING_DEPTH = 2`），驱动下游 `M_AXI_AR` 发出外部读请求；同时在 `u_response_fifo`（深度 2）中维持返回顺序，确保多笔在途读事务严格按请求顺序返回上游 `S_AXI_R`。当下游 `M_AXI_RVALID` 返回时，控制器在向 `S_AXI_R` 旁路送出数据的同一拍将指令字写回 `u_data_ram` 与 `u_tag_valid_ram`（仅当 `M_AXI_RRESP == 2'b00` 且处于可缓存窗口内），默认 1 路直接映射（`ICACHE_WAYS = 1`），配置为 2 路时按组内 1 位 True LRU 位选择替换路。
3. **三态全表失效扫描状态机**：当 M1 向统一 SRAM 窗口发起写事务时，互联层产生 `m0_icache_invalidate` 脉冲送至 `invalidate_i`。为避免旧指令残留，`u_ctrl` 维护三态失效状态机：收到脉冲后进入 `INV_CLEAR_ACTIVE`，逐组清零 `u_tag_valid_ram` 有效位（64 组耗时 64 拍，或 2 路 32 组耗时 32 拍）；扫描完毕后进入单拍保护态 `INV_CLEAR_GUARD`，防止当拍遗留在途旧重填污染刚清空的标签表；随后返回 `INV_READY` 恢复正常缓存服务。

### 6.3.2 写通数据缓存（`axi_lite_rw_cache`）微架构与写提交策略

`axi_lite_rw_cache`（控制器 `axi_lite_rw_cache_ctrl`）默认配置为 64 行 2 路组相联（32 组 × 2 路，True LRU 替换），采用写通（Write-Through）无脏位架构，支持读未命中重填与可选顺序预取（默认 `DCACHE_PREFETCH = 0`，未启用时由 `generate` 完全隔离）：

1. **双读口标签阵列与读写并行探测**：`u_tag_valid_ram` 提供两个独立异步读口，端口 A 服务于读探测阶段（`AR`），端口 B 服务于写提交探测阶段（`write_commit`），使上游读命中判定与写响应返回时的缓存行维护互不争用读口。
2. **写通提交与全字写分配策略**：上游写地址与写数据（`S_AXI_AW`/`S_AXI_W`）经同步接纳后直接转发至下游 `M_AXI_AW`/`M_AXI_W`，不引入脏行写回缓冲。待下游 `M_AXI_BVALID` 返回且 `M_AXI_BRESP == 2'b00` 时，控制器执行写提交（`write_commit`）：
   - 若目标地址命中缓存（`wr_hit`），则按 `WSTRB` 字节掩码同步更新命中路的对应字节并刷新该组 True LRU 位；
   - 若目标地址未命中缓存且为整字全字节写入（`&WSTRB == 1'b1`），则按 LRU 位分配新缓存行并写入完整数据字（全字写分配）；
   - 若未命中且仅为部分字节写入（`&WSTRB == 1'b0`），或下游返回非 `OKAY` 响应，则保持写不分配，不改写缓存阵列，直接向上游返回 `S_AXI_BVALID`。
3. **重填优先端口仲裁与同拍写地址冲突避让**：当读未命中重填（`M_AXI_RVALID` 触发 `cache_fill_en`）与写通提交（`M_AXI_BVALID` 触发 `write_commit`）在同一周期竞争 `u_data_ram` 写端口时，读重填拥有更高优先权，写提交顺延 1 拍执行；此外，若新的上游写地址与正在进行的读重填指向同一组索引，内部标志 `aw_cache_fill_conflict` 临时推迟写地址接纳 1 拍，避免新旧数据在缓存阵列中乱序覆盖。

### 6.3.3 缓存命中、缺失重填与写通提交逐拍时序分析

![AXI4-Lite Cache 命中回填、写通提交与 M1 未映射地址 DECERR 响应时序图](figures/cache_subsys_timing.png)

结合图 6-2 第 1 组（RO/RW 读命中与缺失重填）与第 2 组（RW 写通提交）波形，各拍电路行为如下：

1. **读命中快速返回（第 1 组 T1 至 T2）**：T1 拍上游在 `S_AXI_AR` 发起地址 `A0` 的可缓存读请求，当拍经 `u_tag_valid_ram` 查表命中（`probe_hit_q` 于时钟沿置位），同时向 `u_data_ram` 发起同步读；T2 拍 `u_data_ram` 输出指令或数据字 `D0` 并直接驱动 `S_AXI_RVALID = 1` 返回上游，下游 `M_AXI_AR` 全程保持空闲，访问总延迟仅为 1 拍。
2. **读缺失重填与旁路返回（第 1 组 T4 至 T9）**：T4 拍上游发起地址 `A1` 读请求；T5 拍探测阶段判定两路标签均未命中，控制器将 `A1` 压入 `u_miss_fifo` 并于 T6 拍向下游总线拉高 `M_AXI_ARVALID` 发出外部读请求；T8 拍下游统一 SRAM 返回 `M_AXI_RVALID = 1` 与数据 `D1`；控制器在 T8 拍拉高 `cache_fill_en` 将 `D1` 按 LRU 路号回填至 `u_data_ram` 与 `u_tag_valid_ram`，并于 T9 拍同步经 `S_AXI_RDATA` 将 `D1` 旁路送回上游完成该笔事务。
3. **写通提交与响应返回（第 2 组 T9 至 T14）**：T9 拍上游在 `S_AXI_AW` 与 `S_AXI_W` 同步发起写地址 `W0` 与写数据 `DW0`；T10 拍控制器锁存写事务并向下游发起 `M_AXI_AWVALID` 与 `M_AXI_WVALID`；T12 拍下游统一 SRAM 完成写入并返回 `M_AXI_BVALID = 1`（`OKAY`）；T13 拍控制器触发 `write_commit`，通过标签读口 B 查表后按 `WSTRB` 更新命中行（或对全字写执行分配）；T14 拍向上游拉高 `S_AXI_BVALID = 1` 结束写通事务。

### 6.3.4 缓存行映射数值实例

以默认 32 位数据总线（`C_AXI_DATA_WIDTH = 32`，字节偏移位宽 `BYTE_BITS = 2`）、统一 SRAM 可缓存窗口（基址 `0x8000_0000`，窗口位宽 `CACHE_ADDR_WIDTH = 18`）为例，分析访问物理地址 `0x8001_2344` 时的地址切分过程：

1. **窗口内相对偏移计算**：将目标物理地址减去 SRAM 基址，得到 18 位窗口偏移地址 `0x1_2344`，其二进制展开为 `18'b01_0010_0011_0100_0100`。
2. **默认 2 路 64 行 DCache 映射（`DCACHE_WAYS = 2`，`SET_COUNT = 32`）**：
   - 字节偏移 `addr[1:0]` 为 `2'b00`（字对齐第 0 字节）。
   - 组索引 `addr[6:2]` 位宽为 5 位，取值为 `5'b10001`，对应第 17 组（Set 17）。
   - 标签位 `addr[17:7]` 位宽为 `18 - 2 - 5 = 11` 位，取值为 `11'b010_0100_0110`（即 `11'h246`）。控制器并行读取第 17 组第 0 路与第 1 路的标签与有效位并与 `11'h246` 比对；若任一路有效且标签相等，则在次拍直接经 `S_AXI_RDATA` 返回命中数据；若两路均未命中，则向下游 `M_AXI_AR` 发起回填并在 `M_AXI_RVALID` 返回时旁路送至上游，同时按 LRU 位写入对应路。
3. **默认 1 路 64 行 ICache 映射（`ICACHE_WAYS = 1`，`SET_COUNT = 64`）**：
   - 字节偏移 `addr[1:0]` 仍为 `2'b00`。
   - 组索引 `addr[7:2]` 位宽扩展至 6 位，取值为 `6'b01_0001`，对应第 17 组。
   - 标签位 `addr[17:8]` 位宽缩减为 `18 - 2 - 6 = 10` 位，取值为 `10'b01_0010_0011`（即 `10'h123`）。校验重组 `(0x123 << 8) | (17 << 2) | 0 = 0x1_2344`，与原始偏移完全一致。

## 6.4 移位队头五通道弹性乒乓缓冲与 150 MHz 流水线切拍结构

为满足 Artix-7 器件上 150 MHz 主频的时序收敛要求，`config.svh` 默认将主端切拍级数 `AXI_PINGPONG_MASTER_STAGES` 设为 `1`（提交 `611583ad`），在 M0（经 `axi_full_read_pingpong` 缓冲 AR 与 R 两通道）、M1 与 NPU 接入边界（经 `axi_full_pingpong` 缓冲 AW、W、B、AR 与 R 五通道）各自插入 1 级全寄存弹性切片；从端口参数 `AXI_PINGPONG_SLAVE_STAGES` 默认保持为 `0`（直通），并支持按需配置为 1 级或 2 级串联。

### 6.4.1 移位队头双槽微架构（`alkaid_axi_fifo_stage`）

每级缓冲由通用单通道移位队头双槽单元 `alkaid_axi_fifo_stage` 实现。该结构摒弃了传统双项环形缓冲中由 `rd_ptr_q` 驱动输出多路选择器的做法，内部仅包含五个寄存状态：

- `slot0_q`：输出头寄存器，直接驱动下游 `out_data`，输出数据路径不经过任何组合多路选择器。
- `slot1_q`：后备槽寄存器，仅在队列已有 1 笔数据（`count_q == 1`）且下游拉低 `out_ready` 无法弹出时吸收上游新输入，提供 1 拍反压吸收余量。
- `count_q`：2 位在队计数器，合法取值为 `0`、`1` 或 `2`。
- `out_valid_q` 与 `in_ready_q`：分别与 `count_q != 0` 及 `count_q != 2` 同步更新的独立触发器，使三个对外关键接口（`out_valid`、`in_ready`、`out_data`）全部直接源自触发器 Q 端，彻底切断上下游 `VALID`/`READY` 组合反馈环。

### 6.4.2 满吞吐与零组合反压吸收逐拍状态分析

![移位队头双槽弹性缓冲满吞吐与零组合反压吸收时序图](figures/cache_pingpong_timing.png)

图 6-3 展示了 `alkaid_axi_fifo_stage` 在连续背靠背传输与下游突发反压场景下的逐拍迁移，表 6-3 给出了 T0 至 T9 拍的精确内部状态对照：

| 周期 | 上游输入（`in_valid` / `in_data`） | 下游就绪 `out_ready` | 寄存输出（`in_ready_q` / `out_valid_q` / `out_data`） | 队列动作（`do_push` / `do_pop`） | 拍末状态（`count_q` / `slot0_q` / `slot1_q`） |
| :--- | :--- | :--- | :--- | :--- | :--- |
| T0 | `0 / -` | `1` | `1 / 0 / -` | `0 / 0`（空闲） | `0 / - / -` |
| T1 | `1 / T0` | `1` | `1 / 0 / -` | `1 / 0`（首次入队） | `1 / T0 / -` |
| T2 | `1 / T1` | `1` | `1 / 1 / T0` | `1 / 1`（同拍直通替换 `slot0_q`） | `1 / T1 / -` |
| T3 | `1 / T2` | `1` | `1 / 1 / T1` | `1 / 1`（满吞吐无气泡） | `1 / T2 / -` |
| T4 | `1 / T3` | `0`（反压开始） | `1 / 1 / T2` | `1 / 0`（`T3` 写入后备槽 `slot1_q`） | `2 / T2 / T3` |
| T5 | `1 / T4` | `0`（持续反压） | `0 / 1 / T2` | `0 / 0`（`in_ready_q = 0` 暂停上游 `T4`） | `2 / T2 / T3` |
| T6 | `1 / T4` | `1`（反压解除） | `0 / 1 / T2` | `0 / 1`（弹出 `T2`，`slot1_q` 前移至 `slot0_q`） | `1 / T3 / -` |
| T7 | `1 / T4` | `1` | `1 / 1 / T3` | `1 / 1`（恢复满吞吐，接收 `T4`） | `1 / T4 / -` |
| T8 | `0 / -` | `1` | `1 / 1 / T4` | `0 / 1`（排出末笔 `T4`） | `0 / - / -` |
| T9 | `0 / -` | `1` | `1 / 0 / -` | `0 / 0`（队列排空恢复空闲） | `0 / - / -` |

由上表可见：在 T2 至 T3 拍，`{do_push, do_pop} == 2'b11` 使单元在保持 `count_q = 1` 的同时实现每拍 1 笔数据的零气泡满吞吐；在 T4 拍下游突发拉低 `out_ready` 时，因 `in_ready_q` 为纯寄存器输出，上游无需等待下游组合路径即可在同拍将 `T3` 安全存入 `slot1_q`，并于 T5 拍平稳拉低 `in_ready_q` 暂停上游，实现零组合延迟的反压解耦。

## 6.5 三主十从 AXI4-Full 互联矩阵、M1 总线错误响应与 LUT 扁平化优化

`axi_interconnect` 承担 M0（IFU 只读）、M1（LSU 与 JTAG SBA 读写）以及 M2（NPU 64 位 DMA 读写）三个主机与 10 个从端口之间的静态地址译码、权限隔离、共享从端仲裁、突发通道锁定、响应路由与总线异常保护。

### 6.5.1 三主十从静态访问权限矩阵

为压缩交叉开关面积并缩短高频仲裁组合路径，`axi_interconnect` 在编译期对各主机执行静态访问权限裁剪，表 6-4 列出各主机对 10 个从端口的合法路由关系：

| 从端口 | `S0` SRAM | `S1` BootROM | `S2` ITCM | `S3` DTCM | `S4` DM（默认关） | `S5` APB | `S6` CLINT | `S7` PLIC | `S8` NPU 控制 | `S9` 仿真 DDR | 未映射地址响应 |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **M0（IFU 只读）** | 读 | 读 | 核内直连 | 不可访 | 不可访 | 不可访 | 不可访 | 不可访 | 不可访 | 不可访 | 读返回 `DECERR` |
| **M1（LSU / SBA）** | 读/写 | 读（写 `SLVERR`） | 读/写 | 读/写 | `DECERR`（关闭时） | 读/写 | 读/写 | 读/写 | 读/写（可选） | 读/写（可选） | 读/写返回 `DECERR` |
| **M2（NPU DMA）** | 读/写 | 不可访 | 不可访 | 读/写 | 不可访 | 不可访 | 不可访 | 不可访 | 不可访 | 不可访 | 静态屏蔽（仅限 SRAM/DTCM） |

### 6.5.2 M1 未映射地址 `DECERR` 总线错误响应机制

针对处理器软件异常访存或访问已禁用从端口（例如默认 `ENABLE_DM_AXI = 1'b0` 时的 `0x0000_0000` 调试模块窗口，或 `0x2000_0000` 空洞地址）的场景，互联矩阵在 M1 通道上实现了独立的 `DECERR`（`2'b11`）响应状态机（提交 `191d29c8`），防止总线因无人应答而死锁：

- **读越界响应**：当 M1 读地址未命中任何已启用从端口时，置位 `m1_decerr_r_active_q`，同时锁存事务 `m1_decerr_rid_q` 与突发长度 `m1_decerr_rlen_q`。在活跃期间，模块将全部 10 路从端口读准入掩码 `m1_ar_allow_mask` 强制清零（`10'h000`），按 `ARLEN + 1` 拍向 M1 连续返回全零数据、`RRESP = 2'b11`（`DECERR`）及匹配 `RID`，并在计数器递减至 `0` 时置位 `RLAST` 结束事务。
- **写越界响应**：当 M1 写地址未命中任何已启用从端口时，置位 `m1_decerr_w_active_q` 并将写准入掩码 `m1_aw_allow_mask` 清零，随后保持 `M1_WREADY = 1'b1` 完整吸纳上游全部写数据拍直至捕获 `WLAST`。吸纳完成后转入 `m1_decerr_b_active_q` 状态，向 M1 返回 `BRESP = 2'b11` 与锁存的 `m1_decerr_bid_q`，待 `M1_BREADY` 握手后恢复空闲。

结合图 6-2 第 3 组波形（M1 未映射地址 `DECERR` 响应），其逐拍行为如下：

1. **读越界 `DECERR`（T1 至 T2）**：T1 拍 M1 在 `AR` 通道发出未映射地址 `0x2000_0000`（单拍 `ARLEN = 0`），10 路从端口译码全为低，互联矩阵置位 `m1_decerr_r_active_q`；T2 拍立即在 `R` 通道拉高 `RVALID` 与 `RLAST`，返回全零数据与 `RRESP = 2'b11`（`DECERR`），握手后恢复空闲。
2. **写越界 W 通道排空与 B 通道 `DECERR`（T5 至 T8）**：T5 拍 M1 在 `AW` 通道发出未映射地址 `0x2000_0004`（2 拍突发 `AWLEN = 1`），互联矩阵置位 `m1_decerr_w_active_q` 并拉高 `M1_WREADY`；T6 拍吸收首拍写数据 `D0`（`WLAST = 0`），T7 拍吸收末拍写数据 `D1`（`WLAST = 1`）并切入 `m1_decerr_b_active_q`；T8 拍在 `B` 通道返回 `BRESP = 2'b11`（`DECERR`）并回显锁存的 `BID`，确保写突发完整排空且不破坏后续合法事务顺序。

### 6.5.3 面向 6 输入 LUT 的四项扁平化结构优化

为消除高扇出多路选择与长优先级链带来的组合延迟，互联矩阵在提交 `cc5eccf4` 中引入了四项零额外周期的 LUT 扁平化改进：

1. **6 位分组平衡地址匹配（`addr_match_window`）**：将 32 位地址异或掩码后的结果拆分为 `[31:26]`、`[25:20]`、`[19:14]`、`[13:8]` 与 `[7:0]` 五个分组（64 位模式下附加高 32 位比较 `hi_match`），各分组先在第一级 LUT6 内完成零值规约，再在第二级 LUT6 完成最终与门汇聚，使 12 位至 20 位地址窗口比较严格收敛在 2 级 LUT6 深度内。
2. **共享从端口移位队头归属队列与预寄存归属标志**：面向多主机共享的 SRAM 与 BootROM 读返回通道，互联层维护深度为 8 的移位队头归属队列（`sram_r_owner_mem` 与 `bootrom_r_owner_mem`，队头恒固定于索引 `0`），并同步维护 1 位预寄存归属标志（`sram_r_owner_is_m0_q`、`sram_r_owner_is_m1_q`、`sram_r_owner_is_m1_ctrl_q`、`sram_r_owner_is_m2_q`、`bootrom_r_owner_is_m0_q`、`bootrom_r_owner_is_m1_q`），直接驱动读返回通道的使能与数据选通，消除读出归属编码后再译码的组合延迟。
3. **寄存式优先权令牌防饥饿仲裁**：在 SRAM 与 BootROM 读地址仲裁中，引入 1 位寄存优先权令牌（`sram_ar_m1_prio_q`、`bootrom_ar_m1_prio_q`）。默认状态下（令牌为 0）优先授予 M0 取指，切断 M1 请求信号至 `M0_ARREADY` 的组合反馈路径；若某拍 M0 与 M1 同时访问统一 SRAM 导致 M1 被阻塞，则在时钟沿将 `sram_ar_m1_prio_q` 置为 `1`，使 M1 在下一拍立即优先获批并清零令牌，实现零空闲延迟且无饥饿的交替公平仲裁。
4. **平衡与或返回选择树与通道稳定锁**：M1 的 R 通道与 B 通道返回多路选择器由串联优先级 `if-else` 链重构为独热掩码驱动的平衡与或树（`({DW{m1_select_*}} & ...) | ...`），配合独立寄存的 `m1_select_r_q[9:2]` 与 1 位活跃汇总标志（`m1_r_any_active_q`、`m1_w_any_active_q`、`m1_wb_any_active_q`）压缩逻辑级数。同时通过 `sram_ar_lock_q`、`bootrom_ar_lock_q`、`sram_aw_lock_m2_q`、`dtcm_ar_lock_m2_q` 与 `dtcm_aw_lock_m2_q` 在多拍握手期间维持地址通道稳定，满足 AXI4 协议在 `VALID` 拉高后不得改变控制信号的约束。

### 6.5.4 6 位分组地址译码与越界判定数值实例

下面以 M1 通道上的两笔具体 32 位访存地址为例，说明 `addr_match_window` 的分组译码与 `DECERR` 触发过程：

1. **有效外设地址命中（访问 UART0 寄存器 `0x8400_4010`）**：
   - APB 窗口基址为 `0x8400_0000`，窗口位宽 20 位，对应高位比较掩码为 `0xFFF0_0000`。
   - 计算地址差值 `diff = 0x8400_4010 ^ 0x8400_0000 = 0x0000_4010`，与掩码 `0xFFF0_0000` 按位相与得到 `masked_diff = 32'h0000_0000`。
   - 四个高段 6 位分组（`[31:26] = 6'b0`、`[25:20] = 6'b0`、`[19:14] = 6'b0`、`[13:8] = 6'b0`）与低段 `[7:0] = 8'b0` 全部归零，二级 LUT6 汇聚输出命中 `OM0_AXI`（从端口 `[5]`）。随后 `axi2apb` 提取槽位选择位 `addr[14:12] = 3'b100`（十进制 4），选中 APB 第 4 槽位 UART0，并传递槽内偏移 `0x010`。
2. **未挂接地址触发 `DECERR`（访问停机地址 `0x0000_0800`）**：
   - 在顶层默认配置 `ENABLE_DM_AXI = 1'b0` 下，第 `[4]` 号 DM 从端口匹配结果被编译期屏蔽为 `1'b0`。
   - 对其余已启用的 9 个从端口逐一执行分组匹配，其高位比较掩码异或结果均非零，最终 10 位选择向量全为 `10'b00_0000_0000`。
   - 互联矩阵判定该地址未映射，若为读事务则拉高 `m1_decerr_r_active_q` 并在下拍返回 `RRESP = 2'b11` 与零数据；若为写事务则拉高 `m1_decerr_w_active_q`，在接收完整写数据突发后返回 `BRESP = 2'b11`。

## 6.6 外部异构加速器 AXI 主机接入边界

当启用异构加速器通道（`ENABLE_NPU_AXI = 1`，要求 64 位地址与 64 位数据）时，外部 NPU DMA 主机（M2）并非直接接入互联矩阵，而是经过专用边界模块 `npu_axi_master_boundary` 完成协议适配、事务隔离与流水线切拍。该通路位于处理器核 DCache 外部，属于非一致性访存路径，仅路由至统一 SRAM 与 DTCM。

1. **8 位至 2 位事务 ID 降宽与零延迟旁路还原**：外部 NPU 主机采用 8 位事务 ID（`EXT_ID_WIDTH = 8`），而片上互联矩阵使用 2 位内部 ID（`FABRIC_ID_WIDTH = 2`）。边界模块将向下游发射的 `M_AXI_ARID` 与 `M_AXI_AWID` 固定置零（`2'b00`），同时在地址握手拍把上游原始 8 位 `S_AXI_ARID` 与 `S_AXI_AWID` 分别锁存至 `read_id_q` 与 `write_id_q`。在下游返回 `M_AXI_RVALID` 或 `M_AXI_BVALID` 时，模块将保存的 8 位 ID 还原至上游 `S_AXI_RID` 与 `S_AXI_BID`；针对零延迟响应从端口，模块额外设置同周期直通旁路（当拍 `s_ar_fire` 或 `s_aw_fire` 有效时，直接以原始 `fifo_S_AXI_ARID`/`fifo_S_AXI_AWID` 驱动 `fifo_S_AXI_RID`/`fifo_S_AXI_BID`），防止首拍返回 ID 错位。
2. **单在途写事务准入门控**：由于片上互联矩阵对 M2 写通道采用有序单事务调度，边界模块通过寄存器 `write_admitted_q` 对上游写地址通道实施准入控制：`S_AXI_AWREADY = fifo_S_AXI_AWREADY && !write_admitted_q`。当一笔写地址握手（`s_aw_fire`）完成后立即置位 `write_admitted_q` 阻塞后续新写地址，直至下游 `M_AXI_B` 写响应握手捕获（`m_b_capture`）完成后才清零释放，彻底规避跨事务写数据越过 `WLAST` 造成交织的风险。
3. **五通道弹性时序隔离**：边界模块内部例化全 64 位数据、8 位 ID 的五通道 `axi_full_pingpong`（级数继承 `AXI_PINGPONG_MASTER_STAGES`，默认 1 级），将外部加速器时钟域内的长布线路径与片上互联矩阵仲裁逻辑完全隔离。

**外部 NPU 64 位写事务 ID 还原与单写准入实例**：假设外部 NPU 主机携带 8 位 ID `8'h3A` 向统一 SRAM 物理地址 `64'h0000_0000_8000_2000` 发起 2 拍突发写（`AWLEN = 1`），并紧随其后准备发起 ID 为 `8'h3B` 的第二笔写事务。T0 拍 `8'h3A` 经内部 1 级乒乓缓冲进入边界模块完成 `s_aw_fire` 握手，模块锁存 `write_id_q <= 8'h3A`、置位 `write_admitted_q <= 1`，同时向下游互联 M2 发出 `M_AXI_AWID = 2'b00`；T1 拍上游送来 `8'h3B` 的写地址请求，因 `write_admitted_q = 1` 使 `S_AXI_AWREADY = 0` 而平稳等待，同时 `8'h3A` 的 2 拍 64 位写数据按序经 W 通道写入统一 SRAM；待统一 SRAM 返回 `M_AXI_BVALID = 1`（`M_AXI_BID = 2'b00`）时，边界模块将 `write_id_q` 中的 `8'h3A` 无损还原至 `S_AXI_BID`，并在该响应握手完成后的下一拍清零 `write_admitted_q`，随即接纳 `8'h3B` 写事务。

## 6.7 片上 SRAM、BootROM 与 DDR 仿真控制器

互联矩阵后端挂载了三类片上及仿真存储器从端控制器，分别覆盖主存读写、只读启动与大容量仿真验证场景：

### 6.7.1 统一片上 SRAM 与启动只读存储器（BootROM）

- **统一片上 SRAM 控制器（`pdram_axi_controller`）**：映射于 `0x8000_0000` 至 `0x8003_FFFF`（256 KiB），通过 `gnrl_ram_pseudo_dual_axi` 封装伪双端口 SRAM（`REGISTER_RDATA = 0`），支持 AXI4-Full 单拍与突发读写及按字节写掩码更新。该控制器既承担处理器常规代码与数据存取（且是 ICache 与 DCache 唯一缓存的物理窗口），也是 M2 NPU DMA 读写权重与特征图的主存储介质。
- **启动只读存储器从端（`bootrom_axi_slave`）**：映射于 `0x0001_0000` 至 `0x0001_0FFF`（4 KiB），采用 1 拍同步查表结构，固件镜像由 `bootrom_rom_data.svh` 在编译期注入。在 32 位总线模式下直接查表返回单个 32 位字；在 64 位总线模式下通过 `generate` 块以字偏移 `{word_idx[N-1:1], 1'b0}` 与 `{word_idx[N-1:1], 1'b1}` 并行拼装低 32 位与高 32 位输出完整 64 位双字，并在读突发路径采用低 8 位进位选择加法器。若主机向 BootROM 发起写事务，写状态机保持 `S_AXI_WREADY = 1` 完整吸纳全部写数据拍直至 `WLAST`，随后返回 `SLVERR`（`2'b10`）并回显锁存的 `BID`，既保护只读属性又防止写通道挂起。

### 6.7.2 稀疏 DDR 仿真控制器（`ddr_sim_axi_controller`）与开放页时序实例

在 64 位地址且 `ENABLE_DDR_SIM = 1` 时，`ddr_sim_axi_controller` 挂载于高物理地址窗口 `0x0000_0010_0000_0000`（64 GiB 译码窗口，默认容量 `MEMORY_BYTES = 2 GiB`，上限 `MAX_MEMORY_BYTES = 16 GiB`）。内部采用稀疏关联数组 `sparse_mem[longint unsigned]`（以 64 位字索引 `address_offset >> 3` 为键）按需分配仿真内存，未写地址默认读零，避免宿主机一次性分配数 GiB 空间。

控制器内建 8 Bank（`BANK_COUNT = 8`，`BANK_BITS = 3`）、8 KiB 行宽（`ROW_BYTES = 8192`，`ROW_SHIFT = 13`）的开放页（Open-Page）时序模型，地址交织切片规则如下：
- 窗口相对偏移：`offset = addr - 64'h0000_0010_0000_0000`；
- 行内列偏移：`offset[12:0]`（8 KiB 行空间）；
- Bank 索引：`bank = offset[15:13]`（相邻 8 KiB 区间自动交织落入相邻 Bank）；
- Row 索引：`row = offset[63:16]`。

在默认时序参数 `ENABLE_DDR_TIMING = 1`、`DDR_T_RCD = 6`、`DDR_T_CL = 6`、`DDR_T_RP = 6`、`DDR_T_CCD = 2` 下，首拍访问延迟与后续突发节拍间隔由 Bank 行状态决定：

1. **事务一（空闲 Bank 激活与 4 拍突发）**：读取 `64'h0000_0010_0000_0000`（`ARLEN = 3`，4 拍突发）。计算得 `offset = 0x0`，`bank = 3'd0`，`row = 0`。初始 Bank 0 处于关闭态（`bank_open_q[0] = 0`），首拍延迟为 `tRCD + tCL = 6 + 6 = 12` 拍，同时打开 Bank 0 的第 0 行；后续 3 拍按列间隔 `tCCD = 2` 拍依次输出，共附加 `3 × 2 = 6` 拍，整笔 4 拍读突发自 `AR` 握手至末拍返回总耗时 18 拍。
2. **事务二（同行命中）**：读取 `64'h0000_0010_0000_0100`（单拍）。计算得 `offset = 0x100`，`bank = 3'd0`，`row = 0`。命中已打开的 Bank 0 第 0 行，无需预充电与行激活，首拍延迟缩短至 `tCL = 6` 拍。
3. **事务三（同 Bank 行冲突）**：读取 `64'h0000_0010_0001_0000`（单拍）。计算得 `offset = 0x1_0000`，`bank = offset[15:13] = 3'd0`，`row = offset[63:16] = 1`。与 Bank 0 当前打开的第 0 行发生冲突，控制器需依次执行预充电、新行激活与列读，首拍延迟为 `tRP + tRCD + tCL = 6 + 6 + 6 = 18` 拍，并将 `bank_row_q[0]` 更新为 `1`。若改为访问相邻 8 KiB 地址 `64'h0000_0010_0000_2000`（`bank = 3'd1`、`row = 0`），则因 Bank 交织落入 Bank 1 而避免与 Bank 0 冲突。

## 6.8 AXI2APB 桥接、外设子系统与中断控制

### 6.8.1 AXI2APB 两拍协议桥接与双外设平台

`axi2apb` 桥接器挂载于 `OM0_AXI` 从端口（标准平台基址 `0x8400_0000`，`JYD_PLATFORM` 为 `0x8020_0000`，窗口 1 MiB），内部由共享 APB 主状态机（`IDLE -> SETUP -> ACCESS`）与独立的 AXI 写状态机（`WRITE_*`）、AXI 读状态机（`READ_*`）协同工作，将 AXI4 单拍或突发事务拆解为标准 APB3 两拍传输序列：第一拍进入 `SETUP` 阶段拉高对应槽位的 `PSEL` 并保持 `PENABLE = 0`；第二拍进入 `ACCESS` 阶段拉高 `PENABLE = 1`，待目标外设返回 `PREADY = 1` 后采样 `PRDATA` 与 `PSLVERR` 并转回 AXI 响应通道。

桥接器依据 `addr[14:12]` 将 1 MiB 外设窗口译码为 8 个 4 KiB 槽位，具体挂载形态由编译期平台宏选择。表 6-5 列出标准外设子系统（`perip_top`）的 8 槽位映射与引脚复用关系：

| APB 槽位 | 相对偏移范围 | 外设模块 | 默认使能 | 功能与引脚复用说明 |
| :--- | :--- | :--- | :---: | :--- |
| `PSEL[0]` | `0x00000` – `0x00FFF` | 高级定时器（`apb_adv_timer`） | 否 | 产生 4 路定时事件与 16 路 PWM，PWM 复用到 `GPIO0[0:15]` |
| `PSEL[1]` | `0x01000` – `0x01FFF` | SPI 主控制器 | 否 | 时钟、4 路片选与 4 路双向数据复用到 `GPIO0[22:30]`，支持 QPI 启动 |
| `PSEL[2]` | `0x02000` – `0x02FFF` | I2C0 控制器 | 否 | 开漏时钟与数据线复用到 `GPIO0[18:19]` |
| `PSEL[3]` | `0x03000` – `0x03FFF` | I2C1 控制器 | 否 | 开漏时钟与数据线复用到 `GPIO0[20:21]` |
| `PSEL[4]` | `0x04000` – `0x04FFF` | UART0 控制器 | 是 | 绑定顶层专用引脚 `uart0_rxd_i` / `uart0_txd_o`，不经 GPIO 复用 |
| `PSEL[5]` | `0x05000` – `0x05FFF` | UART1 控制器 | 否 | 收发引脚复用到 `GPIO0[16:17]` |
| `PSEL[6]` | `0x06000` – `0x06FFF` | GPIO0 控制器 | 是 | 32 位通用输入输出，`[30:0]` 由 `gpio0_iof` 控制外设复用，`[31]` 保留为纯 GPIO |
| `PSEL[7]` | `0x07000` – `0x07FFF` | GPIO1 控制器 | 否 | 32 位独立通用输入输出，不参与外设复用 |

所有未启用槽位在硬件上均固定绑定 `PREADY = 1'b1`、`PRDATA = 32'h0` 与 `PSLVERR = 1'b0`，防止软件误访造成 APB 死锁。在 `JYD_PLATFORM` 模式下，`jyd_perip_apb` 替代标准外设提供拨码开关（`SW0` 偏移 `0x00000`、`SW1` 偏移 `0x00004`）、按键（`KEY` 偏移 `0x00010`）、四位数码管（`SEG` 偏移 `0x00020`）、LED（`LED` 偏移 `0x00040`）以及运行于 `CNTCLK` 域的毫秒计数器（`CNT` 偏移 `0x00050`，写 `32'h8000_0000` 启动、写 `32'hffff_ffff` 停止），读取未定义偏移时统一返回调试特征值 `32'hdead_beef`。

### 6.8.2 外设中断汇聚与 CLINT/PLIC 响应流程

`perip_top` 将各外设中断信号按固定位序拼接为 11 位中断向量 `irq_vec[10:0]`（表 6-6），送入 PLIC（`0x0C00_0000`）完成使能门控、优先级比较与阈值仲裁后输出单一外部中断请求 `clint_ext_int_req`，连同 CLINT（`0x0200_0000`）内部定时中断与软件中断共同驱动处理器异常状态机。

| `irq_vec` 位域 | 对应外设中断源 | 关闭对应外设时的行为 |
| :--- | :--- | :--- |
| `irq_vec[3:0]` | `apb_adv_timer` 4 路定时事件 `timer_events[3:0]` | 固定绑定 `4'b0000` |
| `irq_vec[4]` | SPI 主控制器中断事件 `spi_events` | 固定绑定 `1'b0` |
| `irq_vec[5]` / `irq_vec[6]` | I2C0 中断 `i2c0_interrupt` / I2C1 中断 `i2c1_interrupt` | 固定绑定 `1'b0` |
| `irq_vec[7]` / `irq_vec[8]` | UART0 事件 `uart0_event` / UART1 事件 `uart1_event` | 固定绑定 `1'b0` |
| `irq_vec[9]` / `irq_vec[10]` | GPIO0 中断 `gpio0_interrupt` / GPIO1 中断 `gpio1_interrupt` | 固定绑定 `1'b0` |

![Alkaid SoC APB 两拍访问、PLIC 仲裁与 CLINT 中断跳转时序图](figures/soc_irq_apb_timing.png)

结合图 6-4 波形（假设全局中断使能 `mstatus.MIE = 1`、外部中断使能 `mie.MEIE = 1`，中断入口 `mtvec = 0x8000_0040`），APB 配置触发 UART0 中断并经 PLIC/CLINT 跳转至中断服务程序的逐拍流程如下：

1. **APB 两拍访问外设寄存器（T1 至 T2）**：T1 拍 `axi2apb` 进入 `SETUP` 阶段，拉高 `PSEL[4]` 且 `PENABLE = 0`；T2 拍进入 `ACCESS` 阶段拉高 `PENABLE = 1`，外设返回 `PREADY = 1` 完成寄存器配置。
2. **外设拉高中断与 PLIC 优先级仲裁（T3 至 T4）**：T3 拍 UART0 触发中断使 `irq_vec[7]` 拉高；T4 拍 PLIC 完成优先级与阈值仲裁，向 CLINT 输出外部中断请求 `clint_ext_int_req = 1`。
3. **CLINT 捕获中断、屏蔽提交与冲刷流水线（T5）**：T5 拍 CLINT 在空闲态捕获有效外部中断并拉高 `int_assert_o`，处理器核立即拉低 `core_commit_en` 屏蔽当拍提交与新指令发射，同时触发 `CU_FLUSH` 冲刷流水线。
4. **特权 CSR 三拍顺序写回（T6 至 T8）**：T6 至 T8 拍 CLINT 通过 `clint_we_o` 依次向控制状态寄存器写入 `mepc`（保存返回 PC）、`mstatus`（备份 `MIE` 至 `MPIE` 并关中断）与 `mcause`（写入机器模式外部中断原因码）。
5. **中断跳转与入口取指恢复（T9 至 T11）**：T9 拍 CLINT 置起单拍跳转脉冲 `int_jump_o`；T10 拍取指单元将 `pc_o` 切换至入口地址低 16 位 `0x0040`（`0x8000_0040`）并恢复提交使能；T11 拍存储器经 `M0_RDATA` 返回中断服务程序首条指令 `ISR0`。

## 6.9 关键接口信号汇总

表 6-7 汇总本章涉及的关键模块边界与内部控制信号，用于模块级集成检查与时序约束定位。

| 所属模块 | 信号名称 | 方向 | 位宽 | 功能描述 | 有效条件与暂停/复位行为 |
| :--- | :--- | :--- | ---: | :--- | :--- |
| `itcm_wrapper` | `itcm_req_i` / `itcm_gnt_o` / `itcm_rdata_o` | 输入 / 输出 / 输出 | 1 / 1 / 32 | IFU 直连取指请求、授权与返回指令数据 | `itcm_req_i = 1` 且 `axi_rd_force = 0` 时授权；复位后授权与读状态清零 |
| `itcm_wrapper` | `axi_rd_force` | 内部仲裁 | 1 | AXI4 后门读等待满 2 拍后置位的防饥饿强制授权信号 | `axi_rd_wait_cnt_q >= 2'd2` 时置高 1 拍，授权后计数器清零 |
| `dtcm_wrapper` | `dtcm_re_i` / `dtcm_we_i` / `dtcm_gnt_o` | 输入 / 输入 / 输出 | 1 / 1 / 1 | LSU 直连读写使能与恒高绝对优先授权信号 | `dtcm_gnt_o` 恒为 `1'b1`；直连写阻塞 AXI `S_AXI_WREADY`，直连读优先于 AXI 后门读 |
| `dtcm_wrapper` | `dtcm_axi_rd_busy_o` | 输出 | 1 | 纯寄存器驱动的 AXI4 后门读忙指示，抑制派遣级早期读 | 直接由 `axi_rd_want_q` 驱动；复位后清零，后门读活跃期间恒为 1 |
| `axi_lite_ro_cache` | `invalidate_i` | 输入 | 1 | 由 M1 写统一 SRAM 事务触发的指令缓存全表失效脉冲 | 高电平脉冲触发 `INV_CLEAR_ACTIVE -> INV_CLEAR_GUARD -> INV_READY` 扫描 |
| `axi_lite_rw_cache` | `S_AXI_*` / `M_AXI_*` | 双向 | AXI4-Lite 完整位宽 | 写通型 2 路组相联数据缓存上下游接口 | 仅缓存 `0x8000_0000` SRAM 窗口；写提交经 `M_AXI_BVALID` 触发，非可缓存地址直接透传 |
| `axi_full_pingpong` | `S_AXI_*` / `M_AXI_*` | 双向 | 5 通道完整位宽 | 基于移位队头双槽的 0/1/2 级可配置五通道弹性切片接口 | `out_valid_q`、`in_ready_q` 与 `slot0_q` 全寄存输出；复位后 `count_q = 0`、`in_ready_q = 1` |
| `axi_interconnect` | `m1_decerr_r_active_q` / `m1_decerr_w_active_q` | 内部状态 | 1 / 1 | M1 访问未映射地址时的读/写 `DECERR` 状态机标志 | 10 路地址译码全为 0 时置位，屏蔽全部从端准入并在完成突发后返回 `2'b11` |
| `npu_axi_master_boundary` | `S_AXI_*` / `M_AXI_*` | 双向 | 64 位数据、8→2 位 ID | 外部异构加速器主机 ID 映射、单写准入与五通道弹性切拍边界 | `ENABLE_NPU_AXI = 1` 且 64 位模式下启用；`write_admitted_q = 1` 期间暂停新 `S_AXI_AW` |
| `perip_top` | `irq_vec[10:0]` | 输出 | 11 | 11 路 APB 外设中断汇聚向量，送往 PLIC 优先级仲裁 | 高电平有效；未启用外设对应的中断位在编译期固定绑定 `1'b0` |
