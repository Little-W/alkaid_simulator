[返回 SoC 系统级总索引](00_soc_system_overview.md)

# Alkaid 处理器取指单元与分支预测单元详细设计

## 1. 模块概述与流水线配置

Alkaid 处理器采用轻度乱序单发射、有限乱序完成的微架构，其取指前端由取指单元（Instruction Fetch Unit，IFU）与分支预测单元（Branch Prediction Unit，BPU）共同组成。IFU 负责维护当前取指程序计数器（Program Counter，PC），通过本地指令紧耦合存储器直连路由通道或外部高级可扩展接口（Advanced eXtensible Interface，AXI）读通道发起指令读取事务，按需对 RISC-V 压缩指令扩展（RISC-V Compressed，RVC）16 位指令流执行半字拆分、跨字拼接与组合解压，并将指令码、指令地址及分支预测结果经寄存器打拍送入下游指令译码单元（Instruction Decode Unit，IDU）。BPU 集成在 IFU 内部，提供轻量型分支预测器（`sbpu`）、增强型分支预测器（`enhanced_bpu`）以及关闭预测器三种静态编译配置，不同配置之间通过参数化生成块严格隔离，未启用的预测结构不会综合出额外硬件电路。

从功能划分上看，当前版本（同步至 `dev` 分支提交 `643b9466`）的 IFU 内部由六个子模块协同工作：程序计数器模块（`ifu_ifetch`）负责按固定优先级仲裁下一拍取指地址并执行字边界或半字边界检查；AXI4 取指主机（`ifu_axi_master`）负责管理最多两笔在途读请求、4 项合并环形 PC 缓存、2 项指令响应缓存以及跳转冲刷后的旧批次响应过滤；ITCM/AXI 取指路由器（`ifu_tcm_router`）位于取指主机与外部总线之间，根据地址窗口将命中指令紧耦合存储器（Instruction Tightly Coupled Memory，ITCM）的请求直接路由至单周期直连只读端口，其余请求透传至外部 AXI4-Full 总线，并严格维护跨通路保序；可选 RVC 压缩指令流整理器（`ifu_c_stream`）在启用压缩扩展时将 32 位总线取指字重组为对齐的 16 位或 32 位指令流；分支预测器（`enhanced_bpu` 或 `sbpu`）在取指前端提供跳转方向与目标地址预测，并接收来自执行单元（Execution Unit，EXU）的提交训练更新；IF/ID 流水线寄存级（`ifu_pipe`）负责锁存取指载荷、在输出侧完成 16 位压缩指令组合解压（`rvc_decompressor`）以及执行单拍延迟冲刷屏蔽。

Alkaid 处理器支持参数化的三级、四级与五级流水线配置，各配置在取指前端的流水级划分、寄存级位置与寄存器组织方面的差异如下：

- 五级流水线（包含 IF、ID、派遣、EX 与 WB 五个阶段）：`ifu_pipe` 位于取指输出端与译码单元之间。在关闭压缩扩展且启用任意分支预测器的五级配置下，`ifu_ifetch` 自动启用四组并行 PC 寄存结构，将中断入口与执行级通用跳转路径、分支预测路径、条件分支专用恢复路径以及暂停保持路径并行锁存，以缩短取指主循环的组合路径延迟。
- 四级流水线：`ifu_pipe` 仍位于取指输出端与译码单元之间，`ifu_ifetch` 采用单 PC 寄存器结构以降低寄存器面积开销，其余取指主机、ITCM/AXI 路由、压缩指令流整理与分支预测机制与五级配置保持一致。
- 三级流水线：`ifu_pipe` 直接承担 IF/EX 边界寄存职责，译码与派遣逻辑以组合方式衔接在其输出端之后，`ifu_ifetch` 同样采用单 PC 寄存器结构。

![IFU 与 BPU 内部架构图](figures/ifu_bpu_arch.png)

## 2. 编译参数与可配置特性

IFU 与 BPU 的功能裁剪、存储深度以及多表预测结构均由顶层编译参数控制。所有表项容量参数在预测器内部都会先规范化为不小于 2 的二次幂，以保证索引位宽稳定推导并避免综合位宽告警。在提交 `062b3e30` 中，增强型分支预测器已经裁剪跨流水级的外部全局历史寄存器（Global History Register，GHR）数据通路，原 `BPU_GHR_BITS` 参数不再出现在 `ifu` 与 `enhanced_bpu` 的参数列表中，改由 TAGE 内部维护的已跳转路径历史寄存器（Taken-Branch Path History Register，PHR）统一提供路径历史。各编译参数的默认值、合法范围与功能说明如下表所示。

| 参数名称 | 默认值 | 适用范围 | 功能说明 |
| --- | ---: | --- | --- |
| `PIPELINE_STAGES` | 5 | 3、4、5 | 指定处理器流水线级数；为 5 且关闭压缩扩展、启用任意 BPU 时在 `ifu_ifetch` 中开启四组并行 PC 寄存结构 |
| `ENABLE_RV64` | 0 | 0 或 1 | 使能 64 位指令集架构模式，控制 RVC 解压器中的 64 位专属压缩指令与函数调用识别规则 |
| `ENABLE_C` | 0 | 0 或 1 | 使能 RVC 16 位压缩指令扩展；关闭时裁剪 `ifu_c_stream` 与 `rvc_decompressor`，启用定宽取指优化 |
| `ENABLE_BPU_LEGACY` | 1 | 0 或 1 | 使能轻量型分支预测器（`sbpu`）；当 `ENABLE_BPU_ENHANCED` 为 1 时由增强型分支预测器替代 |
| `BPU_BHT_ENTRIES` | 32 | 二次幂（至少 2） | 轻量型分支预测器分支历史表（Branch History Table，BHT）表项数量 |
| `ENABLE_BPU_LOOP_PRED` | 1 | 0 或 1 | 使能循环预测器，同时适用于轻量型与增强型分支预测器 |
| `BPU_LOOP_ENTRIES` | 8 | 二次幂（至少 2） | 循环预测表项数量 |
| `BPU_LOOP_TAG_WIDTH` | 10 | 正整数 | 循环预测表标签位宽 |
| `BPU_LOOP_COUNT_WIDTH` | 5 | 正整数 | 循环周期计数与当前迭代计数位宽 |
| `ENABLE_BPU_CORR_PRED` | 1 | 0 或 1 | 使能轻量型分支预测器的局部相关预测器 |
| `BPU_CORR_HISTORY_ENTRIES` | 32 | 二次幂（至少 2） | 局部相关历史表与选择计数器表项数量 |
| `BPU_CORR_HISTORY_BITS` | 2 | 正整数 | 局部相关历史移位寄存器位宽（上限截断至模式历史表索引位宽） |
| `BPU_CORR_PHT_ENTRIES` | 128 | 二次幂（至少 2） | 局部相关模式历史表（Pattern History Table，PHT）表项数量 |
| `BPU_JALR_ENTRIES` | 8 | 二次幂（至少 2） | 轻量型分支预测器 `JALR` 间接跳转目标缓存表项数量 |
| `BPU_RAS_DEPTH` | 2 | 正整数 | 轻量型分支预测器返回地址栈（Return Address Stack，RAS）深度；在定宽模式且深度为 2 时启用三寄存器轮换结构 |
| `ENABLE_BPU_ENHANCED` | 0 | 0 或 1 | 使能增强型分支预测器（`enhanced_bpu`）；优先级高于 `ENABLE_BPU_LEGACY` |
| `ENABLE_BPU_TAGE` | 0 | 0 或 1 | 使能增强型分支预测器中的带标签几何历史长度预测器（TAgged GEometric history length predictor，TAGE） |
| `BPU_BTB_SETS` | 128 | 二次幂（至少 2） | 增强型分支预测器分支目标缓冲器（Branch Target Buffer，BTB）表项数量，固定采用单 Bank 组织 |
| `BPU_GSHARE_ENTRIES` | 128 / 256 | 二次幂（至少 2） | 增强型分支预测器双模态基础 BHT 表项数量（`ifu.sv` 顶层默认 128，`enhanced_bpu.sv`、`core_top.sv` 与 `config.svh` 默认 256，保留原参数名以兼容外部例化） |
| `BPU_ENH_RAS_DEPTH` | 2 | 非负整数 | 增强型分支预测器移位式 RAS 深度；为 0 时关闭返回地址栈 |
| `BPU_TAGE_TABLES` | 4 | 2 至 4 | TAGE 带标签预测表数量，低于 2 截断为 2，高于 4 截断为 4 |
| `BPU_TAGE_ENTRIES` | 128 | 二次幂（至少 2） | 单张 TAGE 预测表表项数量；为 128 且标签位宽为 7 时自动启用 64×2 双 Bank 拆分优化 |
| `BPU_TAGE_TAG_WIDTH` | 7 | 正整数 | TAGE 表项标签位宽；为 7 时启用 3 位分块两级 6 输入查找表比较树 |
| `BPU_TAGE_HIST0` | 4 | 非负整数 | TAGE 表 0 使用的几何路径历史长度 |
| `BPU_TAGE_HIST1` | 8 | 非负整数 | TAGE 表 1 使用的几何路径历史长度 |
| `BPU_TAGE_HIST2` | 12 | 非负整数 | TAGE 表 2 使用的几何路径历史长度 |
| `BPU_TAGE_HIST3` | 16 | 非负整数 | TAGE 表 3 使用的几何路径历史长度（决定内部 PHR 上限，最大截断至 16 位） |

在系统级存储地址规划中，ITCM 地址窗口由 `config.svh` 中的两个宏控制：`ITCM_BASE_ADDR` 默认定义为 `0x0800_0000`，`ITCM_ADDR_WIDTH` 在提交 `f63e4ae9` 扩容后默认定义为 `17`（对应 128 KiB 连续地址空间 `0x0800_0000` 至 `0x0801_FFFF`）。复位启动向量不再固定于模块内部，而是通过顶层输入端口 `reset_pc_i` 动态传入，支持系统在 ITCM 入口（`PC_RESET_ITCM = 0x0800_0000`）与 BootROM 入口（`PC_RESET_BOOTROM = 0x0001_0000`）之间按启动模式切换。

## 3. 模块接口定义

标准 AXI4-Full 协议包含写地址（AW）、写数据（W）、写响应（B）、读地址（AR）与读数据（R）五个独立通道。IFU 作为只读取指主设备，仅对外提供标准 AXI4-Full 的 AR 与 R 两个通道以及一组 ITCM 直连只读接口，不连接 AW、W 与 B 通道。总线数据宽度由 `BUS_DATA_WIDTH`（32 位或 64 位）确定，指令地址宽度由 `INST_ADDR_WIDTH`（默认等于 `XLEN`）确定，事务标识宽度由 `BUS_ID_WIDTH`（默认 2 位）确定。以下分别列出外部 AXI4-Full 读接口、ITCM 直连只读接口以及处理器内部控制与预测接口。

### 3.1 外部 AXI4-Full 读接口端口表

IFU 通过 `ifu_tcm_router` 向外部系统总线（连接 ICache、BootROM 或外部 SRAM）发出的每次读事务均固定为单拍递增突发（`M_AXI_ARLEN = 8'd0`、`M_AXI_ARBURST = 2'b01`），单拍传输字节数随总线数据宽度自动设定为 4 字节（32 位总线）或 8 字节（64 位总线）。内部将 `M_AXI_ARID` 用作跳转批次号，并在 R 通道返回 `M_AXI_RID` 时核对当前有效批次号以丢弃旧路径响应。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `M_AXI_ARID` | 模块输出 | `BUS_ID_WIDTH` | 外部读事务标识，兼作跳转批次号 | `M_AXI_ARVALID` 为高时有效 | 暂停时随当前批次号保持；冲刷延迟清理拍递增 1；复位为全零 |
| `M_AXI_ARADDR` | 模块输出 | `INST_ADDR_WIDTH` | 外部读事务目标指令地址，连接当前取指 PC | `M_AXI_ARVALID` 为高时有效 | 暂停时保持当前 PC；复位后输出 `reset_pc_i` |
| `M_AXI_ARLEN` | 模块输出 | 8 | 突发传输长度减 1，恒为 `8'd0`（单拍突发） | `M_AXI_ARVALID` 为高时有效 | 常量驱动，不受暂停、错误或复位影响 |
| `M_AXI_ARSIZE` | 模块输出 | 3 | 单拍字节宽度编码，等于 $\log_2(\text{BUS\_DATA\_WIDTH}/8)$ | `M_AXI_ARVALID` 为高时有效 | 常量驱动，不受暂停、错误或复位影响 |
| `M_AXI_ARBURST` | 模块输出 | 2 | 突发类型编码，恒为 `2'b01`（递增突发） | `M_AXI_ARVALID` 为高时有效 | 常量驱动，不受暂停、错误或复位影响 |
| `M_AXI_ARLOCK` | 模块输出 | 1 | 独占访问标志，恒为 `1'b0`（普通读访问） | `M_AXI_ARVALID` 为高时有效 | 常量驱动，不受暂停、错误或复位影响 |
| `M_AXI_ARCACHE` | 模块输出 | 4 | 存储器缓存属性，恒为 `4'b0000` | `M_AXI_ARVALID` 为高时有效 | 常量驱动，不受暂停、错误或复位影响 |
| `M_AXI_ARPROT` | 模块输出 | 3 | 访问保护属性，恒为 `3'h0` | `M_AXI_ARVALID` 为高时有效 | 常量驱动，不受暂停、错误或复位影响 |
| `M_AXI_ARQOS` | 模块输出 | 4 | 服务质量优先级，恒为 `4'b0000` | `M_AXI_ARVALID` 为高时有效 | 常量驱动，不受暂停、错误或复位影响 |
| `M_AXI_ARVALID` | 模块输出 | 1 | 外部读地址有效信号，与 `M_AXI_ARREADY` 完成握手 | 取指地址未命中 ITCM 窗口、无 ITCM 在途请求且外部 AXI 在途计数未满 7 时拉高 | 命中 ITCM、存在 ITCM 在途或上游暂停时拉低；复位后默认拉低直至首笔外部取指发起 |
| `M_AXI_ARREADY` | 模块输入 | 1 | 外部从设备读地址就绪信号 | 与 `M_AXI_ARVALID` 同高时推进在途计数与地址环 | 为低时经路由器反馈至 `ifu_arready`，触发 `pc_stall` 冻结顺序 PC 递增 |
| `M_AXI_RID` | 模块输入 | `BUS_ID_WIDTH` | 外部读响应事务标识 | `M_AXI_RVALID` 与 `M_AXI_RREADY` 同高时采样 | 经路由器透传至 `ifu_axi_master`，与批次队列队首及当前有效批次号同时匹配方视为有效 |
| `M_AXI_RDATA` | 模块输入 | `BUS_DATA_WIDTH` | 外部总线返回的指令数据字 | `M_AXI_RVALID` 与 `M_AXI_RREADY` 同高时采样 | 64 位总线按响应地址位 `[2]` 截取 32 位指令字；暂停期间存入 2 项指令缓存 |
| `M_AXI_RRESP` | 模块输入 | 2 | 外部读响应状态，`M_AXI_RRESP[1]` 为 1 表示总线错误 | `M_AXI_RVALID` 与 `M_AXI_RREADY` 同高时采样 | 仅当前有效批次且未处于冲刷拍的错误响应会置位锁存型错误标志 `read_resp_error_o` |
| `M_AXI_RLAST` | 模块输入 | 1 | 突发末拍标志（单拍突发恒为高） | `M_AXI_RVALID` 与 `M_AXI_RREADY` 同高时有效 | 单拍事务下与握手同时递减 `ifu_tcm_router` 的外部 AXI 在途计数 |
| `M_AXI_RVALID` | 模块输入 | 1 | 外部读数据有效信号 | 高电平时表示外部从设备已返回指令数据 | 仅在 `axi_r_pending_q` 为高且无 ITCM 响应占用读响应通道时透传至上游 |
| `M_AXI_RREADY` | 模块输出 | 1 | 外部读数据就绪信号 | 当前无 ITCM 响应输出且上游 `ifu_rready` 为高时拉高 | ITCM 响应优先输出或指令缓存已满时拉低施加总线背压 |

### 3.2 ITCM 直连只读接口端口表

当取指地址命中 ITCM 窗口（高地址位与 `ITCM_BASE_ADDR` 匹配）时，`ifu_tcm_router` 通过下表所示的 5 个直连端口以单周期无气泡方式访问片上 ITCM，绕过外部 AXI 互联仲裁延迟。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `itcm_req_o` | 模块输出 | 1 | ITCM 读请求有效标志 | 上游 `ifu_arvalid` 为高、命中 ITCM 且预寄存允许位 `itcm_can_issue_q` 为高时拉高 | 存在外部 AXI 在途或 ITCM 在途计数达到 2 时拉低；复位后无请求时为低 |
| `itcm_addr_o` | 模块输出 | `ITCM_ADDR_WIDTH` | ITCM 局部字节地址，截取自 `S_AXI_ARADDR[ITCM_ADDR_WIDTH-1:0]` | `itcm_req_o` 为高时有效 | 随当前取指 PC 组合输出，默认 17 位覆盖 128 KiB 空间 |
| `itcm_gnt_i` | 模块输入 | 1 | ITCM 读请求授权信号 | 与 `itcm_req_o` 同高时完成请求握手并锁存 `itcm_req_id_q` | 为低时拉低 `ifu_arready` 冻结取指 PC |
| `itcm_rdata_i` | 模块输入 | `BUS_DATA_WIDTH` | ITCM 同步读返回指令数据 | `itcm_rvalid_i` 为高时有效 | 上游背压时存入路由器内置 2 项移位队头 Skid 队列 |
| `itcm_rvalid_i` | 模块输入 | 1 | ITCM 读返回有效标志（请求授权后下一拍拉高） | 高电平时表示 `itcm_rdata_i` 有效 | 与 `itcm_skid_valid_q` 共同决定上游响应来源，ITCM 通路固定返回 `RRESP = 2'b00` 与 `RLAST = 1'b1` |

### 3.3 处理器内部控制、预测与指令输出端口表

下表列出 IFU 的时钟复位、启动向量、执行级控制输入、分支预测训练输入以及送往译码单元的指令输出端口。其中 `CU_BUS_WIDTH` 固定为 4 位，包含冲刷位 `CU_FLUSH`（位 0）与取指暂停位 `CU_STALL_IF`（位 1）；`BP_KIND_WIDTH` 固定为 3 位，用于编码七种分支类别。需要说明的是，由于增强型分支预测器已完全移除外部 GHR 通路，原 `cond_recovery_ghr_i`、`bp_enh_update_ghr_i` 与 `pred_ghr_o` 三个端口均已从模块接口中移除。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 处理器主时钟 | 上升沿触发全部时序逻辑 | 时钟停止时模块内部状态保持不变 |
| `rst_n` | 模块输入 | 1 | 异步低有效复位信号 | 低电平有效 | 低电平时复位 PC 为 `reset_pc_i`，清零有效位、队列指针、批次号与错误标志 |
| `reset_pc_i` | 模块输入 | `INST_ADDR_WIDTH` | 复位启动地址输入 | 异步复位期间采样加载至 `pc_r` 与 `query_pc_q` | 支持在 ITCM 入口 `0x0800_0000` 与 BootROM 入口 `0x0001_0000` 之间动态选择 |
| `jump_flag_i` | 模块输入 | 1 | 流水线跳转冲刷标志 | 高电平有效 | 优先级高于分支预测；置高时触发取指主机批次号推进并清空压缩流暂存半字 |
| `jump_addr_i` | 模块输入 | `INST_ADDR_WIDTH` | 流水线跳转目标地址 | `jump_flag_i` 为高时有效 | 用于整合内部跳转目标总线，优先级高于分支预测目标 |
| `resolved_jump_flag_i` | 模块输入 | 1 | 执行级确认的通用跳转标志 | 高电平有效 | 五级多组并行 PC 模式下将 `resolved_jump_addr_i` 写入主通道寄存器 |
| `bru_pc_redirect_i` | 模块输入 | 1 | 分支判定单元（Branch Resolution Unit，BRU）通用分支纠正标志 | 高电平有效 | 覆盖目标地址预测错误、`JAL`、`JALR` 及 `fence` 纠正，同时触发单拍常规恢复令牌 |
| `resolved_jump_addr_i` | 模块输入 | `INST_ADDR_WIDTH` | BRU 通用跳转目标地址 | `bru_pc_redirect_i` 或 `resolved_jump_flag_i` 为高时有效 | 写入下一拍取指 PC，优先级低于中断入口与条件分支专用恢复 |
| `cond_taken_redirect_i` | 模块输入 | 1 | 条件分支实际跳转的专用恢复标志 | 仅定宽增强型 BPU 模式下高电平有效 | 与 `cond_rollback_redirect_i` 互斥；拉高时驱动 `enhanced_bpu` 的 `cond_recovery_taken_i` 以同步恢复 PC 与 PHR |
| `cond_rollback_redirect_i` | 模块输入 | 1 | 条件分支实际不跳转的专用恢复标志 | 仅定宽增强型 BPU 模式下高电平有效 | 与 `cond_taken_redirect_i` 互斥；拉高时单拍同步恢复查询 PC 与架构 PHR |
| `interrupt_jump_flag_i` | 模块输入 | 1 | 中断或异常跳转标志 | 高电平有效 | 具有最高 PC 更新优先级，覆盖一切恢复、预测与暂停信号，并触发单拍常规恢复令牌 |
| `interrupt_jump_addr_i` | 模块输入 | `INST_ADDR_WIDTH` | 中断或异常入口地址 | `interrupt_jump_flag_i` 为高时有效 | 直接加载至下一拍 PC 寄存器 |
| `jump_sequential_addr_i` | 模块输入 | `INST_ADDR_WIDTH` | 接口兼容保留端口 | 保留未用 | 模块内部不使用该信号 |
| `cond_recovery_valid_i` | 模块输入 | 1 | 增强型 BPU 条件分支专用恢复载荷有效标志 | 仅用于仿真断言核验 | 仿真期核验其与条件分支专用恢复标志及 `resolved_jump_addr_i` 的一致性 |
| `cond_recovery_pc_i` | 模块输入 | `INST_ADDR_WIDTH` | 增强型 BPU 条件分支专用恢复地址 | `cond_taken_redirect_i` 或 `cond_rollback_redirect_i` 为高时有效 | 同拍更新 IFU 架构 PC 与增强型 BPU 内部查询地址 `query_pc_q` |
| `stall_flag_i` | 模块输入 | `CU_BUS_WIDTH` | 流水线暂停与冲刷控制总线 | 位 0 为 `CU_FLUSH`，位 1 为 `CU_STALL_IF` | `CU_STALL_IF` 为高时保持 `ifu_pipe` 与取指 PC；`CU_FLUSH` 为高时延迟一拍屏蔽输出有效位 |
| `bp_update_valid_i` | 模块输入 | 1 | 轻量型 BPU 条件分支训练更新有效 | 高电平有效，时钟上升沿生效 | 仅在 `rst_n` 为高时更新 BHT、循环预测器与局部相关预测表 |
| `bp_update_pc_i` | 模块输入 | `INST_ADDR_WIDTH` | 轻量型 BPU 训练分支指令地址 | `bp_update_valid_i` 为高时有效 | 用于计算 BHT、循环表与相关表的训练索引及标签 |
| `bp_update_taken_i` | 模块输入 | 1 | 轻量型 BPU 训练分支实际方向（1 表示跳转） | `bp_update_valid_i` 为高时有效 | 与静态方向比较后更新饱和计数器及局部历史 |
| `bp_update_static_taken_i` | 模块输入 | 1 | 轻量型 BPU 训练分支静态预测方向 | `bp_update_valid_i` 为高时有效 | 用于判定实际方向是否同意静态策略 |
| `bp_update_backward_i` | 模块输入 | 1 | 后向分支标志（1 表示负偏移后向分支） | 训练有效时有效 | 增强型 BPU 将该标志写入 BTB 后向位，并门控循环预测器训练 |
| `bp_enh_update_valid_i` | 模块输入 | 1 | 增强型 BPU 训练更新有效 | 高电平有效，时钟上升沿生效 | 驱动 BTB、双模态 BHT、TAGE、循环预测器、RAS 与架构 PHR 训练更新 |
| `bp_enh_update_pc_i` | 模块输入 | `INST_ADDR_WIDTH` | 增强型 BPU 训练分支指令地址 | `bp_enh_update_valid_i` 为高时有效 | 用于索引 BTB、双模态 BHT、TAGE、循环预测表及生成 PHR 路径比特 |
| `bp_enh_update_target_i` | 模块输入 | `INST_ADDR_WIDTH` | 增强型 BPU 训练分支实际目标地址 | `bp_enh_update_valid_i` 为高时有效 | 写入 BTB 目标地址字段 |
| `bp_enh_update_next_i` | 模块输入 | `INST_ADDR_WIDTH` | 增强型 BPU 训练分支顺序下一地址 | `bp_enh_update_valid_i` 为高且类别为调用时有效 | 在函数调用提交时压入移位式 RAS 栈顶 `ras_stack[0]` |
| `bp_enh_update_kind_i` | 模块输入 | `BP_KIND_WIDTH` | 增强型 BPU 训练分支类别编码 | `bp_enh_update_valid_i` 为高时有效 | 区分条件分支、直接跳转、直接调用、返回、间接跳转与间接调用 |
| `bp_enh_update_taken_i` | 模块输入 | 1 | 增强型 BPU 训练分支实际方向 | `bp_enh_update_valid_i` 为高时有效 | 更新 BHT、TAGE 计数器、循环状态及控制架构 PHR 移位 |
| `jalr_update_valid_i` | 模块输入 | 1 | 轻量型 BPU 的 `JALR` 目标表更新有效 | 高电平有效，时钟上升沿生效 | 仅在 `rst_n` 为高时写入 `JALR` 标签有效表与目标表 |
| `jalr_update_pc_i` | 模块输入 | `INST_ADDR_WIDTH` | `JALR` 指令地址 | `jalr_update_valid_i` 为高时有效 | 用于生成 `JALR` 目标表索引与标签 |
| `jalr_update_target_i` | 模块输入 | `INST_ADDR_WIDTH` | `JALR` 实际跳转目标地址 | `jalr_update_valid_i` 为高时有效 | 写入 `JALR` 目标地址存储阵列 |
| `inst_o` | 模块输出 | `INST_DATA_WIDTH` | 送往 IDU 的 32 位标准指令码 | `inst_valid_o` 为高时有效 | 启用 RVC 且为压缩指令时输出组合解压后的 32 位指令；暂停时保持 |
| `inst_addr_o` | 模块输出 | `INST_ADDR_WIDTH` | 送往 IDU 的指令地址 | `inst_valid_o` 为高时有效 | 暂停时保持不变 |
| `inst_len_2_o` | 模块输出 | 1 | 压缩指令长度标志（1 表示原指令为 16 位） | `inst_valid_o` 为高时有效 | 关闭 RVC 时恒为 0；暂停时保持 |
| `read_resp_error_o` | 模块输出 | 1 | AXI 读响应锁存型错误标志 | 有效批次收到错误响应后锁存为 1 | 冲刷期间旧批次错误被屏蔽；复位清零 |
| `pred_taken_o` | 模块输出 | 1 | 增强型 BPU 预测跳转标志 | `inst_valid_o` 为高且启用增强型 BPU 时有效 | 冲刷屏蔽期间输出 0；未启用增强型 BPU 时恒为 0；暂停时保持 |
| `is_pred_branch_o` | 模块输出 | 1 | 预测为跳转的条件分支标志 | `inst_valid_o` 为高且启用任意 BPU 时有效 | 冲刷屏蔽期间输出 0；暂停时保持 |
| `is_pred_jalr_o` | 模块输出 | 1 | 预测为跳转的 `JALR` 标志 | `inst_valid_o` 为高且启用任意 BPU 时有效 | 冲刷屏蔽期间输出 0；暂停时保持 |
| `pred_target_o` | 模块输出 | `INST_ADDR_WIDTH` | 预测跳转目标地址 | `inst_valid_o` 为高且启用任意 BPU 时有效 | 未启用 BPU 时恒为全零；暂停时保持 |
| `inst_valid_o` | 模块输出 | 1 | 送往 IDU 的指令有效标志 | 经单拍延迟冲刷屏蔽后为高时有效 | 冲刷后下一拍强制输出 0；暂停时保持（若冲刷挂起则同步清零）；复位清零 |

## 4. 取指控制、ITCM/AXI 路由与在途事务管理

### 4.1 程序计数器仲裁与并行前缀递增

程序计数器模块（`ifu_ifetch`）维护对外可见的取指地址 `pc_o`，复位时异步加载 `reset_pc_i`，并按固定优先级仲裁下一拍取指地址：第一优先级为中断或异常入口 `interrupt_jump_addr_i`；第二优先级为定宽增强型 BPU 模式下的条件分支专用恢复地址 `direct_cond_pc_i`（由 `cond_taken_redirect_i || cond_rollback_redirect_i` 触发）；第三优先级为 BRU 通用分支纠正地址 `resolved_jump_addr_i`（覆盖目标预测错误、`JAL`、`JALR` 及 `fence` 纠正）；第四优先级为分支预测跳转目标（在定宽轻量型 BPU 模式下拆分为直接预测通道 `direct_predict_addr_i` 与间接预测通道 `predict_jump_addr_i`，其余模式统一经通用预测通道输入）；第五优先级为停顿保持（当 `stall_pc_i` 为高或路由器反馈的 `axi_arready_i` 为低时保持当前 `pc_o`）；最低优先级为顺序步进地址 `pc_next_seq`。

为避免宽位宽加法器进位链拖慢取指主循环，顺序步进地址由 5 位分组并行前缀字递增函数 `fast_inc_word` 生成。对于 32 位地址的高 30 位字地址，逻辑每 5 位划分为一组以匹配 FPGA 的 6 输入查找表（Look-Up Table，LUT）结构：第一级并行计算各组的 5 位全 1 传播标志 `grp_and`，第二级并行展开组间进位 `grp_cin`，第三级在组内执行局部进位与异或运算，从而将 30 位加 1 运算压缩至三级 6 输入查找表延迟。在关闭 RVC 的定宽模式下，`pc_next_seq` 直接拼接字递增结果与原低两位 `pc_o[1:0]`，同时检测 `|pc_o[1:0]` 作为非字对齐标志 `pc_misaligned_o`；在启用 RVC 的模式下，`pc_next_seq` 将低两位固定置零以按 32 位字边界顺序取指，同时检测 `pc_o[0]` 作为非半字对齐标志。

在五级流水线且关闭 RVC、启用任意分支预测器的配置下，`ifu_ifetch` 启用四组并行 PC 寄存结构（`ENABLE_DIRECT_PC_BANK = 1`）。主寄存器 `pc_r` 仅接收到达较早的中断入口、`resolved_jump_addr_i` 或顺序步进地址；三个并行数据寄存器 `predict_pc_r`、`cond_pc_r` 与 `hold_pc_r` 分别锁存预测目标地址、条件分支专用恢复地址以及当前保持 PC，而控制逻辑仅寄存 2 位选择指针 `pc_bank_sel_r`。下一拍输出端通过 4 选 1 多路选择器选出 `pc_o`，避免较晚到达的预测控制与条件恢复信号汇入宽位宽主寄存器输入端。同时，在提交 `193ac944` 中，顶层 `ifu.sv` 对定宽模式下的 `enhanced_pc_valid` 移除了冗余的 `!jump_flag_i` 门控（因 `ifu_ifetch` 中恢复优先级严格高于预测），将 `bru_flush_flag` 从 `pc_bank_sel_r` 的关键路径中消除了两级查找表延迟。只要本拍发生中断跳转或 BRU 通用分支纠正（`normal_recovery_fire = interrupt_jump_flag_i || bru_pc_redirect_i`），`ifu_ifetch` 便打拍输出单拍常规恢复令牌 `normal_recovery_valid_o`，通知增强型 BPU 跳过恢复地址本身的预测查询。

### 4.2 ITCM 直连路由与外部 AXI 通道切换机制

在 `ifu.sv` 中，`ifu_axi_master` 的 AXI4-Full 读通道并不直接连接芯片外部总线，而是通过内部连线 `ifu_ar*` 与 `ifu_r*` 接入 `ifu_tcm_router`。该路由器承担地址分流、跨通路保序以及 ITCM 响应背压吸收三项职责：

1. **ITCM 地址窗口译码与通道分流**：路由器将上游地址高位 `S_AXI_ARADDR[ADDR_WIDTH-1:ITCM_ADDR_WIDTH]` 与 `ITCM_BASE_ADDR` 高位直接比较得到 `hit_itcm`。命中时将低位 `S_AXI_ARADDR[ITCM_ADDR_WIDTH-1:0]` 直接驱动至 `itcm_addr_o`，绕过外部 AXI 仲裁实现单周期读响应；未命中时将完整 AR 通道信号透传至外部 `M_AXI_AR*`，访问外部 ICache、BootROM 或 SRAM。
2. **跨通路严格互斥保序与 1 位预寄存发射判定**：由于 ITCM 具有固定单周期返回延迟，而外部 AXI 从设备返回延迟可变，若允许两条通路同时存在在途读事务，跨边界跳转时可能发生后发 ITCM 响应先于先发外部 AXI 响应返回的现象。为此，`ifu_tcm_router` 分别维护 3 位外部 AXI 在途计数器 `axi_inflight_cnt_q`（上限 7 笔）与 2 位 ITCM 在途计数器 `itcm_inflight_cnt_q`（上限 2 笔），并在每个时钟沿基于次态计数器预寄存四枚 1 位状态标志：
   - `itcm_can_issue_q <= (axi_inflight_cnt_next == 3'd0) && !itcm_inflight_cnt_next[1]`：仅当外部 AXI 在途计数归零且 ITCM 在途数小于 2 时允许发射 ITCM 请求。
   - `axi_can_issue_q <= (itcm_inflight_cnt_next == 2'd0) && (axi_inflight_cnt_next != 3'd7)`：仅当 ITCM 在途计数归零且外部 AXI 未满时允许发射外部 AXI 请求。
   - `axi_r_pending_q <= (axi_inflight_cnt_next != 3'd0)` 与 `itcm_skid_valid_q <= (itcm_skid_cnt_next != 2'd0)`：分别用于读响应通道来源判定。
   通过预寄存单比特许可位，上游 `S_AXI_ARREADY` 与 `itcm_req_o` 的判定不再依赖下游 `S_AXI_RREADY`，完全切断 `S_AXI_RREADY -> S_AXI_ARREADY / itcm_req_o` 的跨通道组合环路。
3. **2 项移位队头 ITCM 响应 Skid 队列**：ITCM 读请求在 `itcm_fire` 握手时锁存当前事务批次号至 `itcm_req_id_q`，下一拍 `itcm_rvalid_i` 拉高返回数据。若此时上游 `S_AXI_RREADY` 为低（例如下游流水线暂停导致取指主机指令 FIFO 满），路由器将返回数据与批次号压入 2 项移位队头队列（`itcm_skid_data0_q / id0_q` 与 `itcm_skid_data1_q / id1_q`，计数 `itcm_skid_cnt_q`）。队列始终保证最老未消费指令位于 `slot0`：当 `itcm_skid_valid_q` 为高时，上游 `S_AXI_RDATA / S_AXI_RID` 直接输出 `slot0` 内容；当 `S_AXI_RREADY` 恢复高电平时，`slot0` 退休且 `slot1`（或同拍新到达的 `itcm_rdata_i`）立即上移补位，从而消除背压恢复气泡并确保 ITCM 最多 2 笔在途请求不会丢失任何响应。

### 4.3 AXI4 取指主机、4 项环形 PC 缓冲与冲刷批次号过滤

`ifu_axi_master` 支持最多 2 笔在途读请求与 2 项指令响应缓存，以满足 ITCM 与外部 ICache 命中时的连续单周期吞吐，并在下游停顿期间平滑吸收已返回指令。其内部缓冲与冲刷过滤机制如下：

1. **4 项合并环形 PC 缓冲（`pc_ring`）**：设计将原独立的 2 项在途地址队列与 2 项已缓存指令地址队列合并为单一 4 项环形数组 `pc_ring[0:3]`，由 2 位写指针 `ring_wr_ptr`、2 位响应指针 `ring_resp_ptr` 与 2 位输出指针 `ring_out_ptr` 共同维护两个不变量：
   - `(ring_wr_ptr - ring_resp_ptr) mod 4 == addr_fifo_count`（当前在途请求数，取值 0 至 2）；
   - `(ring_resp_ptr - ring_out_ptr) mod 4 == inst_fifo_count`（2 项指令数据 FIFO `inst_fifo_data` 中已缓存的指令数，取值 0 至 2）。
   当 `inst_fifo_empty` 为高时，`ring_out_ptr` 与 `ring_resp_ptr` 严格重合，`pc_ring[ring_out_ptr_live]` 直接输出当前直通响应对应的 PC，省去了额外的 32 位地址输出选择器。位宽方面，在未启用 `JALR` 元数据且关闭 RVC 时，因非对齐请求已被阻断，地址环自动裁剪恒零的低 2 位（仅存 `INST_ADDR_WIDTH - 2` 位）；启用 RVC 时裁剪低 1 位；定宽轻量型 BPU 模式下保留完整位宽并复用第 0 位携带请求拍的 `JALR` 标签命中标志。
2. **2 项标量批次队列与单拍延迟清理**：为避免综合工具将 2 项浅队列映射为低效的 `RAMD32` 分布式存储器，在途批次队列采用两枚显式标量寄存器 `req_id_fifo_0_q` 与 `req_id_fifo_1_q` 实现（提交 `59bee4be`）。当发生跳转或异常冲刷（`jump_flag_i` 为高）时，该信号不直接接入宽数据 FIFO 的清零端，而是打一拍锁存为 `fifo_cleanup_pending_q`。下一拍清理逻辑一方面通过组合屏蔽将 `ring_wr_ptr_live`、`ring_resp_ptr_live`、`ring_out_ptr_live`、`addr_fifo_count_live` 及指令缓存指针与计数视作全零，并在时钟沿回写清零；另一方面计算当前有效批次号 `live_arid = arid_reg + fifo_cleanup_pending_q` 并回写 `arid_reg`。与此同时，`req_id_fifo` 不受冲刷清零影响，严格按照内部 AXI AR/R 握手顺序入队与出队。当 R 通道返回响应时，仅当 `!req_id_fifo_empty && (req_id_fifo_top == M_AXI_RID) && (M_AXI_RID == live_arid)` 同时成立（`resp_batch_match = 1`），该响应才被认定为新路径有效指令；所有旧批次的残留响应及其总线错误标志均被静默丢弃。
3. **宽总线子字截取与预测元数据槽位同步**：在 64 位总线配置（`INSTS_PER_AXI_BEAT = 2`）下，主机在响应侧依据 `pc_ring[ring_resp_ptr_live]` 读出的地址位 `[2]` 从 64 位 `M_AXI_RDATA` 中截取对应的 32 位指令字。此外，主机将 `meta_addr_push_o`、`meta_addr_push_ptr_o`（取 `ring_wr_ptr_live[0]`）、`meta_addr_rd_ptr_o`（取 `ring_resp_ptr_live[0]`）、`meta_inst_push_o`、`meta_inst_wr_ptr_o`、`meta_inst_rd_ptr_o` 及 `meta_inst_fifo_empty_o` 同步输出至 BPU，使 BPU 在本地使用显式双槽标量寄存器保存预测附带信息，与取指指令严格对齐。

### 4.4 连续取指、预测跳转与冲刷恢复时序

下图以定宽非压缩模式配合增强型 BPU 为例，展示了连续顺序取指、增强型 BPU 利用 PHR/TAGE 预测命中跳转，以及执行级判定条件分支方向预测失败后通过条件回滚专用通道恢复取指的完整周期时序。

![IFU 取指、分支预测与冲刷恢复时序图](figures/ifu_bpu_timing.png)

结合波形图，三个阶段的逐拍行为如下：

1. **顺序取指阶段（T0 至 T1）**：T0 拍取指 PC 为 `0x0000`，内部 AR 通道以批次号 `ifu_arid = 0` 完成握手，随后在 T1 拍顺序递增至 `0x0004` 并发起第二笔读请求；同时内部 R 通道在 T1 拍返回 `0x0000` 对应的指令 `I0`，经 `ifu_pipe` 打拍后于 T2 拍输出至 IDU。
2. **PHR/TAGE 预测命中跳转阶段（T2 至 T5）**：T2 拍取指 PC 到达条件分支 `B0`（`0x0008`），增强型 BPU 命中 BTB 且 TAGE 预测跳转，拉高 `branch_taken` 并给出目标地址 `0x0040`，同时在 T2 至 T3 拍上升沿将 `B0` 的路径比特移入推测路径历史寄存器 `tage_spec_phr_q`（变为 `H0 << 1 | b`）。T3 拍 PC 跳转至 `0x0040` 并连续发起 `0x0040`、`0x0044`、`0x0048` 的取指请求；T4 拍 `B0` 经 `ifu_pipe` 送出并附带 `pred_taken_o = 1`，随后预测路径指令 `T0`、`T1` 依次进入译码级。
3. **条件分支回滚与批次过滤恢复阶段（T6 至 T10）**：T6 拍 EXU 判定 `B0` 实际不应跳转，拉高条件分支回滚标志 `cond_rollback_redirect_i` 与 `jump_flag_i`，并在 `cond_recovery_pc_i` 给出顺序恢复地址 `0x000C`。T7 拍 `pc_o` 与 `enhanced_bpu` 内部 `query_pc_q` 同拍切换至 `0x000C`，`tage_spec_phr_q` 从 `tage_arch_phr_q` 恢复为 `H0`，同时延迟清理标志 `fifo_cleanup_pending_q` 与 `flush_pending` 置高：内部 AR 通道批次号 `ifu_arid` 递增为 1 并发起 `0x000C` 取指请求，R 通道此时返回的旧批次响应 `旧T3`（`ifu_rid = 0`）因批次号不匹配被静默丢弃，且 `inst_valid_o` 被单拍屏蔽。T8 拍 R 通道返回批次号为 1 的恢复路径首条指令 `C0`，T9 拍起恢复路径指令 `C0`、`C1` 连续有效输出至 IDU。

对于目标地址预测错误、`JAL`、`JALR` 或 `fence` 引发的 BRU 通用纠正场景，总线上在连续满吞吐运行时可能同时残留两笔错误路径的在途读事务。下图展示了 BRU 拉高 `bru_pc_redirect_i` 后，IFU 递增批次号连续过滤两笔旧在途响应、单拍挂起预测器并恢复新目标地址取指的逐拍交互过程。

![IFU 执行级冲刷恢复与在途批次过滤时序图](figures/ifu_flush_recovery_timing.png)

结合波形图，多笔在途响应过滤与恢复流程如下：

1. **错误路径连续取指（T0 至 T1）**：取指单元以当前批次号 `ifu_arid = 1` 沿错误预测路径连续发出 `0x0040`、`0x0044` 与 `0x0048` 的读地址请求，内部 R 通道依次返回对应指令 `T0`、`T1`。
2. **BRU 通用纠正与冲刷请求（T2）**：执行级 BRU 确认目标地址纠正，拉高 `bru_pc_redirect_i` 与 `jump_flag_i`，并在 `resolved_jump_addr_i` 给出正确目标地址 `0x000C`。
3. **批次号递增、预测单拍挂起与连续旧响应过滤（T3 至 T4）**：T3 拍 `pc_o` 切换至 `0x000C`，同时延迟清理标志 `fifo_cleanup_pending_q`、常规恢复令牌 `normal_recovery_valid_o`、预测挂起标志 `prediction_suspended` 与 `flush_pending` 同步置高；内部 AR 通道批次号 `ifu_arid` 递增为 2 并发起 `0x000C`、`0x0010` 取指，BPU 在 T3 拍跳过 `0x000C` 本身的预测并将 `query_pc_q` 预置为 `0x0010`。T3 与 T4 拍总线上残留的两笔旧批次响应 `旧T2` 与 `旧T3`（`ifu_rid = 1`）因与当前有效批次号不匹配（`resp_batch_match = 0`）均被静默丢弃，不会污染下游流水线。
4. **新路径响应返回与恢复输出（T5 至 T8）**：T5 拍内部 R 通道返回批次号为 2 的恢复路径指令 `C0`，`resp_batch_match` 拉高，经 `ifu_pipe` 打拍后于 T6 拍起连续稳定输出 `C0`、`C1`、`C2`。

## 5. 分支预测单元设计

### 5.1 轻量型分支预测器

轻量型分支预测器（`sbpu`）面向低面积开销场景，采用静态方向启发与轻量级动态表协同预测，并集成循环预测器、局部相关预测器、RAS 与 `JALR` 目标表。为防止综合工具将 2 项浅元数据数组错误映射为 `RAMD32`（提交 `59bee4be`），其取指元数据槽位统一使用显式标量寄存器实现，小容量预测表则综合为分布式随机存取存储器（Random Access Memory，RAM）。

在静态方向策略方面，`sbpu` 从指令立即数字段判定分支偏移方向：所有负偏移后向条件分支默认预测跳转；对于正偏移前向条件分支，模块针对循环退出与常见不等比较模式，对 `BNE`（`funct3 == 3'b001`）与 `BGEU`（`funct3 == 3'b111`）采用前向倾向跳转策略，其余前向条件分支默认预测不跳转。

在条件分支动态方向预测方面，`sbpu` 采用“方向一致性”编码，即动态表预测“实际方向是否同意静态策略”，最终跳转方向由静态策略与一致性结果组合得到：

- 基础 BHT：默认 32 项 2 位饱和计数器（初始状态为弱同意 `2'b10`），使用 `PC[2+:W] ^ PC[6+:W]` 折叠索引，在训练有效时按实际方向是否同意静态策略加 1 或减 1。
- 循环预测器：由 `ENABLE_BPU_LOOP_PRED` 控制，默认 8 项，每项包含有效位、10 位标签（`PC[6+:10]`）、5 位周期计数 `loop_trip`、5 位当前迭代计数 `loop_iter`、2 位置信度 `loop_conf` 以及训练拍预计算的末次迭代标志 `loop_last_iter`。当标签命中、置信度非零且周期计数非零时，循环预测器就绪，前若干次迭代预测同意静态方向，末次迭代预测反转方向以准确退出循环。
- 局部相关预测器：由 `ENABLE_BPU_CORR_PRED` 控制，包含默认 32 项 2 位局部历史表 `corr_hist`、32 项 2 位选择计数器 `corr_sel`（初始 `2'b01`）与 128 项 2 位饱和模式历史表 `corr_ctr`（初始 `2'b10`）。预测时以 PC 折叠位与局部历史异或索引 PHT；当选择计数器高位为 1 时优先采用相关预测结果。
- 方向选择优先级：循环预测器就绪优先于局部相关预测器，二者均未生效时回退至基础 BHT。

在间接跳转与函数返回预测方面，`sbpu` 集成 RAS 与 8 项 `JALR` 目标表，且 RAS 返回命中优先于 `JALR` 目标表命中。模块通过检查指令寄存器编号识别 `JAL` 函数调用（`rd == x1` 或 `x5`）与 `JALR` 函数返回（`rd == x0` 且 `rs1 == x1` 或 `x5`），不依赖 12 位立即数。在非压缩指令且 RAS 深度为 2 的默认配置下，RAS 采用三组物理寄存器轮换承担“栈顶”、“暂存”与“较早项”三种角色：每拍无条件将当前 `PC + 4` 写入暂存寄存器，调用或返回仅切换 2 位角色指针而不驱动 32 位宽寄存器写使能。`JALR` 目标表将标签有效位阵列与目标地址阵列分离存储；在定宽模式下，标签匹配提前至内部 AXI 请求拍（使用 `request_pc_i = ifu_araddr`）完成，仅将 1 位命中标志写入 `pc_ring` 第 0 位随地址传递至响应拍。同时，条件分支方向预测也提前至请求拍完成并随双槽元数据流转，响应拍直接复用 `ifu_axi_master` 预计算的直接跳转目标地址 `direct_target_i`，并将直接预测与间接预测分两路送往 `ifu_ifetch`。

### 5.2 增强型分支预测器（BTB、双模态 BHT、PHR/TAGE 与 150 MHz 时序优化）

增强型分支预测器（`enhanced_bpu`）采用纯前端按 PC 查询的预测架构，将预测查询端口与执行级训练写端口完全分离。复位后，BTB、双模态 BHT 与可选 TAGE 内部各自通过顺序初始化状态机逐项清零或置初值，避免大规模异步复位网络占用芯片布线资源。结合提交 `2f156df1`、`aeb6e9c6`、`062b3e30` 与 `193ac944` 的系列演进，当前增强型分支预测器的子结构与 150 MHz 时序闭合机制如下。

#### 单 Bank BTB 与分支类别识别

BTB 默认配置为 128 项单读单写异步分布式 RAM（`gnrl_ram_1r1w_async`），参数 `BTB_SPLIT_64X2` 固定为 `1'b0`，明确采用单 Bank 128 项结构，以避免双 Bank 方案复制 23 位标签比较器与宽位宽输出多路选择器带来的面积与布线压力。每条 BTB 表项位宽为 `BTB_ENTRY_WIDTH = 1 + 1 + BTB_TAG_WIDTH + 3 + INST_ADDR_WIDTH`（在 32 位地址、定宽 128 项配置下为 60 位），依次存储 1 位有效位、1 位后向分支标志、23 位高位标签（`PC[31:9]`）、3 位分支类别编码以及 32 位目标地址。分支类别涵盖条件分支（`BPKIND_BRANCH = 0`）、无条件直接跳转（`BPKIND_JAL = 1`）、直接函数调用（`BPKIND_CALL = 2`）、函数返回（`BPKIND_RET = 3`）、间接跳转（`BPKIND_INDIRECT = 4`）、间接函数调用（`BPKIND_ICALL = 5`）与无效项（`BPKIND_INVALID = 7`）。在非压缩指令且 128 项配置下，BTB 索引由低 7 位有效 PC 与 `{5'b0, predictor_pc[9], predictor_pc[10]}` 异或折叠生成，以缓解规律步长地址冲突。训练阶段，所有非条件分支控制流以及实际发生跳转的条件分支均写入 BTB，并同步锁存 `update_backward_i` 作为后向分支标志，避免在预测阶段对目标地址与 PC 执行减法比较。

#### 已裁剪外部 GHR 的双模态基础 BHT

在提交 `062b3e30` 裁剪跨级外部 GHR 数据通路后，基础方向预测器（`u_bht`）从原 Gshare 异或索引转为纯双模态（Bimodal）直接 PC 索引表，索引表达式简化为 `bht_idx = predictor_pc[BHT_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS]`。该表采用双读单写异步分布式 RAM 实现（`ifu.sv` 顶层默认 128 项，`enhanced_bpu.sv` 与系统宏 `BPU_GSHARE_ENTRIES` 默认 256 项），每项为 2 位饱和计数器，复位初始化为弱不跳转（`2'b01`）。读端 0 服务当前预测查询，读端 1 服务训练更新前的旧值读取。当关闭 TAGE 时，若 BHT 计数器处于弱状态（`2'b01` 或 `2'b10`），基础方向预测自动回退至 BTB 保存的后向分支标志 `btb_hit_backward`，实现后向跳转前向不跳（Backward Taken Forward Not-taken，BTFN）静态回退；当启用 TAGE 时，未命中任何 TAGE 表的条件分支直接回退至 `bht_pred_taken = bht_ctr[1]`。

#### Taken-Branch PHR 与 150 MHz TAGE 多表查询通路优化

当 `ENABLE_BPU_TAGE` 为 1 时，增强型分支预测器例化 2 至 4 张（默认 4 张）带标签几何历史长度预测表，默认单表 128 项、7 位标签，四张表分别对应 `BPU_TAGE_HIST0..3 = {4, 8, 12, 16}` 递增路径历史长度。每条表项宽 12 位（1 位有效位、7 位标签、2 位有用度计数器 `useful`、2 位饱和方向计数器），底层采用双读单写异步分布式 RAM。为在 150 MHz 主频下闭合 FPGA 与 ASIC 时序并提升分支预测准确率，当前 RTL 在历史机制、查表结构与训练流水三方面实施了系统化重构：

1. **内部 Taken-Branch PHR 替代外部跨级 GHR**：TAGE 不再依赖从 IFU 经 IDU、派遣级、EXU 回传的跨级 GHR 快照，而是在模块内部独立维护宽度为 `TAGE_GHR_WIDTH`（取 `BPU_TAGE_HIST3` 且上限截断至 16 位）的已跳转路径历史寄存器。每条发生跳转的控制流指令（`update_is_taken_cf = update_valid_i && (update_kind_i != BPKIND_INVALID) && real_taken_i`）按 `pc[PC_ALIGN_BITS] ^ pc[PC_ALIGN_BITS + 2]` 提取 1 位路径特征并移入架构路径历史寄存器 `tage_arch_phr_q`。在定宽模式下，模块同步维护推测路径历史寄存器 `tage_spec_phr_q` 供前端实时查询：每当预测发生无条件跳转、循环预测跳转或 TAGE/BHT 预测条件跳转且前端推进时，将 `pred_phr_bit` 移入 `tage_spec_phr_q`；为缩短更新使能关键路径，设计将不依赖 TAGE 的控制项预合并为 `phr_ce_fixed` 与 `phr_ce_base_en`，使 TAGE 高低表方向输出仅通过末级单级 5 输入查找表（LUT5）合入 `tage_spec_phr_ce`。发生条件分支专用恢复（`cond_recovery_select_i`）时，若 `cond_recovery_taken_i` 为 1，则直接载入 `{tage_arch_phr_q[W-2:0], upd_phr_bit}`，否则载入 `tage_arch_phr_q`；发生 BRU 常规恢复或中断（`suspend_after_jump_token_i`）时，直接从 `tage_arch_phr_q` 恢复。在压缩指令模式下，查询直接使用 `tage_arch_phr_q` 并在同拍训练有效时前递移位后的最新值。
2. **零额外异或门标签折叠与 64×2 双 Bank 并行 6-LUT 标签比较**：各 TAGE 表的索引折叠 `tage_pred_idx_fold` 按静态历史长度经固定异或树生成；当 `TAGE_TAG_WIDTH == TAGE_INDEX_WIDTH`（默认均为 7）时，标签折叠 `tage_pred_tag_fold` 直接复用索引折叠结果循环左移 1 位，零额外异或门即可打破索引与标签的相关冲突。针对默认 128 项、7 位标签配置，模块启用 `TAGE_SPLIT_64X2 = 1`，将每张 128 项 TAGE 表显式拆分为 `u_tage_ram_b0` 与 `u_tage_ram_b1` 两个 64 项异步双读 RAM，并对两座 Bank 的读出标签并行执行 3 位分块两级 6 输入查找表比较（`b0_eq_lo / b0_eq_mid / b0_eq_hi` 与 `b1_eq_lo / b1_eq_mid / b1_eq_hi`，将 `bank_sel`、`valid` 与 `tage_init_done` 并入高位块比较），再经单级或门合并为 `pred_hit_vec`，消除了 128 项分布式 RAM 读出端隐式 Bank 选择器与标签比较链串行级联的问题。
3. **直接最高命中表仲裁与读端去前递**：四张 TAGE 表的预测方向仲裁移除了旧版弱计数且 `useful == 0` 时的次高表回退链，改由编号最高的命中表直接提供方向：低对 `{表 0, 表 1}` 并行归约为 `pred_lo_taken`（均未命中时回退至双模态 `bht_pred_taken`），高对 `{表 2, 表 3}` 并行归约为 `pred_hi_hit` 与 `pred_hi_taken`，最终以 2 选 1 得到 `tage_pred_taken = pred_hi_hit ? pred_hi_taken : pred_lo_taken`。同时，预测读端直接使用 RAM 读出值，移除了 7 位训练写后读地址比较器与前递选择器，进一步缩短 150 MHz 查表关键路径。
4. **两级流水训练、地址位交换复用与按低号优先分配**：TAGE 训练保持两级流水（第一拍锁存各表训练标签、实际方向、基础预测结果以及经表内位交换后的本地训练读地址 `tage_ram_update_addr_q`，其中当索引位宽不小于 7 时对奇数表交换最高位与第 0 位、对偶数表交换最高位与第 1 位，并通过反置换恢复 `upd_idx`，省去 28 个跨表重复索引触发器；第二拍经 `read1` 读出旧表项并确定写回内容，打拍至 `tage_wr_q / tage_wr_idx_q / tage_wr_payload_q` 后于下一时钟沿写入 RAM）。训练优先级明确规定：主预测表（`provider_sel`）选择编号最高的命中表，命中且预测正确时其 `useful` 饱和加 1，预测错误时饱和减 1 并按实际方向饱和更新 2 位方向计数器；当预测错误（`tage_miss`）时，仅在编号严格高于主预测表（`higher_than_prov`）且表项无效或 `useful == 0` 的候选表中按**最低编号优先**分配单个新表项（`alloc_sel`），新表项初始化为 `useful = 2'b00` 与弱方向状态（实际跳转置 `WEAK_TAKEN = 2'b10`，实际不跳置 `WEAK_NOT_TAKEN = 2'b01`）。

单表与多表预测结构参数汇总如下表所示。

| 预测子结构 | 默认结构参数 | 存储实现方式 | 索引与标签规则 | 150 MHz 关键路径优化措施 |
| --- | --- | --- | --- | --- |
| BTB | 128 项单 Bank，60 位/项（RV32 定宽） | 1R1W 异步分布式 RAM | `PC[8:2] ^ {5'b0, PC[9], PC[10]}`；23 位标签 `PC[31:9]` | 单 Bank 避免复制 23 位比较器；训练写入后向标志省去预测期减法 |
| 双模态 BHT | 128 项（`ifu`）/ 256 项（系统默认），2 位/项 | 2R1W 异步分布式 RAM | 直接使用 `PC[PC_ALIGN_BITS +: W]`，无 GHR 异或 | 裁剪跨级外部 GHR 数据通路，读端 0/1 分别服务查询与训练 |
| TAGE 多表 | 2 至 4 表（默认 4 表），128 项/表，7 位标签，历史长度 4/8/12/16 | 每表拆分为双 64 项 2R1W 异步 RAM（`TAGE_SPLIT_64X2`） | 索引折叠自 16 位 Taken-Branch PHR；标签折叠为索引折叠循环左移 1 位 | 双 64 项 Bank 并行 3 位分块 6-LUT 标签比较；去弱项回退与去读端前递；表内地址位交换省去 28 个触发器 |
| 循环预测器 | 8 项，10 位标签，5 位计数，2 位置信度 | 触发器阵列（有效位异步复位） | `PC[PC_ALIGN_BITS +: 3]`；标签 `PC[PC_ALIGN_BITS+3 +: 10]` | 仅对 BTB 后向分支生效；共享单份次态更新逻辑按索引使能写入 |
| 移位式 RAS | 默认深度 2（`BPU_ENH_RAS_DEPTH`） | 移位寄存器栈 | 栈顶恒为 `ras_stack[0]` | 消除读端多路选择器；`query_pc_use_ras_target` 提前用 `btb_kind_is_ret` 选择而不等待标签匹配 |

#### 循环预测器、移位式 RAS 与定宽查询地址扁平化计算

增强型分支预测器内置可选的 8 项循环预测器，仅对 BTB 标记为后向分支的指令执行命中检查。当标签命中、2 位置信度高位 `loop_conf[1]` 为 1 且周期计数非零时，循环预测器覆盖 TAGE 与 BHT 的方向预测，在 `loop_iter == loop_trip - 1` 的末次迭代输出不跳转以准确退出循环。RAS 采用移位寄存器结构，调用提交（`BPKIND_CALL` 或 `BPKIND_ICALL`）时将顺序地址 `update_next_i` 压入 `ras_stack[0]` 并整体下移，返回提交（`BPKIND_RET`）时整体上移弹栈；由于栈顶恒定位于 `ras_stack[0]`，查询侧可零延迟读出返回地址，且深层函数嵌套调用不会覆写栈顶。

在定宽非压缩模式下，`enhanced_bpu` 内部维护与取指进度同步的查询地址寄存器 `query_pc_q`，直接驱动 BTB、BHT 与 TAGE 的异步读端口。为压缩关键路径，模块通过统一字递增函数 `fast_inc_pc4`（FPGA 映射为单条 `CARRY4` 进位链，ASIC 综合为并行前缀递增器）共享计算 `shared_inc_pc_plus4`（常规恢复挂起期输入架构 `pc_i`，正常推进期输入 `query_pc_q`）；保持语义由时钟使能 `query_pc_ce = cond_recovery_select_i || suspend_after_jump_active || lookup_advance_i` 显式门控，从而使顺序/恢复候选通道 `query_pc_fallthrough_next` 化简为 2 选 1 选择器。目标侧提前利用未经过标签匹配的 `btb_kind_is_ret && ras_nonempty` 在 RAS 栈顶与 BTB 目标间预选 `query_pc_btb_target`，并将不依赖 TAGE 的跳转使能归约为 `query_pc_take_fixed` 与 `query_pc_take_base_en`，使到达最晚的 `base_branch_dir_pred` 仅在末级 5 输入查找表切入 `query_pc_q` 的次态输入。每次内部 AXI AR 握手时，当前 3 位预测标志与目标地址分别写入显式双槽标量寄存器（`fetch_addr_meta_flags0_q/1_q`、`fetch_addr_meta_data0_q/1_q` 及对应的 `fetch_inst_meta_*`），避免综合推断 `RAMD32` 并隔离 TAGE 查询路径与宽目标地址端口。

在压缩指令模式下，增强型分支预测器取消 `query_pc_q` 与双槽元数据缓存，改为直接以 `ifu_c_stream` 整理后的指令地址 `pred_inst_addr` 查询预测表并同步输出预测结果。

## 6. 压缩指令流拼接与解压机制

### 6.1 RVC 压缩指令流整理器

当 `ENABLE_C` 为 1 时，`ifu_axi_master` 仍以 32 位取指字为单位从 ITCM 或外部 AXI 读取指令数据，随后由 `ifu_c_stream` 将其拆解并重组为对齐的 16 位压缩指令或 32 位标准指令流。该模块仅使用 1 个 16 位高半字暂存寄存器 `upper_half`、1 位有效标志 `upper_valid` 以及配对地址寄存器 `upper_pc`，即可覆盖全部半字起始跳转与跨 32 位字边界拼接场景。依据 RISC-V 指令编码规范，指令最低两位等于 `2'b11` 表示 32 位标准指令，否则为 16 位压缩指令。`ifu_c_stream` 按五类互斥条件输出指令：

1. **暂存高半字为 16 位压缩指令**（`upper_valid && !pending_is_32`）：直接输出 `{16'b0, upper_half}`，置 `inst_len_2_o = 1` 并输出 `upper_pc`；同时拉高 `fetch_stall_o` 对上游 `ifu_axi_master` 施加单拍背压，确保优先消费暂存半字后再接收新取指字。
2. **暂存高半字为跨字 32 位指令低半字且新取指字有效**（`upper_valid && pending_is_32 && fetch_valid_i`）：按小端序将新字低半字与暂存高半字拼接为 `{fetch_low_half, upper_half}` 输出完整 32 位指令，置 `inst_len_2_o = 0` 并输出 `upper_pc`；同时将新字高半字写入 `upper_half`，并将 `upper_pc` 高位字地址加 1（等价于 PC 加 4）以备下一拍使用。
3. **无暂存半字、新取指字有效且起始地址位于高半字**（`!upper_valid && fetch_valid_i && fetch_addr_i[1]`）：若高半字为 16 位压缩指令，直接输出 `{16'b0, fetch_high_half}` 并置 `inst_len_2_o = 1`；若高半字为 32 位指令低半字，则本拍拉低 `inst_valid_o`，仅将高半字与 `fetch_addr_i` 写入暂存寄存器，等待下一取指字到达后执行跨字拼接。
4. **无暂存半字、新取指字有效、起始地址位于低半字且低半字为 16 位压缩指令**：直接输出 `{16'b0, fetch_low_half}` 并置 `inst_len_2_o = 1`，同时将同字高半字写入 `upper_half`，其配对地址直接通过位拼接 `{fetch_addr_i[INST_ADDR_WIDTH-1:2], 2'b10}` 生成，省去加法器延迟。
5. **无暂存半字、新取指字有效、起始地址位于低半字且低半字为 32 位指令**：直接零延迟透传输出完整 32 位取指字，不占用暂存寄存器。

当发生任意跳转或流水线冲刷（`jump_flag | flush_flag`）时，`ifu_c_stream` 在当前时钟沿立即清零 `upper_valid`，丢弃旧执行路径残留的高半字；当下游停顿信号 `stall_i` 为高时，模块保持暂存状态并拉高 `fetch_stall_o` 向上游传递背压。

下图展示了启用 `ENABLE_C = 1` 后，混合 16 位压缩指令与 32 位标准指令流在半字拆分、高半字暂存、上游单拍背压以及跨字 32 位拼接过程中的周期级行为。

![IFU 压缩指令半字拆分与跨字拼接时序图](figures/ifu_rvc_stream_timing.png)

结合波形图，四种典型压缩指令流情形的逐拍行为如下：

1. **双压缩指令半字拆分与背压（T0 至 T1）**：T0 拍取指字 `0x0000` 包含两条 16 位压缩指令 `{C1, C0}`，整理器直接输出低半字 `C0`（`inst_len_2_o = 1`、`inst_addr_o = 0x0000`），并将高半字 `C1` 与地址 `0x0002` 写入暂存寄存器。T1 拍暂存高半字本身为完整 16 位指令，整理器优先输出 `C1` 并拉高 `fetch_stall_o` 对上游施加一拍背压，使下一取指字 `0x0004` 保持稳定。
2. **高半字暂存与跨字 32 位拼接（T2 至 T4）**：T2 拍消费 `0x0004` 的低半字压缩指令 `C2`，并将属于 32 位指令 `I3` 低半字的高半字 `I3L`（低两位为 `2'b11`）暂存至 `upper_half`（`upper_pc = 0x0006`）。T3 拍新取指字 `0x0008` 到达，整理器无需背压即可将 `0x0008` 的低半字 `I3H` 与 `upper_half` 按小端序拼接为完整 32 位指令 `I3`（`inst_len_2_o = 0`、`inst_addr_o = 0x0006`）输出，同时将 `0x0008` 的高半字压缩指令 `C4` 写入暂存寄存器（`upper_pc = 0x000A`），并于 T4 拍背压输出 `C4`。
3. **字边界 32 位指令直通（T5）**：T5 拍 `upper_valid` 为低且 `0x000C` 为完整 32 位指令 `I5`，整理器直接零延迟透传输出。
4. **半字入口跳转后的跨字拼接（T6 至 T8）**：若跳转落入半字边界地址 `0x0012` 且高半字 `I6L` 为 32 位指令起始，T6 拍整理器拉低 `inst_valid_o` 仅暂存 `I6L` 与 `0x0012`；T7 拍与 `0x0014` 低半字 `I6H` 拼接输出完整 32 位指令 `I6`，并继续暂存高半字 `C7` 于 T8 拍输出。

### 6.2 RVC 压缩指令组合解压器与 IF/ID 流水线寄存级

IF/ID 流水线寄存级（`ifu_pipe`）在时钟上升沿锁存来自 `ifu_axi_master` 或 `ifu_c_stream` 的指令码、指令地址、压缩长度标志以及分支预测元数据（`pred_taken`、`is_pred_branch`、`is_pred_jalr`、`pred_target`；外部 GHR 字段已裁剪）。为避免较晚到达的流水线冲刷信号直接进入有效位寄存器的使能端与数据端，`ifu_pipe` 将 `flush_flag_i` 打一拍寄存为 `flush_pending`，在下一拍通过组合与门屏蔽对外可见的 `inst_valid_o`、`pred_taken_o`、`is_pred_branch_o` 与 `is_pred_jalr_o`。当暂停信号 `stall_i` 为高时，载荷寄存器关闭更新使能以保持原有内容，而有效位寄存器的更新使能 `valid_update_en = !stall_i | flush_pending` 在 `flush_pending` 为高时仍允许清零，防止已被冲刷的指令在暂停解除后重新生效。

RVC 压缩指令解压器（`rvc_decompressor`）部署在 `ifu_pipe` 的寄存输出侧，仅在 `ENABLE_C` 为 1 时生成，采用纯组合逻辑将寄存后的 16 位压缩指令低半字 `inst_r[15:0]` 展开为等价的 32 位标准 RISC-V 指令编码，再依据 `inst_len_2_r` 选择输出解压指令或原始 32 位指令。解压器按压缩指令低两位操作码象限分类展开：

- `op == 2'b00`（紧缩寄存器访存与栈帧地址计算）：支持 `C.ADDI4SPN`（零立即数视为保留编码）、`C.LW`、`C.SW`，并在 `ENABLE_RV64 = 1` 时支持 64 位双字访存 `C.LD` 与 `C.SD`。
- `op == 2'b01`（算术逻辑、移位与控制转移）：支持 `C.ADDI`、`C.LI`、`C.ADDI16SP`（`rd == x2`）、`C.LUI`（`rd != x0, x2`）、`C.SRLI`、`C.SRAI`、`C.ANDI`、`C.SUB`、`C.XOR`、`C.OR`、`C.AND`、`C.J`、`C.BEQZ`、`C.BNEZ`；在 `ENABLE_RV64 = 0` 时 `funct3 == 3'b001` 展开为 `C.JAL`，在 `ENABLE_RV64 = 1` 时展开为 `C.ADDIW`，同时支持 `C.SUBW` 与 `C.ADDW`。
- `op == 2'b10`（栈指针相对访存与寄存器间操作）：支持 `C.SLLI`、`C.LWSP`（`rd != x0`）、`C.SWSP`、`C.JR`、`C.MV`、`C.EBREAK`、`C.JALR`、`C.ADD`，并在 `ENABLE_RV64 = 1` 时支持 `C.LDSP`（`rd != x0`）与 `C.SDSP`。

解压器内部通过局部编码辅助函数集中完成 I、R、S、B、U、J 六种标准 32 位格式的立即数位重组与寄存器索引扩展（3 位紧缩寄存器索引自动展开至 `x8` 至 `x15`），减少下游译码级的重复拼接逻辑。所有未实现或属于规范保留空间的 16 位编码均统一输出全零非法指令码 `INST_NONE`，交由后续译码与异常处理流水级按非法指令异常响应。

## 7. 周期级具体工作实例

为说明取指前端各子模块在具体指令地址下的协同过程，以下给出三个覆盖 TAGE/BTB/PHR 预测与恢复、ITCM/AXI 路由切换与批次过滤，以及 RVC 跨边界拼接与环形缓存流转的周期级工作实例。

### 7.1 实例一：ITCM 窗口内 TAGE/BTB 联合查询、PHR 推测移位与条件分支回滚

假设处理器配置为五级流水线定宽模式（`ENABLE_C = 0`、`ENABLE_BPU_ENHANCED = 1`、`ENABLE_BPU_TAGE = 1`、`BPU_BTB_SETS = 128`、`BPU_TAGE_TABLES = 4`、`BPU_TAGE_ENTRIES = 128`、`BPU_TAGE_TAG_WIDTH = 7`），代码位于 ITCM 地址窗口内（`ITCM_BASE_ADDR = 0x0800_0000`）。当前架构与推测路径历史均为 `tage_arch_phr_q = tage_spec_phr_q = 16'h00A5`；地址 `0x0800_0108` 处为条件分支指令 `B0`（实际不应跳转），其 BTB 表项已训练有效，存储类别 `BPKIND_BRANCH` 与目标地址 `0x0800_0240`，且 TAGE 表 2 命中并保存强跳转计数 `2'b11`。

| 时钟周期 | `pc_o` / `query_pc_q` | 内部路由与存储操作 | BTB / TAGE / PHR 行为 | `ifu_axi_master` 与 `ifu_pipe` 状态 |
| --- | --- | --- | --- | --- |
| T0 | `0x0800_0108` | `hit_itcm = 1`，`itcm_req_o = 1`，`itcm_addr_o = 17'h0_0108`，`ifu_arid = 2'd0` | `btb_idx = (7'h42 ^ 7'h00) = 7'h42` 命中 `BPKIND_BRANCH`（目标 `0x0800_0240`）；TAGE 表 2 在 `u_tage_ram_b0/b1` 并行 6-LUT 标签比较命中，`pred_hi_hit = 1`、`pred_hi_taken = 1`、`branch_taken = 1`；提取路径比特 `pred_phr_bit = PC[2] ^ PC[4] = 1'b0 ^ 1'b0 = 1'b0` | `pc_ring[0] <= 0x0800_0108`，双槽元数据 `addr_slot[0]` 存入 `{taken=1, branch=1, jalr=0, target=0x0800_0240}`；`tage_spec_phr_q` 次态为 `16'h014A` |
| T1 | `0x0800_0240` | `itcm_req_o = 1`，`itcm_addr_o = 17'h0_0240`；ITCM 返回 `B0`（`itcm_rvalid_i = 1`） | `tage_spec_phr_q = 16'h014A` 参与 `0x0800_0240` 的 TAGE 查询，BTB 未命中，顺序步进至 `0x0800_0244` | `ifu_axi_master` 直通输出 `B0`，`fetch_pred_taken = 1`；上升沿打入 `ifu_pipe` |
| T2 | `0x0800_0244` | 发起 `0x0800_0244` 取指；ITCM 返回 `0x0800_0240` 处指令 `T0` | 顺序查询未命中 | `ifu_pipe` 向 IDU 输出 `B0`（`inst_addr_o = 0x0800_0108`、`pred_taken_o = 1`、`pred_target_o = 0x0800_0240`） |
| T3–T4 | `0x0800_0248`、`0x0800_024C` | 连续沿预测路径取指 `T1`、`T2` | `tage_spec_phr_q` 保持 `16'h014A` | `B0` 进入派遣与 EXU 级执行；`T0`、`T1` 依次送往 IDU |
| T5 | `0x0800_0250` | EXU 判定 `B0` 实际不跳转，拉高 `cond_rollback_redirect_i = 1`、`jump_flag_i = 1`、`cond_recovery_pc_i = 0x0800_010C` | `cond_recovery_select_i = 1`、`cond_recovery_taken_i = 0`；上升沿 `query_pc_q <= 0x0800_010C`，`tage_spec_phr_q <= tage_arch_phr_q (16'h00A5)` | `ifu_ifetch` 通过 `PC_BANK_COND` 通道锁存 `0x0800_010C`；`fifo_cleanup_pending_q <= 1`，`flush_pending <= 1` |
| T6 | `0x0800_010C` | `live_arid = 2'd1`，`itcm_req_o = 1`，`itcm_addr_o = 17'h0_010C`；ITCM 返回旧路径 `0x0800_0250` 指令（`ifu_rid = 2'd0`） | 使用恢复后的 `tage_spec_phr_q = 16'h00A5` 立即正常查询 `0x0800_010C`（无额外挂起周期） | `ifu_rid (0) != live_arid (1)`，旧响应被静默丢弃；`flush_pending = 1` 屏蔽 `inst_valid_o = 0`；同时 `bp_enh_update_valid_i` 触发 TAGE 两级训练，将表 2 计数由 `2'b11` 递减至 `2'b10`、`useful` 饱和减 1，并在表 3 分配弱不跳项 `2'b01` |
| T7 | `0x0800_0110` | ITCM 返回批次 1 首条恢复指令 `C0`（`0x0800_010C`） | 正常顺序查询 | `resp_batch_match = 1`，`C0` 直通打入 `ifu_pipe`，T8 拍有效输出至 IDU |

### 7.2 实例二：ITCM 至外部 AXI 跨边界切换与跨通路互斥保序

假设处理器正在 ITCM 尾部顺序取指，地址 `0x0801_FFFC` 为一条 `JAL` 指令，跳转到位于外部 SRAM（经外部 AXI4-Full 总线访问）的目标地址 `0x8000_0000`。

| 时钟周期 | `S_AXI_ARADDR` | `hit_itcm` | 路由器在途计数与预寄存标志 | 路由器通道动作与保序机理 |
| --- | --- | :---: | --- | --- |
| T0 | `0x0801_FFFC` | 1 | `itcm_inflight_cnt_q = 0`，`axi_inflight_cnt_q = 0`；`itcm_can_issue_q = 1`，`axi_can_issue_q = 1` | `itcm_req_o = 1` 握手成功（`itcm_fire = 1`），`itcm_req_id_q <= 2'd0`；次态 `itcm_inflight_cnt_next = 1`，因此上升沿更新 `axi_can_issue_q <= 0`（阻断外部 AXI 提前发射） |
| T1 | `0x8000_0000` | 0 | `itcm_inflight_cnt_q = 1`，`axi_can_issue_q = 0` | 尽管 `0x8000_0000` 未命中 ITCM 且希望访问外部总线，但因 `axi_can_issue_q = 0`，`M_AXI_ARVALID` 与 `S_AXI_ARREADY` 均保持为 0，PC 冻结在 `0x8000_0000`；同拍 ITCM 返回 `0x0801_FFFC` 指令（`itcm_rvalid_i = 1`）并被上游 `S_AXI_RREADY = 1` 退休（`itcm_r_retire = 1`），`itcm_inflight_cnt_next` 归零，上升沿置位 `axi_can_issue_q <= 1` |
| T2 | `0x8000_0000` | 0 | `itcm_inflight_cnt_q = 0`，`axi_can_issue_q = 1` | `M_AXI_ARVALID = 1` 向外部总线发出 `0x8000_0000` 读请求并握手（`axi_ar_fire = 1`）；次态 `axi_inflight_cnt_next = 1`，上升沿置位 `axi_r_pending_q <= 1`、`itcm_can_issue_q <= 0` |
| T3–T4 | `0x8000_0004` | 0 | `axi_inflight_cnt_q = 1`，`axi_can_issue_q = 1` | 外部总线继续发起 `0x8000_0004` 读请求；待 `M_AXI_RVALID` 返回 `0x8000_0000` 响应且 `M_AXI_RLAST = 1` 时递减 `axi_inflight_cnt_q`，全程严格保证 `0x0801_FFFC` 先于 `0x8000_0000` 进入 `ifu_axi_master` |

### 7.3 实例三：RVC 混合指令流跨 32 位边界拼接与 4 项环形 PC 缓冲协同

假设启用 `ENABLE_C = 1`，且下游译码级无外部暂停，ITCM 中自 `0x0800_0000` 起的三个 32 位存储字依次为：
- `0x0800_0000`：`{16'h4501 (C.LI a0, 0), 16'h0001 (C.NOP)}`（两条 16 位压缩指令，低两位均不为 `2'b11`）；
- `0x0800_0004`：`{16'h0513 (32 位 ADDI 低半字), 16'h0505 (C.ADDI a0, 1)}`（低半字为 16 位压缩指令，高半字低两位为 `2'b11`，属于 32 位指令起始半字）；
- `0x0800_0008`：`{16'h8082 (C.JR ra), 16'h0015 (32 位 ADDI 高半字)}`（低半字为跨字 32 位指令高半字，高半字为 16 位压缩指令）。

| 时钟周期 | `ifu_axi_master` 环形缓冲与 FIFO 状态 | `ifu_c_stream` 输入与 `fetch_stall_o` | `upper_valid` / `upper_half` / `upper_pc` | 送入 `ifu_pipe` 与解压结果 |
| --- | --- | --- | --- | --- |
| T0 | `ring_out_ptr = 0`（`0x0800_0000`）直通输出，`inst_fifo_count = 0`；同时发出 `0x0800_0004` 取指并写入 `pc_ring[1]` | `fetch_addr_i = 0x0800_0000`，`fetch_stall_o = 0` | 拍初 `0`；拍末锁存 `1 / 16'h4501 / 0x0800_0002`（由位拼接生成） | 输出 `C.NOP`（`inst_addr = 0x0800_0000`，`inst_len_2 = 1`），下一拍由 `rvc_decompressor` 展开为 `ADDI x0, x0, 0` |
| T1 | 因 `fetch_stall_o = 1` 引起 `stall_axi_i = 1`，ITCM 返回的 `0x0800_0004` 压入 `inst_fifo_data[0]`（`inst_fifo_count` 变为 1，`ring_resp_ptr` 推进至 2 而 `ring_out_ptr` 保持为 1） | `fetch_stall_o = 1`（优先消费暂存半字） | 拍初 `1 / 16'h4501 / 0x0800_0002`；拍末清零 `upper_valid <= 0` | 输出 `C.LI a0, 0`（`inst_addr = 0x0800_0002`，`inst_len_2 = 1`），下一拍展开为 `ADDI a0, x0, 0` |
| T2 | `inst_fifo_count = 1` 弹出 `0x0800_0004` 指令字并从 `pc_ring[1]` 读出配对地址；同时接收 `0x0800_0008` 响应 | `fetch_addr_i = 0x0800_0004`，`fetch_stall_o = 0` | 拍初 `0`；拍末锁存 `1 / 16'h0513 / 0x0800_0006` | 输出 `C.ADDI a0, 1`（`inst_addr = 0x0800_0004`，`inst_len_2 = 1`） |
| T3 | `pc_ring[2]` 弹出 `0x0800_0008` 指令字 `{16'h8082, 16'h0015}` | `fetch_addr_i = 0x0800_0008`，`fetch_stall_o = 0`（因 `pending_is_32 = 1` 不施加背压） | 拍初 `1 / 16'h0513 / 0x0800_0006`；拍末锁存 `1 / 16'h8082 / 0x0800_000A`（高位字地址加 1） | 按小端序拼装 `{16'h0015, 16'h0513} = 32'h0015_0513`（`ADDI a0, a0, 1`），`inst_addr = 0x0800_0006`，`inst_len_2 = 0`，绕过解压器直通 |
| T4 | `fetch_stall_o = 1` 再次暂停上游，后续取指字安全暂存于 `inst_fifo_data` | `fetch_stall_o = 1` | 拍初 `1 / 16'h8082 / 0x0800_000A`；拍末清零 `upper_valid <= 0` | 输出 `C.JR ra`（`inst_addr = 0x0800_000A`，`inst_len_2 = 1`），下一拍展开为 `JALR x0, ra, 0` |
