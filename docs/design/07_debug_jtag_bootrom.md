[返回 SoC 系统级总索引](00_soc_system_overview.md)

# JTAG 调试子系统与 BootROM 引导机制详细设计文档

## 1. 子系统总体架构与复位域划分

Alkaid 处理器片上系统（SoC）的片上调试与冷启动子系统由 JTAG 调试模块顶层封装（`jtag_dm_top`）、处理器核 M1 与调试系统总线仲裁多路器（`axi_m1_dbg_mux`）以及片上只读引导存储器从设备（`bootrom_axi_slave`）三部分硬件模块共同构成，并配合片上 BootROM 引导固件（`bootrom.S`、`bootrom.c`）与宿主机 OpenOCD/GDB/Python 烧录工具链，实现片上运行控制、通用寄存器与控制状态寄存器读写、程序缓存注入、系统总线直接访存、QSPI Flash 冷启动加载以及经由 JTAG 接口的片外 Flash 在线烧录功能。

在 SoC 顶层（`alkaid_soc_top`）的复位网络设计中，调试子系统与业务系统采用相互独立的复位域划分：`jtag_dm_top` 仅接入外部上电复位信号 `rst_n`，而处理器核 `core_top`、总线仲裁多路器 `axi_m1_dbg_mux`、AXI4-Full 互联矩阵 `u_axi_interconnect`、片上存储器、`bootrom_axi_slave` 以及全部 APB 外设均接入组合复位信号 `soc_rst_n = rst_n & ~dm_ndmreset`。当外部调试器通过调试模块置位 `dmcontrol.ndmreset`（位 1）时，片上除调试模块之外的全部逻辑进入复位状态，调试链路与 JTAG 会话保持连接状态；配合 `resethaltreq` 标志，调试器可在释放 `ndmreset` 的同时令处理器核直接停留在复位后的首条指令处，完成冷启动断点调试。

![Alkaid JTAG 调试子系统、边界流水线与 M1 总线仲裁架构图](figures/jtag_dm_arch.png)

结合上图所示的数据与控制通路，外部 5 线 JTAG 引脚先接入处于独立上电复位域的 `jtag_dm_top`（内部由 `jtag_dtm` 过采样同步器、16 态 TAP 状态机、移位寄存器、DMI 事务状态控制与 `jtag_dm` 运行控制、抽象指令/程序缓存、SBA 引擎组成）；`jtag_dm` 一方面经 150 MHz 双向寄存切片与 `core_top` 内部 5 态调试状态机（`DBG_RUN`、`DBG_HALTING`、`DBG_HALTED`、`DBG_PROGBUF`、`DBG_RESUME_SYNC`）交互，并通过 `ndmreset_o` 复位除调试模块外的全片逻辑，另一方面将 SBA AXI4 主端（`S1`）与处理器核 M1 主端（`S0`）送入 `axi_m1_dbg_mux` 仲裁后汇入 `u_axi_interconnect` M1 入口，统一访问 ITCM（`0x0800_0000`，默认 128 KiB）、DTCM（`0x0900_0000`，默认 64 KiB）、片上主 SRAM（`0x8000_0000`，默认 256 KiB）、BootROM（`0x0001_0000`，4 KiB）、CLINT（`0x0200_0000`）、PLIC（`0x0C00_0000`）与 APB 外设窗口（`0x8400_0000`）。

子系统主要硬件配置参数与地址空间映射如下表所示：

| 模块名称 | 关键参数与地址常量 | 默认值 | 功能说明 |
| --- | --- | --- | --- |
| `jtag_dm_top` | `IDCODE_VALUE` | `32'h1E20_0A6D` | JTAG 器件标识码，最低位固定为 `1` |
| `jtag_dtm` | `ABITS` / `IR_BITS` | `7` / `5` | DMI 地址位宽为 7 位，指令寄存器位宽为 5 位 |
| `jtag_dm` | `datacount` / `progbufsize` | `2` / `4` | 提供 2 个抽象数据寄存器与 4 条 32 位程序缓存指令 |
| `axi_m1_dbg_mux` | `ID_WIDTH` / `ADDR_WIDTH` / `DATA_WIDTH` | 继承总线宏定义 | 合并处理器核 M1（S0）与 SBA 主端（S1）至互联 M1 |
| `bootrom_axi_slave` | `BOOTROM_BASE_ADDR` / `BOOTROM_ADDR_WIDTH` | `0x0001_0000` / `12` | 4 KiB 只读 AXI4-Full 从设备，支持单拍与突发读 |
| 片上 BootROM 固件 | `_bootrom_start` / `_bootrom_download_entry` | `0x0001_0000` / `0x0001_0F80` | 头部冷启动引导入口与尾部 JTAG 下载模式固定入口 |
| 片上 DTCM 邮箱 | `DL_MBOX_BASE` / `DL_MBOX_MAGIC` | `0x0900_3F00` / `0x444C4D42` | 位于 64 KiB DTCM 低 16 KiB 顶部（兼容最小 16 KiB DTCM 配置）的 JTAG Flash 下载控制邮箱 |
| 片外 QSPI Flash 分区 | `SOC_FLASH_APP_OFFSET` / `SOC_FLASH_APP_SIZE` | `0x00E0_0000` / `0x0020_0000` | 16 MiB Flash 末 2 MiB 应用分区，前 14 MiB 留给 FPGA 比特流 |

## 2. RISC-V 外部调试传输模块与跨时钟域同步机制

### 2.1 系统时钟域过采样同步与单时钟域实现

`jtag_dtm` 模块遵循 RISC-V External Debug Support v0.13.2 规范与 IEEE 1149.1 JTAG 协议。为消除传统双时钟域方案中跨时钟域异步 FIFO 的复杂度以及下降沿触发器对静态时序分析与 FPGA 综合布线的影响，`jtag_dtm` 采用系统时钟 `clk` 域过采样架构：全部触发器统一在 `posedge clk` 上升沿采样，由外部异步复位 `negedge rst_n` 复位，模块内部不存在独立的 `TCK` 时钟树，也不存在 `negedge clk` 触发器。

输入同步电路对四路外部 JTAG 输入引脚分别执行多级寄存同步与边沿提取：

1. **TCK 三级同步与边沿检测**：`tck_sync_q[2:0]` 在每个 `clk` 上升沿移入 `jtag_tck_i`（复位初值为 `3'b000`），通过组合逻辑提取同步上升沿脉冲 `tck_rise = tck_sync_q[1] && !tck_sync_q[2]` 与下降沿脉冲 `tck_fall = !tck_sync_q[1] && tck_sync_q[2]`。
2. **TMS、TDI 与 TRST_N 两级同步**：`tms_sync_q[1:0]`（复位初值 `2'b11`）、`tdi_sync_q[1:0]`（复位初值 `2'b00`）与 `trst_n_sync_q[1:0]`（复位初值 `2'b00`）在同步两拍后输出 `tms_s`、`tdi_s` 与 `trst_n_s`，确保与 `tck_sync_q[1]` 处于同一采样节拍。
3. **标准 JTAG 边沿相位满足**：每当检测到 `tck_rise` 脉冲时，TAP 状态机依据 `tms_s` 推进状态，并在移位状态下采入 `tdi_s`；每当检测到 `tck_fall` 脉冲时，输出寄存器 `tdo_q` 在 `TAP_SHIFT_IR` 状态下更新为 `ir_shift_q[0]`，在 `TAP_SHIFT_DR` 状态下更新为 `dr_shift_q[0]`，其余状态输出 `1'b0`，从而在系统时钟频率明显高于外部 `TCK` 频率（典型比例不低于 4:1）的前提下满足 JTAG 协议对 TDO 在下降沿变化、上升沿稳定的建立与保持时序要求。当同步后的 `trst_n_s` 为低电平时，TAP 状态机与 DMI 事务状态立即同步复位至初始状态。

### 2.2 IEEE 1149.1 TAP 16 状态机与寄存器编码

`jtag_dtm` 完整实现了 IEEE 1149.1 标准的 16 状态测试访问端口（TAP）有限状态机，状态编码由 4 位枚举类型 `tap_state_e`（`4'h0` 至 `4'hF`）定义，覆盖 `TAP_TEST_LOGIC_RESET`、`TAP_RUN_TEST_IDLE`、7 个数据寄存器扫描状态（`SELECT_DR_SCAN -> CAPTURE_DR -> SHIFT_DR -> EXIT1_DR -> PAUSE_DR -> EXIT2_DR -> UPDATE_DR`）以及 7 个指令寄存器扫描状态（`SELECT_IR_SCAN -> CAPTURE_IR -> SHIFT_IR -> EXIT1_IR -> PAUSE_IR -> EXIT2_IR -> UPDATE_IR`）。在任意状态下，只要外部调试器持续拉高 `jtag_tms_i = 1` 并输入至少 5 个 `TCK` 上升沿，状态机即可无需依赖 `jtag_trst_n_i` 引脚而同步回到 `TAP_TEST_LOGIC_RESET`。在 `TAP_TEST_LOGIC_RESET` 状态下，`ir_reg_q` 自动装载为 `IR_IDCODE`；进入 `TAP_CAPTURE_IR` 状态时，`ir_shift_q` 装载固定值 `5'b00001`，符合 IEEE 1149.1 规范要求指令捕获最低两位为 `2'b01` 的链路检测约定。

模块支持 5 位指令寄存器（IR）译码的四个数据寄存器通道，具体编码与行为如下表所示：

| 指令名称 | 5 位 IR 编码 | 数据移位位宽 | `Capture-DR` 捕获内容 | `Update-DR` 触发动作 |
| --- | --- | --- | --- | --- |
| `IR_IDCODE` | `5'h01` | 32 位 | `IDCODE_VALUE`（默认 `32'h1E20_0A6D`） | 无写操作，只读识别器件 |
| `IR_DTMCS` | `5'h10` | 32 位 | `dtmcs_rdata` 状态字 | 写 `bit[16]` 清零黏滞错误；写 `bit[17]` 同时中止在途 DMI 事务 |
| `IR_DMI` | `5'h11` | 41 位 | `{dmi_req_addr_q, resp_data, resp_op}` | 当 `op` 为 `2'b01`（读）或 `2'b10`（写）时发起 DMI 请求 |
| `IR_BYPASS` | `5'h1F`（及未定义编码） | 1 位 | `dr_shift_q[0] = 1'b0` | 单比特直通旁路，用于多器件菊花链级联 |

`DTMCS`（Debug Transport Module Control and Status）寄存器的 32 位位域定义如下：

| 位域范围 | 字段名称 | 读出值或属性 | 功能说明 |
| --- | --- | --- | --- |
| `[31:18]` | 保留位 | `14'd0` | 固定读出为 0 |
| `[17]` | `dmihardreset` | 读 0，写 1 生效（W1C） | 清零 `sticky_dmistat_q` 与 `dmi_resp_op_q`，并强行清除 `dmi_busy_q` 与 `dmi_req_valid_q` |
| `[16]` | `dmireset` | 读 0，写 1 生效（W1C） | 清零黏滞状态 `sticky_dmistat_q` 与 `dmi_resp_op_q`，不中止正在执行的事务 |
| `[15]` | 保留位 | `1'b0` | 固定读出为 0 |
| `[14:12]` | `idle` | `3'd3` | 建议调试器在两次 DMI 扫描之间于 `Run-Test-Idle` 停留 3 个 `TCK` 周期 |
| `[11:10]` | `dmistat` | `sticky_dmistat_q` | 反映最近一次黏滞 DMI 状态：`2'b00` 为正常，`2'b11` 为忙错误（`DMI_RESP_BUSY`） |
| `[9:4]` | `abits` | `6'd7` | 声明 DMI 地址域位宽为 7 位 |
| `[3:0]` | `version` | `4'd1` | 声明符合 RISC-V Debug Spec v0.13 传输层协议 |

### 2.3 DMI 41 位移位帧与黏滞忙状态控制

41 位 `DMI` 数据移位寄存器按高位到低位依次排列为：`dr_shift_q[40:34]`（7 位地址 `address`）、`dr_shift_q[33:2]`（32 位数据 `data`）与 `dr_shift_q[1:0]`（2 位操作码或状态码 `op`）。

在系统时钟 `clk` 的每个上升沿，`jtag_dtm` 独立监视与 `jtag_dm` 之间的内部 DMI 握手信号：当 `dmi_req_valid_q && dmi_req_ready_i` 成立时撤销请求有效信号；当 `dmi_busy_q && dmi_resp_valid_i` 成立时清除忙标志 `dmi_busy_q`，锁存返回数据 `dmi_resp_data_i` 与返回状态 `dmi_resp_op_i`。若主机在前一笔 DMI 事务尚未返回响应时过早进入 `TAP_CAPTURE_DR` 或在 `TAP_UPDATE_DR` 发起新读写，硬件将锁存黏滞状态 `sticky_dmistat_q <= 2'b11`（`DMI_RESP_BUSY`），并在后续捕获阶段持续返回忙状态码且拒绝受理新请求，直至主机向 `DTMCS` 写入 `dmireset` 或 `dmihardreset` 解除错误。

## 3. RISC-V 调试模块寄存器体系与 150 MHz 流水化优化

### 3.1 DMI 寄存器地址空间与运行控制机制

`jtag_dm` 实现 RISC-V Debug Spec v0.13.2 单核调试模块，`dmi_req_ready_o` 恒为 `1'b1`，对每笔合法 DMI 读写请求在 1 个系统时钟周期内返回 `dmi_resp_valid_o` 与 `DMI_RESP_OK`（`2'b00`）。模块支持的 DMI 寄存器完整映射如下表所示：

| DMI 地址 | 寄存器名称 | 读写属性 | 主要位域与功能说明 |
| --- | --- | --- | --- |
| `7'h04` | `data0` | 读写 | 抽象指令第 0 个 32 位数据缓冲；抽象指令忙时写入会置位 `cmderr = 1` |
| `7'h05` | `data1` | 读写 | 抽象指令第 1 个 32 位数据缓冲 |
| `7'h10` | `dmcontrol` | 读写 | `[31] haltreq`、`[30] resumereq`、`[28] ackhavereset`、`[3] setresethaltreq`、`[2] clrresethaltreq`、`[1] ndmreset`、`[0] dmactive` |
| `7'h11` | `dmstatus` | 只读 | `[22] impebreak=1`、`[19:18] all/anyhavereset`、`[17:16] all/anyresumeack`、`[13:12] all/anyunavail`、`[11:10] all/anyrunning`、`[9:8] all/anyhalted`、`[7] authenticated=1`、`[3:0] version=2` |
| `7'h12` | `hartinfo` | 只读 | `[23:20] nscratch=2`（对应 `dscratch0/dscratch1`），其余字段为 0 |
| `7'h16` | `abstractcs` | 读写 | `[28:24] progbufsize=4`、`[12] busy`、`[10:8] cmderr`（写 1 清零）、`[3:0] datacount=2` |
| `7'h17` | `command` | 只写 | 触发抽象指令执行，含 `cmdtype[31:24]`、`aarsize[22:20]`、`postexec[18]`、`transfer[17]`、`write[16]`、`regno[15:0]` |
| `7'h18` | `abstractauto` | 只读 | 固定返回 `32'd0`（未启用自动重执行） |
| `7'h20..7'h23` | `progbuf0..3` | 读写 | 4 条 32 位 RISC-V 程序缓存指令，复位初值均为 `nop`（`32'h0000_0013`） |
| `7'h38` | `sbcs` | 读写 | `[31:29] sbversion=1`、`[22] sbbusyerror`（W1C）、`[21] sbbusy`、`[20] sbreadonaddr`、`[19:17] sbaccess`、`[16] sbautoincrement`、`[15] sbreadondata`、`[14:12] sberror`（W1C）、`[11:5] sbasize=32`、`[2:0] sbaccess32/16/8=3'b111` |
| `7'h39` | `sbaddress0` | 读写 | 32 位 SBA 系统总线物理地址；若 `sbreadonaddr=1` 则写入时自动触发读事务 |
| `7'h3C` | `sbdata0` | 读写 | 32 位 SBA 数据寄存器；写入触发写事务，若 `sbreadondata=1` 则读取后自动触发下一笔读事务 |

在运行控制逻辑上，`dmcontrol.dmactive`（位 0）作为调试模块的使能开关：当写入 `dmactive = 0` 时，模块对内部控制状态（`ndmreset_q`、`haltreq_q`、`resethaltreq_q`、`resumeack_q`、`cmderr_q`、`abs_state_q`、`abs_rd_wait_q`、`sbbusyerror_q`、`sberror_q`）执行软复位，并忽略除 `dmcontrol` 之外的所有 DMI 写操作。当 `dmactive = 1` 时：

- 写入 `resumereq = 1` 且 `haltreq = 0` 会清除 `resumeack_q` 并向处理器核发出 1 拍 `resume_req_pulse_q` 脉冲，待处理器核返回 `core_resume_ack_i` 后重新置位 `resumeack_q`。
- `ndmreset_q` 拉高期间，`havereset_q` 被置位且 `resumeack_q` 被清除，`dmstatus` 同步将 `allunavail/anyunavail` 置 `1` 并屏蔽 `running/halted` 标志；复位释放后，调试器通过写 `ackhavereset = 1`（位 28）清除 `havereset_q`。
- 写入 `setresethaltreq = 1`（位 3）置位 `resethaltreq_q`，写入 `clrresethaltreq = 1`（位 2）将其清零，该信号在处理器核复位瞬间直接决定 `core_top` 的初始调试状态为 `DBG_HALTED` 还是 `DBG_RUN`。

### 3.2 抽象指令、程序缓存与 150 MHz 边界流水化优化

抽象指令引擎仅在处理器核处于暂停态（`core_halted_i = 1`）且 `cmderr_q == 3'd0` 时接受 `command` 写入，否则分别置位 `CMDERR_HALTRESUME`（`3'd4`）或保持已有错误码；若正在执行抽象指令期间收到对 `data0/1`、`abstractcs`、`command` 或 `progbuf0..3` 的写操作，则置位 `CMDERR_BUSY`（`3'd1`）。模块支持 `cmdtype = 8'h00`（Access Register）与 32 位访问宽度（`aarsize = 3'd2`），地址空间划分为两类：

- **通用寄存器（GPR）**：`regno` 位于 `16'h1000` 至 `16'h101F`（`abs_cmd_q[15:5] == 11'h080`），低 5 位直接索引处理器核通用寄存器堆 `x0` 至 `x31`。
- **控制状态寄存器（CSR）**：`regno` 位于 `16'h0000` 至 `16'h0FFF`（`abs_cmd_q[15:12] == 4'h0`），低 12 位索引机器模式 CSR 与 4 个调试专用 CSR（`dcsr = 0x7B0`、`dpc = 0x7B1`、`dscratch0 = 0x7B2`、`dscratch1 = 0x7B3`）。
- **程序缓存（Program Buffer）**：当 `command[18]`（`postexec`）为 `1` 且前述寄存器传输无错误时，模块在完成寄存器传输后发出 1 拍 `dbg_progbuf_run_q` 脉冲并进入 `ABS_PROGBUF` 状态。处理器核内部调试状态机由 `DBG_HALTED` 切入 `DBG_PROGBUF`，屏蔽常规取指并依次发射 `progbuf0` 至 `progbuf3` 中的 4 条指令，在第 4 条指令后由硬件自动追加隐式 `ebreak`（`32'h0010_0073`，对应 `dmstatus.impebreak = 1`）。例如，当调试器将 `addi x6, x0, 0x55`、`lui x5, 0x80002`、`sw x6, 0x100(x5)` 与 `nop` 依次写入 `progbuf0..3` 并写入 `command = 0x0024_0000`（`transfer = 0, postexec = 1`）时，处理器核在暂停态下不改写 `dpc` 即可完成向 SRAM 地址 `0x8000_2100` 写入 `0x55`，遇到隐式 `ebreak` 后回到 `DBG_HALTED` 并拉高 `dbg_progbuf_done_i` 通知 `jtag_dm` 返回 `ABS_IDLE`。

在面向 150 MHz FPGA 时序收敛的优化（提交 `c77cf5f5`）中，原有 `jtag_dm` 直接组合连接至 `core_top` 内部通用寄存器堆与 CSR 多路选择器的长路径成为高频时序瓶颈。为此，设计在 `core_top` 与 `jtag_dm` 之间引入双向边界流水线切片，并对抽象指令状态机实施周期对齐：

1. **处理器核侧双向 1 拍寄存切片**：`core_top` 在 `ENABLE_JTAG_DM` 生成块中对所有 `DM -> Core` 输入信号（`dbg_halt_req_i`、`dbg_resume_req_i`、`dbg_gpr_we/addr/wdata_i`、`dbg_csr_we/addr/wdata_i`、`dbg_progbuf_run_i` 与 `dbg_progbuf0..3_i`）插入 1 级输入触发器（仅 `dbg_resethaltreq_i` 保持直连异步复位分支以确保复位拍即刻生效），同时对 `Core -> DM` 输出信号（`dbg_halted_q`、`dbg_gpr_rdata_q`、`dbg_csr_rdata_q`）插入 1 级输出触发器，切断 `jtag_dm` 与处理器核内部通用寄存器堆之间的跨模块组合路径。
2. **`jtag_dm` 抽象读两拍等待状态（`ABS_RD_WAIT`）**：由于寄存器读请求自 `jtag_dm` 发出地址起，需经历 1 拍 `core_top` 输入寄存与 1 拍 `core_top` 读数据输出寄存，返回数据滞后地址 2 个时钟周期。`jtag_dm` 将抽象指令状态机扩展为四态（`ABS_IDLE`、`ABS_RD_WAIT`、`ABS_EXEC`、`ABS_PROGBUF`），并增设 2 位计数器 `abs_rd_wait_q`：
   - 受理读操作（`transfer = 1` 且 `write = 0`）时，在 `DM_COMMAND` 写入当拍即驱动 `dbg_gpr_addr_q` 与 `dbg_csr_addr_q`，并将状态置为 `ABS_RD_WAIT`、`abs_rd_wait_q <= 2'd1`。
   - 状态机在 `ABS_RD_WAIT` 停留 2 拍（`abs_rd_wait_q` 由 `1` 递减至 `0` 后转入 `ABS_EXEC`），随后在 `ABS_EXEC` 拍准确采样已经稳定在输出寄存切片上的 `dbg_gpr_rdata_i` 或 `dbg_csr_rdata_i` 并写入 `data0_q`。
   - 受理写操作（`write = 1`）或纯程序缓存执行（`transfer = 0, postexec = 1`）时，无需等待读回数据，直接由 `ABS_IDLE` 进入 `ABS_EXEC`，与写使能同拍送出目标地址与写数据。

### 3.3 系统总线访问主控引擎（SBA）

系统总线访问（System Bus Access，SBA）引擎允许调试器在不暂停处理器核或不借用指令执行流水线的前提下，直接作为 AXI4-Full 主端读写片上 ITCM、DTCM、SRAM、BootROM、APB 外设以及 CLINT/PLIC 寄存器。

SBA 引擎支持 8 位（`sbaccess = 3'd0`）、16 位（`sbaccess = 3'd1`）与 32 位（`sbaccess = 3'd2`）三种数据宽度（默认 `3'd2`），若软件配置大于 `3'd2` 的宽度，触发访问时会立即置位 `sberror_q <= SBERR_UNSUPPORTED`（`3'd4`）。引擎内部维护五态 AXI4 主端状态机：

- **写事务路径（`SBA_IDLE -> SBA_WR_ADDR -> SBA_WR_RESP -> SBA_IDLE`）**：主机写入 `sbdata0` 时锁存目标地址 `sbaddress0_q`、写数据与访问宽度，进入 `SBA_WR_ADDR` 并发出单拍突发（`AWLEN = 8'd0`、`AWBURST = 2'b01`、`WLAST = 1'b1`）。模块根据 `sba_tx_size_q` 与地址低两位 `sba_tx_addr_q[1:0]` 自动生成字节写掩码 `sba_wstrb_32` 并复制对齐写数据 `sba_wdata_32`（例如 8 位写复制 4 份字节数据，16 位写复制 2 份半字数据）。`sba_aw_done_q` 与 `sba_w_done_q` 独立记录地址通道与数据通道的握手完成情况，两者均握手后进入 `SBA_WR_RESP` 等待 `SBA_AXI_BVALID`。若返回非 `OKAY` 响应（`SBA_AXI_BRESP != 2'b00`），则置位 `sberror_q <= SBERR_BADADDR`（`3'd2`）；若响应正常且 `sbautoincrement_q = 1`，则自动按 1/2/4 字节步长递增 `sbaddress0_q`。
- **读事务路径（`SBA_IDLE -> SBA_RD_ADDR -> SBA_RD_DATA -> SBA_IDLE`）**：在 `sbreadonaddr = 1` 时写 `sbaddress0`，或在 `sbreadondata = 1` 时读 `sbdata0`，均会触发一次单拍读事务。`SBA_RD_ADDR` 完成 `AR` 通道握手后进入 `SBA_RD_DATA` 等待 `SBA_AXI_RVALID`。数据返回后，组合移位电路 `sba_rdata_extracted` 按访问宽度与地址低两位将有效字节或半字右移对齐至低位并零扩展存入 `sbdata0_q`；若响应正常且启用地址自增，则同步推进 `sbaddress0_q`。
- **忙冲突保护**：在 `sbbusy = (sba_state_q != SBA_IDLE)` 为高期间，任何对 `sbaddress0` 的写操作或对 `sbdata0` 的读写操作都会置位黏滞错误位 `sbbusyerror_q`，且在 `sbbusyerror_q` 或 `sberror_q` 未通过写 `sbcs` 清零前禁止发起新的总线事务。

## 4. 处理器核 M1 与调试 SBA 总线仲裁与隔离机制

### 4.1 2:1 仲裁架构与五通道单拍寄存切片

在片上互联拓扑中，处理器核的数据访存主端（M1）与 `jtag_dm` 的 SBA 主端通过 `axi_m1_dbg_mux` 合并后接入 `u_axi_interconnect` 的 M1 入口。为在不增加处理器核访存延迟且不劣化 150 MHz 关键路径的前提下保证总线协议安全，`axi_m1_dbg_mux` 采用不对称双通道结构：

1. **S0（处理器核 M1）常规零周期直通路径**：常规运行期间 `arb_state_q` 处于 `ARB_S0`，预译码单比特寄存器 `s0_en_q = 1`、`grant_s1_q = 0`。处理器核的 `AW`、`W`、`AR` 地址数据信号直接经单级 2:1 选择器输出至下游 `M_AXI_*`，响应通道 `B` 与 `R` 直接由下游透传回 `S0_AXI_*`，不引入任何额外流水级延迟，仅对 `AWVALID/AWREADY` 与 `ARVALID/ARREADY` 施加单比特 `s0_en_q` 门控。
2. **S1（JTAG SBA）五通道单拍寄存切片**：针对调试低频访问特点，模块在 S1 侧为 `AW`、`W`、`AR` 三个请求通道与 `B`、`R` 两个响应通道分别配置了独立的 1 项寄存切片（`s1_aw_*_q`、`s1_w_*_q`、`s1_ar_*_q`、`s1_b_*_q`、`s1_r_*_q`）。`S1_AXI_AWREADY`、`S1_AXI_WREADY` 与 `S1_AXI_ARREADY` 分别仅由对应切片空标志 `!s1_*_valid_q` 驱动，与下游互联就绪信号解耦；`S1_AXI_BVALID` 与 `S1_AXI_RVALID` 则直接由响应切片寄存器输出，隔离 `jtag_dm` 与处理器核 M1 主通道之间的组合扇出与时序路径。

### 4.2 四态仲裁状态机与在途事务排空策略

`axi_m1_dbg_mux` 内部维护两个 4 位在途计数器 `s0_wr_cnt_q` 与 `s0_rd_cnt_q`，分别统计处理器核 M1 已经完成 `AW`/`AR` 握手但尚未收到 `B`/`RLAST` 响应的在途写事务数与读事务数，并在 `s0_idle = (s0_wr_cnt_q == 4'd0) && (s0_rd_cnt_q == 4'd0)` 成立时判定处理器核侧总线完全静默。仲裁状态机包含四个状态：

| 仲裁状态 | `s0_en_q` | `grant_s1_q` | 行为与跳转条件 |
| --- | :---: | :---: | --- |
| `ARB_S0` | `1` | `0` | 默认直通处理器核 M1；当 S1 请求切片非空（`s1_req_any`）时，若 `s0_idle && !s0_aw_fire && !s0_ar_fire` 则直接转入 `ARB_S1_WR`（写优先）或 `ARB_S1_RD`，否则转入 `ARB_DRAIN_S0` |
| `ARB_DRAIN_S0` | `0` | `0` | 屏蔽处理器核 M1 新的 `AW`/`AR` 请求，继续放行处理器核侧已有写数据 `W` 与响应 `B`/`R` 直至 `s0_idle` 成立，随后切换至 `ARB_S1_WR` 或 `ARB_S1_RD` |
| `ARB_S1_WR` | `0` | `1` | 将下游总线独占授予 S1 单笔写事务，直至下游返回 `M_AXI_BVALID` 并由 `s1_b_cap` 锁存入 S1 响应寄存切片后，立即返回 `ARB_S0` |
| `ARB_S1_RD` | `0` | `1` | 将下游总线独占授予 S1 单笔读事务，直至下游返回 `M_AXI_RVALID && M_AXI_RLAST` 并锁存入 S1 响应寄存切片后，立即返回 `ARB_S0` |

由于 S1 写事务的 `AW` 切片与 `W` 切片支持同拍各自独立握手接收，而下游 B/R 响应一经锁存至 S1 响应切片即释放总线控制权，处理器核 M1 在 `jtag_dm` 尚未消费响应的当拍即可重新获得总线使用权，避免了处理器核访存被低速调试逻辑长时间阻塞。

### 4.3 DMI 写事务触发 SBA 与仲裁排空时序分析

下图展示了宿主机经由 JTAG 向 `DM_SBDATA0`（`0x3C`）发起写操作，触发 `jtag_dm` 启动 SBA 写事务并经由 `axi_m1_dbg_mux` 排空处理器核侧在途事务后完成总线写入的周期级时序。

![JTAG DMI 写 SBDATA0 触发 SBA 写事务与 axi_m1_dbg_mux 排空仲裁时序图](figures/jtag_dmi_timing.png)

关键周期节拍对应关系如下：

1. **周期 1 至周期 2（TAP 更新与 DMI 请求发射）**：周期 1 在 `TAP_UPDATE_DR` 状态下检测到 `tck_rise = 1`，`jtag_dtm` 将 41 位移位寄存器中的地址 `0x3C`、操作码 `WR(2)` 与数据锁存入 DMI 请求寄存器；周期 2 进入 `TAP_RUN_TEST_IDLE`，拉高 `dmi_req_valid` 与 `dmi_busy_q`。
2. **周期 2 至周期 3（DMI 单拍应答与 SBA 启动）**：`jtag_dm` 在周期 2 受理 `DM_SBDATA0` 写请求，于周期 3 拉高 `dmi_resp_valid` 完成 DMI 应答（周期 4 清除 `dmi_busy_q`），同时 `sba_state_q` 进入 `SBA_WR_ADDR` 并同步拉高 `SBA_AXI_AWVALID` 与 `SBA_AXI_WVALID`。
3. **周期 3 至周期 5（S1 切片吸收与 S0 排空）**：由于 `axi_m1_dbg_mux` 的 S1 请求切片空闲，周期 3 当拍即完成 `S1` 侧 `AW`/`W` 握手，周期 4 `sba_state_q` 转入 `SBA_WR_RESP`、`s1_aw/w_valid_q` 置 `1`。此时处理器核 M1 仍有 1 笔在途事务（`s0_wr/rd_cnt_q = 1`），仲裁器于周期 5 切入 `ARB_DRAIN_S0` 并拉低 `s0_en_q` 阻止处理器核侧新请求。
4. **周期 6 至周期 11（S1 独占发射与响应回传）**：周期 6 处理器核侧在途事务返回，`s0_wr/rd_cnt_q` 归零；周期 7 仲裁器切入 `ARB_S1_WR` 并拉高 `grant_s1_q`，将 S1 切片中的 `AW`/`W` 发送至下游互联；周期 9 下游返回 `M_AXI_BVALID`，周期 10 响应被锁存入 `s1_b_valid_q`（向 `jtag_dm` 呈现 `SBA_BVALID`），同拍仲裁器立即恢复 `ARB_S0` 与 `s0_en_q = 1`；周期 11 `jtag_dm` 完成写响应处理并回归 `SBA_IDLE`。

## 5. BootROM 硬件从设备与片上引导固件机制

### 5.1 只读 BootROM 硬件从设备架构

`bootrom_axi_slave` 挂载于系统总线基地址 `0x0001_0000`（默认 `BOOTROM_ADDR_WIDTH = 12`，容量 4 KiB），由互联矩阵向 IFU 取指主端（M0）与数据/调试主端（M1）共同开放访问。该模块采用纯可综合 1 拍同步查表结构：

- **查表内容注入与双位宽拼装**：模块通过 `function automatic logic [31:0] bootrom_lookup_word(input logic [9:0] word_idx)` 包含由脚本自动生成的 `bootrom_rom_data.svh`（当前固化镜像大小为 3988 字节，共 997 个 32 位字，未定义地址默认返回 `nop = 32'h0000_0013`）。在编译阶段，当 `DATA_WIDTH == 32` 时以 `rom_addr12[11:2]` 直接查表；当 `DATA_WIDTH == 64` 时通过 `generate` 块以 `rom_addr12[11:3]` 并行查询高低两个相邻 32 位字拼装为 64 位数据。
- **零等待读突发状态机与进位链优化**：读通道包含 `R_IDLE` 与 `R_DATA` 两态。处于 `R_IDLE` 时接收 `S_AXI_ARVALID`，锁存事务标识 `ar_id_q`、突发长度 `ar_len_q`、突发类型 `ar_burst_q` 与单拍地址步长 `ar_step_q = 4'd1 << S_AXI_ARSIZE[1:0]`，同时在当拍完成首拍 ROM 查表并寄存至 `r_data_q`，次拍起进入 `R_DATA` 持续以每拍 1 字的零等待吞吐输出数据（固定返回 `AXI_RESP_OKAY = 2'b00`）。在 `INCR` 突发模式下，为缩短 150 MHz 下的地址递增关键路径，硬件将低 8 位加法 `ar_addr_lo_sum = {1'b0, ar_addr_q[7:0]} + {5'd0, ar_step_q}` 与高位进位选择拆分计算。
- **防总线挂起只读写响应通道**：虽然 BootROM 为只读存储器，模块仍实现了完整的三态写通道吸收状态机（`W_IDLE -> W_DATA -> W_RESP`）。收到写请求后锁存 `S_AXI_AWID` 与 `S_AXI_AWLEN`，接收并丢弃全部写数据拍直至 `S_AXI_WLAST` 或拍计数匹配，随后在 `W_RESP` 状态回显 `S_AXI_BID` 并返回 `AXI_RESP_SLVERR`（`2'b10`），避免非法写访问导致 AXI 总线死锁。

### 5.2 BootROM 存储空间布局与固件构建链

片上 BootROM 固件由汇编入口 `bootrom.S`、C 引导与下载主逻辑 `bootrom.c` 及链接脚本 `bootrom.lds` 组成，采用 `build_bootrom.sh` 以 `-march=rv32i_zifencei -mabi=ilp32 -mcmodel=medany -Os -nostdlib -ffreestanding` 选项编译，并在编译期自动从仓库根目录 `make.conf` 读取 `SOC_FLASH_APP_OFFSET`（默认 `0x00E0_0000`）注入宏 `BOOTROM_FLASH_BASE_ADDR`，随后将生成的 `bootrom.bin`（严格校验不超过 4096 字节）按小端序转换为 `bootrom_rom_data.svh`。

链接脚本 `bootrom.lds` 在 4 KiB ROM 空间（`0x0001_0000` 至 `0x0001_0FFF`）内规划了两个固定地址入口，并设置双条 `ASSERT` 防止代码段越界覆盖：

| ROM 地址区间 | 段名与入口符号 | 栈指针初始化 | 用途说明 |
| --- | --- | --- | --- |
| `0x0001_0000` 至 `0x0001_0F7F` | `.text.init`（`_bootrom_start`）与 `.text`/`.rodata` | `sp = 0x0900_4000`（64 KiB DTCM 低 16 KiB 边界） | 上电冷启动主入口，调用 `bootrom_main()` 完成 Flash 引导；返回后原地死循环 |
| `0x0001_0F80` 至 `0x0001_0FFF` | `.download_entry`（`_bootrom_download_entry`） | `sp = 0x0900_3F00`（DTCM 邮箱区下方） | JTAG 辅助 Flash 下载固定入口，调用 `bootrom_download_main()` 后执行 `ebreak` 返回暂停态 |

### 5.3 上电冷启动引导流程与 ALKB 镜像格式

Alkaid SoC 顶层通过启动源选择引脚 `boot_sel_i` 控制处理器复位向量：当 `boot_sel_i = 0` 时，处理器直接从片上指令紧耦合存储器（ITCM）基地址 `0x0800_0000` 取指执行；当 `boot_sel_i = 1` 时，处理器复位程序计数器指向 `PC_RESET_BOOTROM = 0x0001_0000`，进入片上 BootROM 冷启动引导流程。

![Alkaid BootROM 冷启动引导流程与尾部 JTAG Flash 下载流程](figures/bootrom_boot_flow.png)

对应上图左侧“路径 A：上电冷启动引导流程”，冷启动固件 `bootrom_main()` 按以下六个阶段完成片外 Micron MT25Q / N25Q QSPI NOR Flash 的初始化与应用加载：

1. **GPIO 引脚复用与 SPI 控制器复位**：向 `GPIO0_IOFCFG`（`0x8400_601C`）写入掩码 `0x7FC0_0000`，将 `gpio0[30:22]` 复用至 APB SPI 主控（基地址 `0x8400_1000`）；向 `SPI_STATUS` 写 `SPI_SWRST = 0x0010` 执行软复位，设置时钟分频 `SPI_CLKDIV = 2`。该分频系数使 `SCK` 半周期为 3 个系统总线周期（`SCK = HCLK / 6`），以留足 `apb_gpio` 内部两级输入同步触发器（`r_gpio_sync0 -> r_gpio_sync1`）的采样建立余量。
2. **双模式 Flash 软件复位**：为确保无论 Flash 上电或热重启前处于 4-4-4 QPI 模式还是标准 1-1-1 SPI 模式均能可靠恢复，固件先以 QPI 模式（`SPI_START_QWR_CS0 = 0x0108`）发送复位使能 `0x66` 与复位命令 `0x99`，再以标准 1-1-1 模式（`SPI_START_WR_CS0 = 0x0102`）重复发送 `0x66` 与 `0x99`，随后循环发送 `0x05`（读状态寄存器）轮询直至写忙位 `WIP`（位 0）清零。
3. **切换 4-4-4 QPI 快速读取模式**：在默认编译开关 `BOOTROM_USE_QPI = 1` 下，固件向 Flash 发送 `0x35`（Enter 4-4-4 Quad I/O Mode），后续读操作统一使用 `0xEB`（Quad I/O Fast Read，24 位地址，默认 `BOOTROM_QPI_DUMMY_CYCLES = 10` 拍空周期，`SPI_START_QRD_CS0 = 0x0104`），冷启动读取吞吐率较 1-1-1 模式提升至 4 倍。
4. **读取并校验 ALKB 镜像头**：固件在统一配置偏移 `BOOTROM_FLASH_BASE_ADDR = 0x00E0_0000`（16 MiB Flash 末 2 MiB 起始地址）读取 32 字节（8 个 32 位字）的 `ALKB` 镜像头。因为 SPI 接收 FIFO 按大端字节序组装接收数据，固件对每个读出字执行 `bswap32()` 转换为 RISC-V 小端序，随后校验魔数字段 `hdr[0]` 是否等于 `0x414C4B42`（ASCII 字符 `'A','L','K','B'`）；若魔数不匹配，固件进入原地死循环等待调试介入。
5. **按段描述符循环搬运至目标存储器**：固件遍历 `seg_count = hdr[3]` 个段描述符（位于镜像内偏移 `0x20 + 16 * i`），提取段偏移 `flash_off`、目标物理地址 `dst_addr` 与搬运字节数 `load_size`。当 `load_size != 0` 时，调用 `spi_read_to_mem()` 按单次最大 32 字节（`SPI_CHUNK_WORDS = 8`，小于 SPI 控制器深度为 10 的 RXFIFO）循环读取 Flash 并写入目标 ITCM、DTCM 或片上 SRAM；目标地址 4 字节对齐时采用 32 位整字写入并处理尾部不足 4 字节的余数，非对齐时采用逐字节写入。
6. **退出 QPI 模式、屏障同步与入口跳转**：全部段搬运完毕后，固件在 QPI 模式下发送 `0xF5`（Exit QPI Mode）将 Flash 恢复至标准 1-1-1 模式并清零 `SPI_SPIDUM`，确保用户应用驱动接管时外设处于确定状态；随后依次执行 `fence` 与 `fence.i` 指令完成数据写回与指令通路同步，最后通过函数指针 `entry_fn()` 跳转至 `entry_pc = hdr[2]` 启动目标程序。

由 `deps/tools/pack_qspi_image.py` 生成的 ALKB 镜像格式（小端序，各段载荷 32 字节对齐）如下表所示：

| 区域 | 镜像内字节偏移 | 长度 | 字段定义与说明 |
| --- | --- | --- | --- |
| 镜像头（32 字节） | `0x00` | 4 字节 | `magic = 0x414C4B42`（`"ALKB"` 标识） |
| 镜像头 | `0x04` | 4 字节 | `version = 1`（格式版本号） |
| 镜像头 | `0x08` | 4 字节 | `entry_pc`（ELF 入口地址，如 `0x0800_0000`） |
| 镜像头 | `0x0C` | 4 字节 | `seg_count`（`p_filesz > 0` 的 `PT_LOAD` 段数量） |
| 镜像头 | `0x10` | 4 字节 | `crc32`（覆盖描述符表与对齐后段载荷的 IEEE CRC32 校验和） |
| 镜像头 | `0x14..0x1F` | 12 字节 | `reserved[3] = {0, 0, 0}` |
| 段描述符表 | `0x20 + 16*i` | 每项 16 字节 | `[+0x0] flash_off`（32 字节对齐）、`[+0x4] dst_addr`、`[+0x8] load_size`、`[+0xC] flags` |
| 段载荷区 | `align_up(0x20 + 16*seg_count, 32)` 起 | 逐段 32 字节对齐 | 各 `PT_LOAD` 段二进制载荷，段尾补零至 32 字节边界 |

### 5.4 尾部 JTAG Flash 下载模式与 DTCM 邮箱协议

对应图 `bootrom_boot_flow.png` 右侧“路径 B：尾部 JTAG Flash 下载流程”，为了实现仿真环境与真实 FPGA/ASIC 硬件平台完全一致的片外 Flash 在线烧录，BootROM 尾部（`0x0001_0F80`）固化了专用的 JTAG 辅助下载固件 `bootrom_download_main()`。宿主机先暂停处理器核并通过 SBA 填好 SRAM 缓冲与 DTCM 邮箱，再配置 `dcsr.ebreakm = 1`、`dcsr.step = 0`、将 `dpc` 设为 `0x0001_0F80` 并向 `dmcontrol` 写入 `resumereq = 1` 恢复运行，从而精准切入下载入口。宿主机与下载固件之间通过位于 DTCM 顶部的 28 字节结构体邮箱 `dl_mailbox_t`（基地址 `0x0900_3F00`）交换控制参数与执行状态：

| 邮箱地址偏移 | 物理地址 | 字段名称 | 说明与合法编码 |
| --- | --- | --- | --- |
| `+0x00` | `0x0900_3F00` | `magic` | 协议魔数，必须写入 `0x444C4D42`（`'DLMB'`），否则返回 `0xE1` |
| `+0x04` | `0x0900_3F04` | `cmd` | `1: ERASE_4K`、`2: PROGRAM`、`3: VERIFY`、`4: READ_JEDEC`、`5: REBOOT` |
| `+0x08` | `0x0900_3F08` | `flash_addr` | 24 位 Flash 字节地址（固件自动屏蔽高 8 位） |
| `+0x0C` | `0x0900_3F0C` | `mem_addr` | 片上数据暂存区起始地址（脚本默认采用 SRAM `0x8000_1000`） |
| `+0x10` | `0x0900_3F10` | `length` | 擦除、编程或校验的字节长度 |
| `+0x14` | `0x0900_3F14` | `status` | `0: IDLE`、`1: BUSY`、`2: OK`、`0xE1: BAD_MAGIC`、`0xE2: BAD_CMD`、`0xE3: VERIFY_FAIL` |
| `+0x18` | `0x0900_3F18` | `result` | `READ_JEDEC` 返回 24 位 JEDEC ID；其余命令返回已完成字节数或首个校验失配偏移 |

下载固件每次启动时均先执行 `spi_init_and_reset_flash()` 使 Flash 回到标准 1-1-1 模式，再依据 `cmd` 执行对应原子操作：

- **`DL_CMD_ERASE_4K`（1）**：将起始地址向下对齐至 4 KiB 扇区边界，按 4096 字节步进循环发送写使能 `0x06` 与 4 KiB 扇区擦除命令 `0x20`，每次擦除后轮询状态寄存器 `WIP` 归零。
- **`DL_CMD_PROGRAM`（2）**：按页编程指令 `0x02` 分块写入；每个写块严格限制在 32 字节以内（不超过 SPI TXFIFO 深度 10 字）且自动截断至当前 256 字节 Flash 页尾（`page_rem = 256 - (cur_addr & 0xFF)`），杜绝页内回绕覆盖；装填 TXFIFO 时按大端字节序打包，尾部不足 4 字节处以 `0xFF` 填充。
- **`DL_CMD_VERIFY`（3）**：以 1-1-1 标准读指令 `0x03` 每次读回最多 32 字节并与 `mem_addr` 中的源数据逐字节比对，出现任意字节不符时立即将失配偏移写入 `result` 并置位 `status = 0xE3`。
- **`DL_CMD_READ_JEDEC`（4）**：发送 `0x9F` 读取 3 字节 JEDEC 器件标识并写入 `result`。
- **`DL_CMD_REBOOT`（5）**：置位 `status = 2` 后直接跳转至 `0x0001_0000` 重新执行冷启动。

除 `DL_CMD_REBOOT` 外，其余命令在 `bootrom_download_main()` 返回后由 `_bootrom_download_entry` 执行 `ebreak` 指令；由于宿主机提前置位了 `dcsr.ebreakm = 1`，处理器立即重新进入 JTAG 暂停态，宿主机即可通过 SBA 安全读回 `status` 与 `result` 并准备下一批数据块。

## 6. OpenOCD 远程调试与 JTAG Flash 烧录工作流

### 6.1 remote_bitbang 仿真桥接与 OpenOCD 配置

在 Verilator 硬件仿真环境中，测试平台 `tb_jtag_dm.cc` 实现了 OpenOCD 标准 `remote_bitbang` TCP 服务端（默认监听 `127.0.0.1:9824`），将 ASCII 字符指令映射为 `jtag_tck_i`、`jtag_tms_i`、`jtag_tdi_i`、`jtag_trst_n_i` 电平变化并返回 `jtag_tdo_o` 采样结果。

仓库配置文件 `deps/hardware-level/src/alkaid/debug/alkaid_openocd.cfg` 定义了完整的 OpenOCD 目标连接策略：

- **端口映射与环境变量覆写**：支持通过 `JTAG_RBB_HOST`、`JTAG_RBB_PORT`（默认 `9824`）、`OPENOCD_GDB_PORT`（默认 `3333`）、`OPENOCD_TELNET_PORT`（默认 `4444`）与 `OPENOCD_TCL_PORT`（默认 `6666`）按需配置多实例并行调试。
- **TAP 与 RISC-V 目标声明**：采用 `adapter driver remote_bitbang`，注册 5 位指令长度、期望标识码为 `0x1e200a6d` 的 TAP 节点 `alkaid.cpu`，并创建 RISC-V 调试目标。
- **访存优先级配置**：通过 `riscv set_mem_access sysbus progbuf abstract` 指令优先采用 SBA（`sysbus`）执行内存读写与镜像加载，仅在需要时回退至程序缓存或抽象指令；同时关闭虚拟地址转换（`riscv set_enable_virt2phys off`）并将命令与复位超时均设为 30 秒，以适配 RTL 级仿真速度。

### 6.2 Makefile 调试目标与三后端统一 Flash 烧录链

仓库顶层 `Makefile` 与 `make.conf` 为 JTAG 单元测试、OpenOCD+GDB 交互调试以及片外 Flash 烧录提供了统一入口：

| Make 目标 | 主要作用与典型调用方式 |
| --- | --- |
| `make jtag_test` | 编译并运行 `tb_jtag_dm` 自动化回归用例（`JTAG_CASE=all`） |
| `make jtag_sim` | 启动 Verilator `remote_bitbang` 仿真服务端（默认 `JTAG_RBB_START_HALTED=1`） |
| `make jtag_openocd` | 按 `alkaid_openocd.cfg` 启动 OpenOCD 调试服务，开放 GDB/Telnet/Tcl 端口 |
| `make jtag_gdb` | 启动 RISC-V GDB 并连接至 `localhost:3333`（可通过 `GDB_ELF` 指定符号文件） |
| `make jtag_openocd_gdb` | 联合启动仿真器、OpenOCD 与 GDB 交互调试会话 |
| `make jtag_flash_download` | 调用 `deps/tools/jtag_flash_download.py` 执行 ELF 自动打包与 Flash 烧录校验 |

`deps/tools/jtag_flash_download.py` 封装了仿真环境与实际硬件开发板共用的烧录流程，提供三种通信后端：

1. **`openocd-rpc`（默认后端）**：通过以 `0x1a` 为帧分隔符的 TCP 协议连接至已运行的 OpenOCD Tcl RPC 服务（默认 `127.0.0.1:6666`），加载 `alkaid_flash_download.tcl` 并调用 `alkaid_flash_download` 过程，仿真器与真实 FPGA 调试探针上的操作流程完全一致。
2. **`openocd-cli`**：单次启动 OpenOCD 执行烧录脚本并在完成后自动退出。
3. **`rbb`**：纯 Python 实现的 `remote_bitbang` 轻量客户端，直接通过 TCP `:9824` 发送 5 位 IR 与 41 位 DMI 扫描序列，无需宿主机安装 OpenOCD，适用于持续集成自动化验证。

无论选用何种后端，烧录工具均强制执行统一的分区边界保护（`validate_flash_range`）：将待烧录长度按 4 KiB 向上取整后，检查目标区间是否完全落在 `make.conf` 规定的末 2 MiB 应用分区 `[0x00E0_0000, 0x0100_0000)` 之内，拒绝覆盖前端 14 MiB 的 FPGA 比特流存储区（除非显式传入 `--allow-unsafe-flash-range`）。在分块烧录阶段，`alkaid_flash_download.tcl` 首先读取 JEDEC ID 并擦除目标扇区，随后将 ALKB 镜像按每块 16 KiB（可配置）通过 `load_image` 写入 SRAM 缓冲 `0x8000_1000`，依次通过邮箱触发 `PROGRAM`（命令 2）与 `VERIFY`（命令 3），待全部数据比特级校验通过后向 `dmcontrol`（`0x10`）先后写入 `0x0000_0003` 与 `0x0000_0001` 触发 `ndmreset`，驱动处理器从新烧录的 Flash 镜像冷启动。

## 7. 典型调试与引导操作实例

### 7.1 实例一：通过 DMI 暂停处理器并读取通用寄存器 x1 的完整事务序列

假设 JTAG TAP 处于 `Run-Test-Idle` 状态，系统时钟域已稳定运行，调试器目标为激活调试模块、暂停正在运行的 Alkaid 处理器核，并读取通用寄存器 `x1`（`ra`，返回地址寄存器）的 32 位数值。每笔 DMI 读写操作均需将 5 位指令寄存器 `IR` 切换为 `IR_DMI`（`5'h11`），然后执行两次 41 位 `DR` 扫描（第 1 次扫描在 `Update-DR` 发射请求，第 2 次扫描以 `op = 0` 在 `Capture-DR` 读回上一笔请求的响应数据与状态码）。41 位请求帧按 `{addr[6:0], data[31:0], op[1:0]}` 拼装：

| 步骤 | 操作目标 | DMI 地址 | 写入数据（32 位） | 41 位移位帧（十六进制） | 硬件响应与内部状态变化 |
| --- | --- | --- | --- | --- | --- |
| 1 | 激活 DM 并发出暂停请求 | `0x10` (`dmcontrol`) | `0x8000_0001` | `0x042_0000_0006` | `dmactive_q <= 1`、`haltreq_q <= 1`；经 `core_top` 1 拍输入切片驱动处理器核进入 `DBG_HALTING`，排空流水线后进入 `DBG_HALTED` 并置位 `dbg_halted_q` |
| 2 | 轮询确认处理器已暂停 | `0x11` (`dmstatus`) | `0x0000_0000`（读） | `0x044_0000_0001` | 再次扫描读回 `dmstatus`，检查位 9（`allhalted`）与位 8（`anyhalted`）均为 `1`，同时位 7（`authenticated`）为 `1`、`version = 2` |
| 3 | 撤除 `haltreq` 保持 `dmactive` | `0x10` (`dmcontrol`) | `0x0000_0001` | `0x040_0000_0006` | `haltreq_q <= 0`，处理器核维持在 `DBG_HALTED` 暂停态 |
| 4 | 发起抽象指令读取 `x1` | `0x17` (`command`) | `0x0022_1001` | `0x05C_0088_4006` | 字段解析：`cmdtype = 0x00`、`aarsize = 2`（32 位）、`postexec = 0`、`transfer = 1`、`write = 0`、`regno = 0x1001`（`x1`）。`jtag_dm` 立即驱动 `dbg_gpr_addr_q <= 5'd1`，状态机转入 `ABS_RD_WAIT`（`abs_rd_wait_q <= 2'd1`） |
| 5 | 硬件 150 MHz 流水线对齐（核内自动完成） | 无外部扫描 | 无 | 无 | 第 1 拍：`core_top` 输入切片锁存 `dbg_gpr_addr_q = 5'd1`；第 2 拍：通用寄存器堆读出 `x1` 并锁存入输出切片 `dbg_gpr_rdata_q`；第 3 拍：`jtag_dm` 转入 `ABS_EXEC` 采样 `dbg_gpr_rdata_i` 写入 `data0_q`，随后返回 `ABS_IDLE` |
| 6 | 查询抽象指令完成状态 | `0x16` (`abstractcs`) | `0x0000_0000`（读） | `0x058_0000_0001` | 读回 `0x0400_0002`（`progbufsize = 4`、`busy = 0`、`cmderr = 0`、`datacount = 2`），确认读取无误 |
| 7 | 读出 `x1` 寄存器数值 | `0x04` (`data0`) | `0x0000_0000`（读） | `0x010_0000_0001` | 41 位响应帧中 `data[33:2]` 返回 `x1` 的 32 位内容，`op[1:0] = 2'b00`（`DMI_RESP_OK`） |

### 7.2 实例二：上电后 BootROM 从 SPI Flash 偏移 0x00E0_0000 搬运应用镜像并跳转的逐阶段实例

假设目标板卡在启动前已通过 `make jtag_flash_download` 将一个包含两个 `PT_LOAD` 段的裸机应用程序打包为 ALKB 镜像并烧录至 16 MiB Micron QSPI Flash 的统一应用偏移 `0x00E0_0000` 处：

- **镜像头（Flash 地址 `0x00E0_0000` 至 `0x00E0_001F`）**：`magic = 0x414C4B42`、`version = 1`、`entry_pc = 0x0800_0000`、`seg_count = 2`。
- **段描述符 0（Flash 地址 `0x00E0_0020`）**：`flash_off = 0x0000_0040`、`dst_addr = 0x0800_0000`（ITCM 代码段）、`load_size = 0x0000_1200`（4608 字节）。
- **段描述符 1（Flash 地址 `0x00E0_0030`）**：`flash_off = 0x0000_1240`、`dst_addr = 0x0900_0000`（DTCM 初始化数据段）、`load_size = 0x0000_0104`（260 字节）。

系统将 `boot_sel_i` 拉高为 `1` 并释放复位后，硬件与固件逐阶段执行如下过程：

1. **复位取指与栈环境建立**：处理器核采样 `boot_sel_i = 1`，复位程序计数器初始化为 `0x0001_0000`。IFU 经由 AXI4-Full 互联矩阵向 `bootrom_axi_slave` 发起读请求，1 拍后返回 `bootrom_rom_data.svh` 索引 `10'd0` 处的指令（`lui sp, 0x09004`），将栈指针设为 `0x0900_4000`（64 KiB DTCM 低 16 KiB 边界），随后在索引 `10'd1` 处通过 `jal` 跳转进入 `bootrom_main()`。
2. **外设复用、时钟配置与 Flash 复位**：`bootrom_main()` 调用 `spi_init_and_reset_flash()`，向 `0x8400_601C` 写入 `0x7FC0_0000` 使能 SPI 引脚复用，向 `0x8400_1000` 写 `0x0010` 复位 SPI 控制器，向 `0x8400_1004` 写 `2` 设置 6 分频时钟；依次以 QPI 与 1-1-1 模式发送 `0x66`/`0x99` 复位命令并轮询状态寄存器 `0x05` 确认 `WIP = 0`。随后固件以 1-1-1 模式发送命令 `0x35`，使 Flash 进入 4-4-4 QPI 模式。
3. **读取镜像头与魔数校验**：调用 `spi_read_words(0x0, hdr, 8)` 计算实际 24 位 Flash 地址 `(0x00E0_0000 + 0x0) & 0x00FFFFFF = 0x00E0_0000`，向 `SPI_SPICMD` 写入 `0xEB00_0000`、向 `SPI_SPIADR` 写入 `0xE000_0000`（左移 8 位对齐高 24 位）、向 `SPI_SPILEN` 写入 `(256 << 16) | (24 << 8) | 8`、向 `SPI_SPIDUM` 写入 `10`，写 `SPI_STATUS = 0x0104` 启动 QPI 读。循环从 `SPI_RXFIFO` 读取 8 个字并经 `bswap32()` 转换字节序，验证 `hdr[0] == 0x414C4B42` 通过，获取 `entry_pc = 0x0800_0000` 与 `seg_count = 2`。
4. **搬运代码段至 ITCM（段 0）**：读取 Flash 地址 `0x00E0_0020` 处的 16 字节描述符 0，得到 `flash_off = 0x40`、`dst_addr = 0x0800_0000`、`load_size = 4608`。`spi_read_to_mem()` 将 4608 字节拆分为 144 个 32 字节（8 字）数据块，依次从 Flash 地址 `0x00E0_0040` 至 `0x00E0_123F` 经 QPI 读出，按 32 位整字写入 ITCM 地址 `0x0800_0000` 至 `0x0800_11FF`。
5. **搬运数据段至 DTCM（段 1）**：读取 Flash 地址 `0x00E0_0030` 处的描述符 1，得到 `flash_off = 0x1240`、`dst_addr = 0x0900_0000`、`load_size = 260`。固件拆分为 8 个 32 字节块与 1 个 4 字节尾块（共 9 次 QPI 读取），从 Flash 地址 `0x00E0_1240` 至 `0x00E0_1343` 搬运至 DTCM 地址 `0x0900_0000` 至 `0x0900_0103`。
6. **恢复 SPI 模式、访存同步与控制权移交**：两段均搬运完成后，固件以 QPI 写命令发送 `0xF5` 退出 4-4-4 模式并向 `SPI_SPIDUM` 写 `0`；随后执行 `fence` 确保所有对 ITCM 与 DTCM 的写事务全部写入片上存储器，执行 `fence.i` 冲刷取指流水线与指令缓存（如已启用 ICache）；最终执行间接跳转指令转入 `0x0800_0000`，开始运行应用程序。
