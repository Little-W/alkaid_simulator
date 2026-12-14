[返回 SoC 系统级总索引](00_soc_system_overview.md)

# 第 3 章 派遣与地址生成单元（DISPATCH 与 AGU）设计

## 3.1 模块定位与整体架构

DISPATCH（Dispatch Unit，指令派遣单元）位于 IDU（Instruction Decode Unit，指令译码单元）与 EXU（Execution Unit，执行单元）之间，是 Alkaid 处理器实现“轻度乱序单发射、有限乱序完成”微架构的派遣控制枢纽。该模块接收来自译码级的指令译码总线、立即数、PC（Program Counter，程序计数器）、寄存器堆读数据、分支预测信息以及来自 WBU（Write-Back Unit，写回单元）和执行级的完成反馈，在指令进入执行级之前完成数据冒险检查、非 HDU（Hazard Detection Unit，数据冒险检查单元）条件因式分解仲裁、操作数选择、等待槽多源旁路唤醒、访存与分支地址预计算、CSR（Control and Status Register，控制状态寄存器）读预译码、字节写选通计算，以及 LSU L0 Cache 命中预检或早期 DTCM（Data Tightly Coupled Memory，数据紧耦合存储器）读发起。

模块内部由六个紧密协作的功能子单元组成：一是例化于派遣级内部的 HDU（`u_hdu`），负责维护 `commit id` 记分牌、检测 RAW（Read-After-Write，写后读）、WAW（Write-After-Write，写后写）、结构冒险与屏障指令，并生成执行级本地旁路源编码；二是并行非 HDU 条件因式分解与单发射仲裁逻辑，将独立于 HDU 的发射、捕获、停顿与记分牌分配条件先行归约，把较晚到达的 WAW 与 RAW 阻塞推迟至末级单层 LUT（Look-Up Table，查找表）汇合，支撑 150 MHz 频点下的时序收敛；三是单条目等待槽与多源唤醒控制，在发生 RAW 冒险时暂存受阻指令、支持后续无依赖指令与向前条件分支绕行发射，并在五级流水线中支持 WBU 同拍提交与 EXU/LSU/MUL（Multiplier Unit，乘法单元）旁路共同唤醒；四是组合译码分发与预译码子单元（`dispatch_logic` 及顶层预译码逻辑），将 43 位译码信息总线按 6 类功能组拆分为独立控制信号，完成两级并行 CSR 读预译码（`encode_csr_read_sel`）以及 ALU（Arithmetic Logic Unit，算术逻辑单元）操作数与结果选择位组装；五是地址预计算逻辑与 AGU（Address Generation Unit，地址生成单元，`agu`），负责基址先行归约与高低位拆分的访存有效地址生成、4 位进位选择加 Kogge-Stone 并行前缀分支目标预计算、字节写选通及边界对齐检查；六是访存快速路径预检子单元与派遣至执行流水级边界（`dispatch_pipe`），在常规配置下维护 LSU L0 Cache 标签目录镜像与 `hot_cache_pending_match` 读后写旁路，在五级 RV32 非寄存 DTCM 性能配置下则直接切换为低位进位解耦的早期 DTCM 读发起通道。

![DISPATCH 与 AGU 内部架构图](figures/dispatch_arch.png)

## 3.2 参数化配置与三级、四级、五级流水线结构

DISPATCH 通过综合期参数控制流水线深度、指令集扩展裁剪及微架构加速特性。所有可选扩展在关闭时均通过条件生成块完全隔离并置为常量零，避免冗余寄存器或组合逻辑残留。外部全局分支历史数据通路已在增强 BPU（Branch Prediction Unit，分支预测单元）重构中裁剪，模块接口不再传递外部 GHR（Global History Register，全局历史寄存器）信号。

| 参数名 | 默认值 | 取值范围 | 功能说明 |
| --- | ---: | --- | --- |
| `PIPELINE_STAGES` | 5 | 3、4、5 | 控制派遣级流水线形态，选择组合直通或流水线寄存边界、等待槽模式及地址预计算路径 |
| `ENABLE_RV64` | `1'b0` | `1'b0`、`1'b1` | 控制 64 位整数、字操作、双字访存（`LWU`/`LD`/`SD`）及 8 字节写选通逻辑 |
| `ENABLE_ZBA` | `1'b0` | `1'b0`、`1'b1` | 控制 `Zba` 地址生成扩展（`SH1ADD`/`SH2ADD`/`SH3ADD`）控制位分发 |
| `ENABLE_ZBB` | `1'b0` | `1'b0`、`1'b1` | 控制 `Zbb` 基础位操作扩展控制位及 ALU 结果选择编码 |
| `ENABLE_ZBS` | `1'b0` | `1'b0`、`1'b1` | 控制 `Zbs` 单比特操作扩展（`BSET`/`BEXT`/`BCLR`/`BINV`）控制位分发 |
| `ENABLE_ZBC` | `1'b0` | `1'b0`、`1'b1` | 控制 `Zbc` 无进位乘法扩展指令集支持 |
| `ENABLE_C` | `1'b0` | `1'b0`、`1'b1` | 控制 16 位压缩指令长度标志寄存与链接偏移（+2/+4）选择 |
| `ENABLE_A` | `1'b0` | `1'b0`、`1'b1` | 控制原子内存操作控制位寄存、早期 DTCM 读候选排除及 LSU L0 Cache 候选排除 |
| `ENABLE_MISALIGNED_DATA` | `1'b0` | `1'b0`、`1'b1` | 在 RV32 配置下允许硬件处理非自然边界访存，抑制地址边界检查异常 |
| `ENABLE_LSU_HOT_CACHE` | `1'b0` | `1'b0`、`1'b1` | 控制访存快速路径预检；满足五级 RV32 非寄存 DTCM 条件时启用早期 DTCM 读，否则启用 LSU L0 Cache 标签镜像 |
| `LSU_HOT_CACHE_DEPTH` | 2 | 1~128 | LSU L0 Cache 总条目数，内部向上规范化为 2 的幂次（早期 DTCM 读模式下不生成目录） |
| `LSU_HOT_CACHE_WAYS` | 1 | 1、2 | LSU L0 Cache 相联路数，支持 1 路直接映射或 2 路组相联 |
| `ENABLE_BPU_ENHANCED` | `1'b0` | `1'b0`、`1'b1` | 控制增强型 BPU 地址预计算、条件分支恢复 PC 寄存及五级流水线提交回滚边界 |

在五级 RV32 非寄存 DTCM 配置下，模块内部自动派生本地参数 `USE_EARLY_DTCM_READ = ENABLE_LSU_HOT_CACHE && !ENABLE_RV64 && (PIPELINE_STAGES == 5) && (DTCM_REGISTER_RDATA == 0)`。当该参数为 1 时，派遣级以低位进位解耦的早期 DTCM 读逻辑替代 64 项 LSU L0 Cache 目录与冲突匹配树，同时保持单周期 DTCM 加载返回能力。

不同 `PIPELINE_STAGES` 配置下，派遣级的流水线寄存器位置、等待槽策略与地址生成结构存在明确分工，以在面积、延迟与吞吐之间取得平衡。

| 特性维度 | 三级流水线（`PIPELINE_STAGES == 3`） | 四级流水线（`PIPELINE_STAGES == 4`） | 五级流水线（`PIPELINE_STAGES == 5`） |
| --- | --- | --- | --- |
| 派遣至执行边界（`dispatch_pipe`） | 组合直通，无流水线寄存器 | 扁平化流水线寄存（主载荷暂停冻结，有效位异步复位） | 扁平化寄存打拍（主载荷暂停冻结，有效位异步复位） |
| 等待槽捕获与轻度乱序 | 启用等待槽，仅由 WBU 提交唤醒 | 关闭等待槽捕获，数据冒险直接暂停译码级 | 完整启用等待槽捕获、无依赖指令绕行及向前条件分支绕行 |
| 等待槽同拍 WBU 提交唤醒 | `rs1` 与 `rs2` 均允许同拍 WBU 提交唤醒 | 不启用等待槽 | `rs2` 与非访存 `rs1` 允许同拍 WBU 提交唤醒，防止双源错失旁路窗口 |
| 执行级旁路与 AGU 前递表 | 关闭执行级旁路与 AGU 前递表 | 启用 ALU、LSU 与 MUL 本地旁路及 4 槽 AGU 前递表 | 启用 ALU、LSU 与 MUL 本地旁路及 4 槽 AGU 前递表 |
| 等待槽目的寄存器比较 | 当前周期组合比较 5 位寄存器编号 | 不使用等待槽比较 | 上一拍利用 `next_reg*_raddr_i` 提前比较并寄存 1 位结果 |
| 访存与分支地址加法器 | 默认共享加法器（增强 BPU 时预计算） | 默认共享加法器（增强 BPU 时预计算） | 基址先行归约的高低位拆分访存加法器与 4 位 CSA 加 Kogge-Stone 分支目标加法器 |
| 访存快速预检路径 | 可选 LSU L0 Cache 目录镜像 | 可选 LSU L0 Cache 目录镜像 | RV32 非寄存 DTCM 下启用早期 DTCM 读，其余配置可选 LSU L0 Cache 镜像 |
| 延迟冲刷回滚与提交边界 | 关闭延迟回滚；同拍同步异常直接取消分配 | 启用延迟冲刷回滚与异常发射暂停保持 | 启用延迟冲刷回滚；增强 BPU 下额外启用提交回滚与预写抑制 |

在三级流水线配置中，派遣与执行在同一时钟周期完成。为防止全局暂停导致同一取指响应被重复执行，派遣级维护单比特已消费标志 `stage3_issue_consumed_q`：当前指令被接收后置位，在收到冲刷、中断或译码级推进时清零，等待槽发射不会改变该标志。若同拍出现同步异常（`stage3_sync_trap_i`）、中断（`int_assert_i`）或非链接跳转引发的冲刷，`stage3_allocation_killed` 立即抑制本拍 `commit id` 分配，防止未实际写回的指令永久占用记分牌条目。此外，三级配置开放 `stage3_tag_query_valid_i` 与 `stage3_tag_query_id_i` 反查端口，供 WBU 依据紧凑 `commit id` 查回目的寄存器地址，并输出 `stage3_arch_live_o` 与 `pipe_stage3_ticket_valid_o` 确认直连执行结果的有效性。

在四级与五级流水线配置中，`dispatch_pipe` 实例化扁平化主载荷寄存器组（去除与 `inst_q[31:20]` 重复的 `csr_addr_q`）与独立异步复位的有效位/执行单元请求标志寄存器。暂停有效（`stall_flag_i[CU_STALL_DISPATCH] == 1`）时，主载荷寄存器冻结以降低动态翻转功耗；冲刷有效（`stall_flag_i[CU_FLUSH]` 或 `stall_flag_i[CU_STALL_ID]` 为高）时，仅将指令有效位清零注入气泡而不必清零宽数据寄存器。当五级流水线同时开启 `ENABLE_BPU_ENHANCED` 时，模块内额外生成提交回滚边界寄存器（`retire_rollback_valid_q`、`retire_rollback_commit_id_q`）：捕获来自 CLINT（Core-Local Interruptor，核内本地中断控制器）的原始异常事件（`retire_raw_event_i`）时，立即对已寄存的最近一次写回分配发出预写抑制（`wb_alloc_prewrite_inhibit_o`），并在后续中断确认（`int_assert_i`）时触发 `wb_alloc_rollback_o` 精确回收记分牌与写回编号表。

## 3.3 并行非 HDU 条件因式分解与 150 MHz 时序收敛机理

在五级流水线面向 150 MHz 频点的时序收敛过程中，派遣级的组合关键路径主要集中在四条链路：一是 `u_hdu` 输出的 WAW/RAW 冒险经由发射、捕获与停顿控制回环至 `hazard_stall_o`、`id_payload_advance` 及 `hdu_alloc_accept` 的串行共享链；二是晚到的乘法旁路（`exu_mul_bypass_valid_i`）经由等待槽就绪判断扇出至 `issue_from_wait` 与下游操作数选择器的多级逻辑锥；三是 12 位扁平 CSR 地址译码位于 `issue_from_wait` 之后形成的串行译码路径；四是 32 位访存地址进位链与早期 DTCM 命中判定串联。针对前三类控制路径，当前 RTL 在 `dispatch` 与 `dispatch_pipe` 中实施了系统性的并行因式分解与到达时间重排（第四类路径详见第 3.5 节）。

### 3.3.1 指令分组并行展开与 `ex_info_bus_i` 共享编码

派遣级首先根据 `dec_info_bus_i[2:0]` 将输入指令解码为 6 个互斥功能组：ALU、BJP（Branch and Jump Unit，分支与跳转单元）、MULDIV（Multiply and Divide，乘除单元）、CSR、MEM（Memory，访存类）与 SYS（System，系统类）。为避免多层 LUT2/LUT3 串联，当前实现直接由 `dec_info_bus_i` 并行展开 `current_mul_op`、`current_bjp_cond_direct` 与 `current_mem_store_direct`，同步组装 9 位紧凑类别控制字 `current_class_ctrl`。同时，派遣级与 `u_hdu` 共享已经寄存的 3 位执行属性总线 `ex_info_bus_i`，直接定义 `current_is_mem_inst`、`current_is_store` 与 `current_bjp_cond_compare`（因 IDU 已保证 `JALR` 的 `DECINFO_BJP_JUMP` 置高，条件分支仅需判断 `ex_info_bus_i == EX_INFO_BJP && !dec_info_bus_i[DECINFO_BJP_JUMP]`），将 HDU 内部的 `rs1/rs2_can_lsu_bypass` 逻辑折叠为单级 LUT4/LUT5。

### 3.3.2 发射、捕获、停顿与分配主锥的非 HDU 因式分解

传统实现将 `current_waw_blocked`、`current_struct_blocked`、`hdu_barrier_hazard` 与 `current_rs1/rs2_dep_blocked` 过早并入发射窗口、捕获窗口与停顿条件，导致 `u_hdu` 之后再串联 3~4 级控制逻辑。当前 RTL 通过以下四项因式分解将 HDU 冒险完全抽离至各输出端点的末级 LUT：

1. **条件分支绕行项与常规发射窗口解耦**：利用条件分支既不写目的寄存器也非系统屏障的架构不变量（恒满足 `!current_nonraw_blocked` 与 `!current_waw_wait_queue`），将依赖 `wait_ready` 的向前条件分支绕行条件（`current_can_issue_bjp_pass_pre`）从静态绕行窗口（`current_can_ooo_issue_static`）中拆出，先行计算完全不依赖 HDU 的 `current_can_issue_no_bjp_no_hdu` 与 `current_can_issue_if_raw_ready_no_hdu`，防止综合工具将 `current_nonraw_blocked` 反向提取到 `wait_ready` 之后。
2. **双分支停顿主锥与末级单层 LUT5 汇合**：并行计算完全独立于 HDU 的有 RAW 阻塞与无 RAW 阻塞两路停顿前驱（`qstall_if_raw_no_hdu` 与 `qstall_if_noraw_no_hdu`），先分别并入到达较早的结构与屏障冒险（`current_struct_blocked || hdu_barrier_hazard`）生成 `qstall_if_raw_no_waw` 与 `qstall_if_noraw_no_waw`，最后利用单级 5 输入 LUT 将最晚到达的 `current_waw_blocked` 与 `current_rs1_dep_blocked || current_rs2_dep_blocked` 汇合为 `queue_stall`（即 `hazard_stall_o`）。
3. **并行 `id_payload_advance` 推进路径**：在四级与五级流水线中，ID 级停顿在逻辑上等价于 `stall_flag_i[CU_STALL_DISPATCH] || queue_stall`。当前实现将 `CU_STALL_DISPATCH` 与结构/屏障冒险提前并入非 WAW 分支（`id_stall_if_raw_no_waw` 与 `id_stall_if_noraw_no_waw`），使 `id_payload_advance` 与 `hazard_stall_o` 并行由各自末级单层 LUT5 输出，不再串行经过 `queue_stall` 去驱动 `u_hdu` 依赖寄存器及 `current_wait_*_match_q` 的时钟使能端。
4. **记分牌分配与等待槽更新去回环**：记分牌分配使能 `hdu_alloc_accept` 按等待槽发射与当前指令发射拆为两路（`hdu_alloc_wait_gate` 与 `hdu_alloc_cur_gate_no_waw`），当前发射路径在末级单层 LUT6 中汇合 WAW 与 RAW 阻塞；等待槽捕获使能 `wait_capture_update` 与退休事件 `wait_retire_event_q` 同样基于 `*_no_hdu` 前驱直接以全局暂停和末级 WAW/结构阻塞门控，完全切断经由 `queue_stall` 的反馈回环；同时在四级与五级配置中，`current_wait_*_match_q` 的数据选择端 `current_wait_match_use_cur` 直接复用 `capture_current_pre_no_hdu`，因为 `id_payload_advance` 有效时已保证无全局暂停与非 RAW 阻塞。

### 3.3.3 按到达时间拆分的等待槽唤醒锥与 CSR 读预译码前移

在等待槽唤醒路径上，外部旁路编号比较（`wait_rs*_lsu_prior_match`、`wait_rs*_lsu_hot_match`、`wait_rs*_alu_hit`、`wait_rs*_mul_hit`）在单处统一计算并由 `wait_bypass_src_op*` 与 `wait_ready`/`issue_wait_pre` 共用，消除重复比较器。随后，等待槽就绪判断按信号到达时间分为三级：第一级先行合并本地已寄存来源（`wait_rs*_ready_local`，含本地就绪位、LSU 旁路与 AGU 前递）；第二级并入到达次早的 ALU 旁路与 WBU 同拍提交（`wait_rs*_ready_no_mul`）；第三级在 `wait_ready` 与 `issue_wait_pre` 的末级 5 输入 LUT 中直接注入最晚到达的乘法旁路 `wait_rs*_mul_hit`，使 `exu_mul_bypass_valid_i` 距离 `issue_from_wait` 仅隔 2 级 LUT6。

在指令译码输出路径上，CSR 读预译码函数 `encode_csr_read_sel` 将原有 12 位扁平 `case` 拆解为高 8 位地址组匹配（`csr_addr[11:4]` 匹配 `0x30`、`0x32`、`0x34`、`0xB0`、`0xB8`、`0xC0`、`0xC8`、`0xF1`）与低 4 位偏移（`csr_addr[3:0]`）两级并行译码，并从 `dispatch_pipe` 前移至 `dispatch` 的 `issue_from_wait` 多路器之前。等待槽在捕获指令时仅额外寄存 5 位 `wait_csr_read_sel_q`，发射时由 `issue_from_wait` 直接二选一输出 `issue_csr_read_sel`，消除了 `issue_from_wait -> issue_inst -> 6 级预译码 -> csr_read_sel_q` 的串行路径。类似地，五级配置在当前路径与等待槽路径上并行计算 5 位 `alu_result_sel_o` 的关键最低位 `alu_result_sel_o[0]`，最后由 `issue_from_wait` 二选一，避免唤醒控制信号串入 39 位 ALU 控制字编码器。

## 3.4 单条目等待槽、多源旁路唤醒与提交编号管理

### 3.4.1 轻度乱序发射仲裁与目的寄存器编号提前比较

单发射仲裁遵循“等待槽就绪优先于当前指令”的原则。当等待槽有效（`wait_valid_live == 1`）、两个源操作数均已就绪（或被同拍旁路/提交唤醒），且未遭遇记分牌队列满阻塞（`!(wait_reg_we && hdu_fifo_full)`）时，派遣级优先从等待槽发射指令（`issue_from_wait`）。若等待槽当前被占用但尚未就绪，满足以下两类条件之一的当前指令允许绕过等待槽提前发射，实现轻度乱序单发射：一是常规非屏障指令（不属于分支跳转、CSR、SYS、存储或非法指令），且与等待槽目的寄存器不存在 RAW 或 WAW 数据冒险；二是在四级与五级配置下，无等待槽寄存器依赖的向前条件分支指令（`dec_imm_i[MSB] == 0`）同样允许绕过受阻等待槽提前发射。若绕行发射的向前条件分支在执行级触发分支预测失败冲刷，派遣级通过单比特寄存标志 `preserve_wait_on_flush` 与 `dispatch_flush_preserve_q` 保护更早进入等待槽的合法指令，使其在冲刷周期内不被误清除。

在五级与三级配置中，当等待槽空闲（或槽中旧指令恰在本拍发射腾出空间）且未处于冲刷保护状态时，非屏障、无 WAW 冒险且无结构冒险的可入队指令若因 RAW 阻塞无法当拍发射，或依赖于同拍正从等待槽发射的旧指令，即被捕获存入单条目等待槽。等待槽同步保存译码总线、立即数、PC、指令字、源操作数数据、目的寄存器地址、写使能、依赖的 `commit id`、9 位紧凑类别控制字 `wait_class_ctrl_q`、预计算的分支目标 `wait_bjp_addr_r` 以及 5 位 CSR 读预译码结果 `wait_csr_read_sel_q`。

为消除 5 位寄存器编号比较器对暂停信号 `hazard_stall_o` 的延迟影响，四级与五级配置采用目的寄存器编号提前比较机制。在译码级推进的前一拍，派遣级利用译码级前瞻输出的下一条指令寄存器地址（`next_reg1_raddr_i`、`next_reg2_raddr_i`、`next_reg_waddr_i`），并行计算其与当前指令目的寄存器 `reg_waddr_i` 以及当前等待槽目的寄存器 `wait_reg_waddr` 的 6 组 5 位相等比较结果。在 `id_payload_advance` 有效时，由 `current_wait_match_use_cur` 驱动末级二选一多路器并将 3 位比较结果寄存为 `current_wait_rs1_match_q`、`current_wait_rs2_match_q` 与 `current_wait_rd_match_q`。下一拍判断当前指令与等待槽的 RAW/WAW 依赖时，直接读取单比特寄存结果而无需经过 5 位比较器。

### 3.4.2 五级流水线等待槽同拍提交唤醒与多源旁路捕获

派遣级协调 GPR（General-Purpose Register，通用寄存器堆）、WBU 写回提交、执行级本地旁路与 AGU 专属前递表四类数据来源，其唤醒与数据捕获规则如下：

1. **执行级本地旁路（窄控制通道）**：四级与五级配置中，ALU、LSU 与 MUL 完成运算时仅向派遣级广播 1 位有效标志与 2 位 `commit id`，宽操作数保留在执行级本地旁路数据总线中。派遣级输出 2 位旁路源编码 `bypass_src_op1_o` 与 `bypass_src_op2_o`（`2'b00` 表示无旁路、`2'b01` 表示 ALU、`2'b10` 表示 LSU、`2'b11` 表示 MUL），并配合 `bypass_bank_op1_o`/`bypass_bank_op2_o` 指示 ALU 双存储体编号。多路同时命中时，唤醒优先级固定为 **LSU > MUL > ALU**。
2. **LSU 读响应分级寄存**：为隔断外部总线读响应信号直接扇出至 HDU 与等待槽控制，普通总线读完成标志（`exu_lsu_normal_bypass_valid_q`）与 DTCM 前瞻读完成标志（`exu_lsu_dtcm_bypass_valid_q`）均在派遣级本地寄存一拍，仅 LSU L0 Cache 或早期 DTCM 命中保留同拍旁路（`lsu_hot_bypass_valid_local`）。三类 LSU 旁路按 **DTCM 前瞻 > 已寄存普通读响应 > L0/早期 DTCM 命中** 顺序仲裁。当源操作数命中已寄存普通读响应时，派遣级直接用 `exu_lsu_bypass_bank_data_i` 替换送往流水线寄存器的操作数，并将对应 `bypass_src_op*` 清零，复用执行级已有响应数据而无需新增宽寄存器。
3. **五级流水线等待槽同拍 WBU 提交唤醒**：等待槽持续监听 `commit_valid_i` 与 `commit_id_i`（在四级与五级配置中，WBU 输出 `commit_valid_i` 前已过滤 `x0`，因此 `commit_wait_wakeup` 直接复用单拍寄存的 `commit_valid_i`；三级配置保留 `commit_reg_we_i || commit_reg_waddr_i != ZeroReg` 条件以兼容 WAW 抑制写回场景）。当等待槽中指令的双源操作数在同一周期分别由 WBU 提交与 EXU/MUL 旁路满足时，若等待槽仅在时钟沿锁存 WBU 数据而推迟一拍发射，将会错失仅维持一拍的 EXU/MUL 旁路窗口。为此，当前五级配置开放了 `wait_rs2_commit_hit`（所有指令有效）与 `wait_rs1_commit_hit`（排除访存指令，即 `(PIPELINE_STAGES == 3) || !wait_is_mem_inst`，防止将 `commit_reg_wdata_i` 多路器串入等待槽访存地址加法器），使等待槽在 WBU 提交同拍即可通过 `wait_rs*_rdata_fast` 捕获提交数据并立即联合另一侧旁路完成单周期唤醒发射。
4. **AGU 专属前递表与无门控快速基址选择**：四级与五级配置内置深度为 $2^{\text{COMMIT\_ID\_WIDTH}}$（默认 4 槽）的 `agu_forward_data` 数组，缓存 ALU（`exu_alu_agu_forward_valid_i`）与 LSU（`exu_lsu_bypass_valid_i`）的写回值（同拍写同一槽位时 LSU 优先覆盖 ALU），并在 WBU 提交对应 `commit id` 时清除有效位。为防止 `commit id` 复用导致新指令误读旧地址，新分配周期先由 `agu_forward_realloc_mask_q` 在组合侧屏蔽对应槽位的有效位（`agu_forward_valid_live`），并在周期末时钟沿物理清零。在四级与五级配置下，等待槽中 `rs1` 未就绪的访存指令仅能经由 AGU 前递表唤醒，因此 `wait_rs1_rdata_mem_fast` 直接以 `!wait_rs1_ready` 选择 `agu_forward_data[wait_rs1_dep_id]`，将 `wait_valid_live` 与 `agu_forward_valid_live` 移出 32 位地址加法器前级。
5. **ALU 与 CSR 操作数组装**：`alu_op1_o` 在 `AUIPC`、`JAL`、`JALR` 时选择当前 PC，在 `LUI` 时选择全零，其余指令选择 `rs1`；`alu_op2_o` 在 `JAL`/`JALR` 时选择链接偏移（启用 `ENABLE_C` 且 `inst_len_2_i` 为 1 时取 2，否则取 4），在条件分支时选择 `rs2`，普通 ALU 指令根据 `OP2IMM` 标志选择立即数或 `rs2`。CSR 操作数 `csr_op1_o` 在 `inst[14]` 为 1 时零扩展 5 位立即数 `inst[19:15]`，否则取 `rs1`。

### 3.4.3 提交编号（`commit id`）分配、回滚与回收机制

Alkaid 采用 2 位宽 `commit id`（共 4 个活跃编号 `0~3`）跟踪所有在途写寄存器指令的生命周期，其分配、回滚与回收由派遣级与 HDU、WBU 协同完成：

1. **分配**：当指令通过发射仲裁且需要写入非 `x0` 目的寄存器（`reg_we_i` 或 `wait_reg_we` 为 1，译码级已排除 `x0`），同时未被全局暂停、异常保持（`p5_retire_issue_hold`）或三级同拍取消（`stage3_allocation_killed`）屏蔽时，`hdu_alloc_accept` 置高。HDU 输出新分配的 `hdu_long_inst_id`，派遣级将其同步输出至 `wb_alloc_commit_id_o`（伴随 `wb_alloc_valid_o` 与 `wb_alloc_waddr_o` 登记 WBU 编号表）以及 `dispatch_pipe`（经打拍后同时驱动 `commit_id_o`、`mem_commit_id_o`、`mul_commit_id_o` 与 `div_commit_id_o`）。同一时钟沿，派遣级还锁存 `hdu_alloc_event_q` 与 `hdu_alloc_commit_id_q`，并在四级与五级配置下置位 `agu_forward_realloc_mask_q[hdu_long_inst_id]`。
2. **回滚**：在四级与五级配置中，若紧随某条已分配 `commit id` 的指令之后到达跳转冲刷（`dispatch_flush_event_q && hdu_alloc_event_q`），`hdu_flush_rollback` 在下一拍拉高，同时驱动 `u_hdu` 的 `flush_pop_i` 与 WBU 的 `wb_alloc_rollback_o`，撤销该错误路径指令的编号占用；在五级增强 BPU 配置中，若 CLINT 原始异常事件（`retire_raw_event_i`）到达，先通过 `wb_alloc_prewrite_inhibit_o` 阻止 WBU 写入该编号表项，待中断确认（`int_assert_i`）时再通过 `p5_retire_hdu_rollback` 完成精确回滚。
3. **回收**：当指令在 WBU 完成写回提交时，WBU 拉高 `commit_valid_i` 并广播 `commit_id_i`。该信号同步完成三项动作：一是通知 `u_hdu` 释放对应记分牌条目并归还空闲编号；二是清除 `agu_forward_valid[commit_id_i]`；三是经由 `commit_wait_wakeup` 唤醒等待槽中依赖该编号的源操作数。

### 3.4.4 逐拍实例一：等待槽捕获、乱序绕行与双源同拍旁路唤醒

以下实例基于五级流水线配置，对应指令序列为：`I0: lw x1, 0(x10)`、`I1: add x2, x1, x3`（其中 `x1` 依赖 `I0` 的加载结果，`x3` 依赖更早提交编号 `id=3` 的在途指令）、`I2: addi x4, x5, 8`（无寄存器依赖）以及 `I3: lw x6, 0(x10)`（发生同组预握手存储冲突）。该过程与下方波形图一一对应。

![DISPATCH 派遣、等待槽双源同拍唤醒与提交编号分配时序图](figures/dispatch_timing.png)

| 周期 | 译码输入 `inst_i` | 等待槽与唤醒状态 | `commit id` 分配与回收 | 派遣输出 `pipe_inst_o` 与路径说明 |
| --- | --- | --- | --- | --- |
| T0 | `I0: lw x1, 0(x10)` | 无数据冒险，`issue_from_current=1` | `wb_alloc_valid_o=1`，分配 `id=0` 给 `x1` | 当前路径直通发射，同拍查表命中（`issue_lsu_hot_hit=1`） |
| T1 | `I1: add x2, x1, x3` | `hdu_rs1_dep_blocked=1`，满足入槽条件，`wait_capture_update=1` | 本拍未发射，不分配新编号 | `pipe_inst_o=I0:LW` 进入执行级，`lsu_hot_cache_hit_o=1` 触发单周期快速返回 |
| T2 | `I2: addi x4, x5, 8` | `wait_valid=1`（槽内为 `I1`）；`I2` 无依赖绕行发射，`issue_from_current=1` | `wb_alloc_valid_o=1`，分配 `id=1` 给 `x4` | 本拍无前拍发射指令进入 `dispatch_pipe`，输出气泡；`I2` 在本拍末锁存至 `dispatch_pipe` |
| T3 | 无新有效输入 | LSU 广播 `I0(id=0)` 旁路（`lsu_bypass_timing=1`），同时 WBU 提交 `id=3` 命中 `I1` 的 `rs2`（`wait_rs2_commit_hit=1`），双源同拍就绪触发 `issue_from_wait=1` | `wb_alloc_valid_o=1`，分配 `id=2` 给 `x2`；同时 WBU 提交回收 `id=3` | `pipe_inst_o=I2:ADDI` 进入执行级；`I1` 携带 `rs2` 提交值与 `bypass_src_op1=LSU` 在本拍末锁存至 `dispatch_pipe` |
| T4 | 无新有效输入 | `wait_valid` 清零（等待槽释放） | WBU 提交 `I0` 回收 `id=0` | `pipe_inst_o=I1:ADD` 进入执行级，携带 `bypass_src_op1_o=LSU`，单周期获取 `I0` 加载结果并完成加法 |
| T6 | `I3: lw x6, 0(x10)` | 等待槽空闲，`issue_from_current=1`；查表命中但同拍 `store_pending_valid=1` 命中同组 | `wb_alloc_valid_o=1`，分配 `id=3` 给 `x6` | 预握手冲突检测在时钟沿置位 `pipe_meta_conflict_q` |
| T7 | 无新有效输入 | 保持空闲 | 无新分配 | `pipe_inst_o=I3:LW` 进入执行级，`pipe_meta_conflict_q=1` 强制拉低 `lsu_hot_cache_hit_o`，`I3` 安全回退至常规总线读路径 |

上述 T1 与 T3 拍同样体现了并行非 HDU 因式分解的组合压缩效果：T1 拍无非 HDU 停顿（`qstall_if_raw_no_hdu = 0`），仅由 `hdu_rs1_dep_blocked = 1` 触发入槽，派遣级不必将等待槽判据串联至 HDU 前级即可立即判定 `id_payload_advance = 1` 吸收 `I1`；T3 拍 `issue_from_wait = 1` 驱动 `hdu_alloc_accept = 1` 为唤醒的 `I1` 分配 `id = 2`，而与 HDU 无关的暂停因式已并行就绪，使 `commit id` 分配与 `dispatch_pipe` 更新在 150 MHz 下单拍闭合。

## 3.5 AGU 地址预计算、字节写选通与早期 DTCM 读解耦

### 3.5.1 三种地址生成模式与基址先行归约的高低位拆分加法

为兼顾紧凑配置的低面积与五级配置 150 MHz 的高主频，`dispatch_logic` 与顶层 `dispatch` 按参数隔离了三种地址生成模式：

1. **共享加法器模式**：当未启用五级流水线且未启用增强 BPU 时，访存指令的基址 `mem_rs1_rdata_i` 与分支跳转指令的 `dec_pc_i` 通过二选一多路器共用单个加法器与 `dec_imm_i` 相加，同时驱动访存地址与分支目标地址，硬件开销最小。
2. **分离高速加法器模式**：当启用 `USE_SPLIT_ADDR_ADDERS` 且不使用外部预计算地址时，访存地址与分支目标地址分离。访存地址采用 **4 位 CSA（Carry-Select Adder，进位选择加法器）加 Kogge-Stone 并行前缀进位树**：将 `BUS_ADDR_WIDTH` 划分为若干 4 位块并行计算无进位与有进位两种局部和及块生成/传播信号，再经 $\log_2(\text{块数})$ 级 Kogge-Stone 前缀树汇合进位（32 位宽为 8 块、3 级前缀树），将加法深度压缩至 $O(\log N)$ 级 6 输入 LUT；分支目标使用独立 `dec_pc_i + dec_imm_i` 加法器。
3. **基址先行归约的高低位拆分预计算模式**：当 `PIPELINE_STAGES == 5` 或 `ENABLE_BPU_ENHANCED == 1` 时，派遣级在顶层直接预计算访存地址与分支目标地址。在访存路径上，为兼顾面积与 150 MHz 进位链时序，当前实现不再并行例化 6 个 32 位加法器，而是采用两步优化：
   - **基址先行归约**：先将不依赖 WBU 写回地址的基址来源（`agu_forward_data[hdu_rs1_dep_id]`、`x0` 全零与 `rs1_raw_rdata_i`）归约为 `current_non_wt_mem_base`；同时利用 WBU 的 `commit_reg_we_i` 已排除 `x0` 的特性，省去冗余的 `reg1_raddr_i != ZeroReg` 门控，将 5 位写回地址比较拆为低 3 位 `current_gpr_write_through_lo` 与高 2 位，并将高 2 位比较与 `commit_reg_we_i && !current_rs1_agu_forward_candidate` 合并为单级 6 输入 LUT 生成 `current_mem_wt_sel`，驱动末级 2:1 多路器输出 `current_mem_base`，使 `commit_reg_waddr_i` 仅经 2 级逻辑即可进入加法器。
   - **DTCM 低高位拆分加法**：将当前路径与等待槽路径的 32 位访存地址加法均按 `DTCM_ADDR_WIDTH` 拆为低位加法（输出 `current_mem_addr_lo` 与低位进位 `current_mem_addr_carry_lo`，以及等待槽侧的 `wait_mem_addr_lo` 与 `wait_mem_addr_carry_lo`）和高位加法（吸收低位进位生成 `current_mem_addr_hi` 与 `wait_mem_addr_hi`），使低位字节地址与进位可提前服务于早期 DTCM 读判定，不必等待高 16 位进位链完成。
   - **分支目标并行前缀预计算**：顶层采用 4 位进位选择加 Kogge-Stone 并行前缀加法器预计算 `dec_pc_i + dec_imm_i`，并在指令存入等待槽时同步寄存至 `wait_bjp_addr_r`，唤醒后直接复用。当 `ENABLE_BPU_ENHANCED == 1` 时，`dispatch_pipe` 还并行预计算并寄存条件分支预测失败恢复地址 `bpu_cond_recovery_pc_o`（预测跳转时取 `PC + 2/4`，预测不跳转时取分支目标地址），缩短分支判定单元的恢复路径。

### 3.5.2 AGU 字节写选通生成与地址边界检查

AGU（`agu`）为纯组合逻辑子模块，接收有效访存标志 `op_mem`、访存译码子操作控制字 `mem_info` 与计算完成的有效地址 `mem_addr_i`，完成三项功能：第一，拆分各类加载（`LB`/`LH`/`LW`/`LBU`/`LHU`，以及 RV64 下的 `LWU`/`LD`）与总加载/存储标志，并对输出地址 `mem_addr_o` 执行 `op_mem` 门控（非访存指令输出全零）；第二，提取地址低 `BUS_BYTE_IDX_WIDTH` 位（RV32 为 `mem_addr[1:0]`，RV64 为 `mem_addr[2:0]`）作为字节偏移 `mem_addr_index`，采用独热操作位与移位掩码按位或合并的方式生成 `mem_wmask_o`，避免综合出串行优先级多路器链；第三，按架构位宽与非自然边界支持参数执行地址边界检查。

| 架构配置 | 存储指令 | 字节写选通表达式（`mem_wmask_o`） | 地址边界检查异常条件（`misaligned_load_o` / `misaligned_store_o`） |
| --- | --- | --- | --- |
| RV32（4 位掩码） | `SB` | `4'b0001 << mem_addr[1:0]` | 单字节访存（`LB`/`LBU`/`SB`）不触发边界检查异常 |
| RV32（4 位掩码） | `SH` | `4'b0011 << mem_addr[1:0]` | `ENABLE_MISALIGNED_DATA == 0` 时，半字（`LH`/`LHU`/`SH`）检查 `mem_addr[0] != 1'b0` |
| RV32（4 位掩码） | `SW` | `4'b1111` | `ENABLE_MISALIGNED_DATA == 0` 时，字（`LW`/`SW`）检查 `mem_addr[1:0] != 2'b00` |
| RV32（支持非自然边界） | 全部存储 | 保持自然移位截断结果 | `ENABLE_MISALIGNED_DATA == 1` 时，`misaligned_load_o` 与 `misaligned_store_o` 恒置 `1'b0` |
| RV64（8 位掩码） | `SB` / `SH` / `SW` / `SD` | `8'h01`/`8'h03`/`8'h0F` 左移 `mem_addr[2:0]`，`SD` 为 `8'hFF` | 半字检查 `[0] != 0`，字（`LW`/`LWU`/`SW`）检查 `[1:0] != 2'b00`，双字（`LD`/`SD`）检查 `[2:0] != 3'b000` |

### 3.5.3 五级 RV32 早期 DTCM 读发起与低位进位解耦机制

在五级 RV32 非寄存 DTCM 性能配置（`USE_EARLY_DTCM_READ == 1`）下，派遣级不再例化 64 项 LSU L0 Cache 标签目录与冲突匹配树，而是直接在派遣级向 DTCM 发起提前读请求（`dtcm_early_re_o` 与 `dtcm_early_raddr_o`），使 DTCM 读数据在指令进入执行级的同一拍即可返回，既降低芯片面积与组合深度，又消除了 LSU L0 Cache 的冷启动缺失开销。

为使 `dtcm_early_re_o` 完全脱离 32 位地址的高位进位链，电路利用了非原子加载指令 12 位有符号立即数高位恒为全 0（非负偏移）或全 1（负偏移）的算术性质：

1. **三值并行高位标签比较**：在低 `DTCM_ADDR_WIDTH` 位地址加法进行的同时，当前路径与等待槽路径各自并行比较基址高位标签（`cur_base_tag` / `wait_base_tag`）是否等于 `EARLY_DTCM_TAG`、`EARLY_DTCM_TAG - 1` 或 `EARLY_DTCM_TAG + 1`，并同步结合非原子加载控制条件及跨字拆分排除条件（排除 `LW` 且 `addr[1:0] != 2'b00`，以及 `LH`/`LHU` 且 `addr[1:0] == 2'b11`）生成三组单比特候选标志（`*_tag_ok_eq`、`*_tag_ok_m1`、`*_tag_ok_p1`）。
2. **低位进位单级 LUT5 精确判定**：一旦低位加法输出进位信号 `current_mem_addr_carry_lo`（或 `wait_mem_addr_carry_lo`），派遣级仅需单级 LUT5 即可完成精确 DTCM 区间判定：若低位进位等于立即数符号位，高位加法无净进位变化，选中 `*_tag_ok_eq`；若低位进位为 1 且立即数非负（向上进位 +1），选中 `*_tag_ok_m1`；若低位进位为 0 且立即数为负（向下借位 -1），选中 `*_tag_ok_p1`。
3. **末级选通与暂停安全回退**：`dtcm_early_cand` 在末级 LUT 中汇合 `lsu_dtcm_early_ready_i` 与 `issue_from_wait`，并与 `issue_inst_valid` 相与直接输出 `dtcm_early_re_o`；读地址 `dtcm_early_raddr_o` 直接取自 `issue_mem_addr_precomputed[DTCM_ADDR_WIDTH-1:0]`。在 `dispatch_pipe` 的 `gen_early_dtcm_pipe` 分支中，提前读命中标志采用 `lsu_hot_cache_hit_q <= reg_update_en && lsu_hot_cache_hit_i` 寄存：若执行级发生暂停（`reg_update_en == 0`）并保持当前指令，提前读标志在下一拍自动清零，促使 LSU 安全回退至常规 DTCM 读通道，防止使用过期的存储器读出数据。

## 3.6 LSU L0 Cache 标签目录镜像与在途冲突预检

当 `ENABLE_LSU_HOT_CACHE == 1` 且 `USE_EARLY_DTCM_READ == 0`（如 RV64 配置、三/四级流水线配置或 `DTCM_REGISTER_RDATA == 1`）时，派遣级在内部维护一份与 LSU 数据阵列同步的 LSU L0 Cache 标签与有效位镜像阵列，在指令进入执行级前提前给出单周期命中指示 `lsu_hot_cache_hit_o` 与路号 `lsu_hot_cache_way_o`。

### 3.6.1 多源并行查表与 `hot_cache_pending_match` 读后写旁路

目录总条目数 `LSU_HOT_CACHE_DEPTH` 按 2 的幂次向上规范化至 1~128，支持 1 路直接映射（`LSU_HOT_CACHE_WAYS == 1` 或总深度为 1）和 2 路组相联（`LSU_HOT_CACHE_WAYS == 2`），组数为总深度除以路数。镜像仅服务于 DTCM 区间内的常规自然边界加载指令：查表电路直接从指令字 `inst_i[31:20]` 提取 12 位 I 型立即数与基址低 `DTCM_ADDR_WIDTH` 位相加，同时检测偏移回绕与基址高位标签匹配；非自然边界加载及原子指令均被排除在候选之外。

为避免 GPR 写回选择、WBU 数据源多路器与 HDU 依赖编号选择串联到偏移加法器和分布式 RAM 读路径之前，派遣级对所有潜在基址来源实施完全并行查表：在当前指令侧，分别为原始 GPR 读值（`rs1_raw_rdata_i`）、WBU 7 路候选写回数据（`commit_reg_wdata_candidates_i[1..7]`）以及 4 路 AGU 前递槽例化独立的偏移加法与查表通道（4 路 AGU 前递槽各自复制小型分布式标签阵列以省去先选后查延迟）；在等待槽侧，并行检查已就绪基址与 4 路 AGU 前递槽。送往 `dispatch_pipe` 时，命中信号拆分为互斥的原始 GPR 路径（`issue_lsu_hot_raw_hit`/`way`）与非原始路径（`issue_lsu_hot_nonraw_hit`/`way`），分别打拍后再在输出端按位或合并，缩短异步寄存器堆读出至触发器的建立时间。

来自 LSU 的填充与失效通知先在派遣级寄存一拍为窄更新事件（`hot_meta_event_valid_q`、`hot_meta_event_clear_q`、`hot_meta_event_full_q`、`hot_meta_event_idx_q`、`hot_meta_event_tag_q`、`hot_meta_event_way_q`），下一拍再写入物理分布式标签 RAM 与有效位触发器阵列。在五级增强 BPU 配置下，派遣级还根据实时存储、排队存储、拆分存储与填充 4 路有效信号按固定优先级本地合成紧凑字偏移（`compact_meta_hot_beat`）。由于物理 RAM 写入滞后一拍，所有并行查表通道均例化 `hot_cache_pending_match` 子模块，以组合逻辑将挂起更新实时覆盖到 RAM 读出结果上：当 `pending_valid_i` 为高且满足整表清除（`pending_full_i`）或组索引相等（`pending_idx_i == lookup_idx_i`）时，1 路直接映射模式直接以挂起清除或填充结果取代第 0 路旧匹配；2 路组相联模式在清除时同时屏蔽两路旧匹配，在填充时仅按 `pending_way_i` 覆写目标路并保留另一路原有匹配状态。

### 3.6.2 预握手在途写冲突检测与安全回退

为完全断开 AXI4-Lite 写地址通道握手（`AWREADY`）至派遣级冲突寄存器的组合路径，在途冲突检测仅采样两类预握手通知与原子整表清除信号：一是预握手填充有效（`lsu_hot_cache_meta_fill_preflight_i`）及其组索引，二是预握手存储通知（`lsu_hot_cache_meta_store_pending_valid_i`）及其组索引，三是原子操作触发的预握手全表清除信号（`lsu_hot_cache_meta_full_clear_i`）。已确认的排队存储与拆分存储事件仅保留在目录更新通道中，不进入冲突取消锥。

每个时钟沿，派遣级按如下规则更新冲突寄存器 `pipe_hot_meta_conflict_q`：若 `dispatch_pipe` 本拍正常推进（未暂停），则将即将进入流水线寄存器的候选加载指令组索引与冲突通道组索引逐通道比较；若本拍处于暂停保持状态，则改为比较已在级内寄存的 `mem_addr_o` 对应组索引。只要发生整表清除或任一有效预握手通道命中相同组索引，`pipe_hot_meta_conflict_q` 即在下一拍置位，并在 `dispatch_pipe` 输出端强制撤销 `lsu_hot_cache_hit_o` 与 `lsu_hot_cache_way_o`（若级内处于暂停保持状态，同时直接清零已寄存的命中触发器），确保在途写操作或缓存行替换不会引发过期数据读取。

### 3.6.3 逐拍实例二：访存地址高低位拆分、早期 DTCM 读发起与在途写冲突取消

以下实例以基址寄存器 `x10 = 0x0900_0000`（位于 DTCM 区间）上的连续访存序列为例：`LW0: lw x6, 0x20(x10)`（地址 `0x0900_0020`，组索引 `set=2`）、同地址存储 `SW0: sw x7, 0x20(x10)`、紧随其后的同地址加载 `LW1: lw x8, 0x20(x10)` 以及相邻组加载 `LW2: lw x9, 0x24(x10)`（地址 `0x0900_0024`，组索引 `set=3`）。下图展示了五级 RV32 早期 DTCM 读模式（`USE_EARLY_DTCM_READ=1`）与常规 LSU L0 Cache 镜像模式在同一访存序列下的逐拍协同与安全回退过程。

![DISPATCH 地址高低位拆分、早期 DTCM 读发起与 LSU L0 Cache 在途写冲突预检时序图](figures/dispatch_hot_preflight_timing.png)

| 周期 | 译码输入 `inst_i` | 地址拆分与高位标签预判 | 早期 DTCM 读模式行为（`USE_EARLY_DTCM_READ=1`） | LSU L0 Cache 镜像模式行为 | 派遣输出与 LSU 执行路径 |
| --- | --- | --- | --- | --- | --- |
| T0 | `LW0: lw x6, 0x20(x10)` | 低位加法产出 `0020(s2)`，并行比较 `cur_tag_ok_eq=1` | `lsu_dtcm_early_ready_i=1`，组合拉高 `dtcm_early_re_o=1` 并送出 `dtcm_early_raddr_o=0x0020` | 标签目录镜像命中，`issue_lsu_hot_hit=1`，无在途冲突 | 本拍末锁存至 `dispatch_pipe` |
| T1 | 气泡 | 无有效加载 | `dtcm_early_re_o=0` | 无冲突 | `mem_addr_o=0x0900_0020`，`lsu_hot_cache_hit_o=1`，LSU 经早期 DTCM 读或 L0 阵列单周期快速返回 |
| T2 | `SW0: sw x7, 0x20(x10)` | 低位加法产出 `0020(s2)`，非加载指令使 `cur_tag_ok_eq=0` | `dtcm_early_re_o=0` | 非加载指令，`issue_lsu_hot_hit=0` | 本拍末锁存 `SW0` 及写掩码 `mem_wmask_o=4'b1111` |
| T3 | `LW1: lw x8, 0x20(x10)` | 低位加法产出 `0020(s2)`，`cur_tag_ok_eq=1` | 因 `SW0` 正在 LSU 执行写操作，`lsu_dtcm_early_ready_i=0` 门控抑制 `dtcm_early_re_o=0` | 镜像尚未完成滞后一拍的失效写入（`issue_lsu_hot_hit=1`），但同拍 `store_pending_valid=1` 且 `store_pending_idx=2` 命中冲突，时钟沿置位 `pipe_meta_conflict_q` 与 `hot_meta_clear_q` | `SW0` 在执行级走常规写路径；`LW1` 本拍末锁存至 `dispatch_pipe` |
| T4 | 气泡 | 无有效加载 | `lsu_dtcm_early_ready_i` 恢复为 1 | `pipe_meta_conflict_q=1` 撤销输出命中，同时 `hot_meta_clear_q=1` 失效目录组 2 表项 | `mem_addr_o=0x0900_0020`，两种模式下 `lsu_hot_cache_hit_o` 均安全置 0，`LW1` 转常规读路径获取最新写入值 |
| T5 | `LW2: lw x9, 0x24(x10)` | 低位加法产出 `0024(s3)`，`cur_tag_ok_eq=1` | `lsu_dtcm_early_ready_i=1`，重新拉高 `dtcm_early_re_o=1` 并输出 `dtcm_early_raddr_o=0x0024` | 组 3 未受清除影响且在途冲突已解除，`issue_lsu_hot_hit=1` | 本拍末锁存 `LW2` 至 `dispatch_pipe` |
| T6 | 气泡 | 无有效加载 | `dtcm_early_re_o=0` | 无冲突 | `mem_addr_o=0x0900_0024`，`lsu_hot_cache_hit_o=1`，`LW2` 恢复单周期快速返回 |

## 3.7 端口定义

### 3.7.1 DISPATCH 顶层模块端口

#### 时钟、复位与全局控制端口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 系统主时钟 | 上升沿触发全部时序逻辑 | 暂停与错误期间持续翻转 |
| `rst_n` | 模块输入 | 1 | 低电平有效异步复位 | 低电平时触发复位 | 复位时清零有效位、等待槽状态、冲突标志与 HDU 记分牌 |
| `stall_flag_i` | 模块输入 | `CU_BUS_WIDTH`（4） | 全局暂停与冲刷控制总线（依次含 `CU_FLUSH`、`CU_STALL_IF`、`CU_STALL_ID`、`CU_STALL_DISPATCH`） | 对应位为 1 时生效 | `CU_STALL_DISPATCH=1` 冻结派遣至执行级载荷；`CU_FLUSH=1` 清除有效位并触发延迟回滚（四/五级流水线） |
| `int_assert_i` | 模块输入 | 1 | CLINT 中断确认信号 | 高电平有效 | 触发 HDU 记分牌回滚、屏蔽等待槽有效位并禁止 LSU L0 Cache 旁路 |
| `retire_issue_hold_i` | 模块输入 | 1 | 异常处理期间发射暂停保持信号 | 高电平有效（四/五级流水线生效） | 置高时阻止新指令接收与记分牌分配，复位由上游控制 |
| `retire_raw_event_i` | 模块输入 | 1 | CLINT 原始异常事件（五级流水线增强 BPU 专用） | 高电平有效 | 置高时记录最近一次已寄存写回编号并发出预写抑制 |
| `stage3_sync_trap_i` | 模块输入 | 1 | 三级流水线同拍同步异常标志 | 高电平有效（三级流水线生效） | 置高时取消本拍 `commit id` 分配，防止残留记分牌占用 |
| `hazard_stall_o` | 模块输出 | 1 | 数据冒险或队列满导致的译码级暂停请求 | 高电平有效 | 复位后为 0；RAW 阻塞无法入槽、WAW/结构/屏障阻塞或等待槽满时拉高 |
| `long_inst_atom_lock_o` | 模块输出 | 1 | 长延迟或原子指令锁定标志 | 高电平有效 | 复位后为 0；由 HDU 根据在途长延迟与原子指令状态输出 |

#### 来自 IDU 与 GPR 的输入端口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `inst_valid_i` | 模块输入 | 1 | 输入指令有效标志 | 高电平有效 | 暂停时由 IDU 保持；冲刷或非法前级时置 0 |
| `illegal_inst_i` | 模块输入 | 1 | 非法指令异常标志 | `inst_valid_i=1` 时有效 | 作为全屏障处理，不进入等待槽，经流水边界传递至执行级 |
| `dec_info_bus_i` | 模块输入 | `DECINFO_WIDTH`（43） | 译码控制信息总线 | `inst_valid_i=1` 时有效 | 暂停时由 IDU 保持；低 3 位为功能组编码 |
| `dec_imm_i` | 模块输入 | `REG_DATA_WIDTH` | 符号扩展后的指令立即数 | `inst_valid_i=1` 时有效 | 暂停时保持；用于 ALU、AGU 及分支目标地址计算 |
| `dec_pc_i` | 模块输入 | `INST_ADDR_WIDTH` | 当前译码指令的 PC | `inst_valid_i=1` 时有效 | 暂停时保持；用于 `AUIPC`、跳转链接与分支目标计算 |
| `inst_i` | 模块输入 | `INST_DATA_WIDTH`（32） | 译码指令原始 32 位机器码 | `inst_valid_i=1` 时有效 | 暂停时保持；用于提取 CSR 地址、CSR 预译码、CSR 立即数与 L0 查表 I 型立即数 |
| `inst_len_2_i` | 模块输入 | 1 | 压缩指令长度标志（1 表示 16 位，0 表示 32 位） | `ENABLE_C=1` 且 `inst_valid_i=1` 时有效 | 关闭 C 扩展时忽略；决定链接地址偏移为 +2 或 +4 |
| `rs1_rdata_i` | 模块输入 | `REG_DATA_WIDTH` | 经 `x0` 与写回直通处理后的 `rs1` 读数据 | `inst_valid_i=1` 且 `rs1_re_i=1` 时有效 | 暂停时保持；供非预计算路径与等待槽捕获使用 |
| `rs1_raw_rdata_i` | 模块输入 | `REG_DATA_WIDTH` | GPR 阵列原始 `rs1` 读出值（未经过 `x0` 与写回选择） | `inst_valid_i=1` 时有效 | 专供访存基址先行归约与 LSU L0 Cache 原始路径查表 |
| `rs2_rdata_i` | 模块输入 | `REG_DATA_WIDTH` | 经 `x0` 与写回直通处理后的 `rs2` 读数据 | `inst_valid_i=1` 且 `rs2_re_i=1` 时有效 | 暂停时保持；供 ALU、乘除、分支与存储写数据使用 |
| `pred_taken_i` | 模块输入 | 1 | 分支预测跳转方向 | `ENABLE_BPU_ENHANCED=1` 且 `inst_valid_i=1` 时有效 | 关闭增强 BPU 时忽略；决定条件分支恢复 PC |
| `is_pred_branch_i` | 模块输入 | 1 | 预测为条件分支标志 | `inst_valid_i=1` 时有效 | 暂停时保持；等待槽发射时强制清零 |
| `is_pred_jalr_i` | 模块输入 | 1 | 预测为 `JALR` 标志 | `inst_valid_i=1` 时有效 | 暂停时保持；等待槽发射时强制清零 |
| `pred_target_i` | 模块输入 | `INST_ADDR_WIDTH` | 分支预测目标地址 | `inst_valid_i=1` 时有效 | 暂停时保持；等待槽发射时强制清零 |
| `reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH`（5） | 当前指令目的寄存器编号 | `inst_valid_i=1` 且 `reg_we_i=1` 时有效 | 暂停时保持；送入 HDU 与等待槽比较 |
| `reg1_raddr_i` | 模块输入 | `REG_ADDR_WIDTH`（5） | 当前指令源寄存器 1 编号 | `inst_valid_i=1` 且 `rs1_re_i=1` 时有效 | 暂停时保持；送入 HDU 与写回直通比较 |
| `reg2_raddr_i` | 模块输入 | `REG_ADDR_WIDTH`（5） | 当前指令源寄存器 2 编号 | `inst_valid_i=1` 且 `rs2_re_i=1` 时有效 | 暂停时保持；送入 HDU 比较 |
| `next_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH`（5） | 下一拍将进入派遣级的目的寄存器编号 | `id_payload_advance=1` 时采样 | 用于提前完成与等待槽目的寄存器的 5 位比较 |
| `next_reg1_raddr_i` | 模块输入 | `REG_ADDR_WIDTH`（5） | 下一拍将进入派遣级的源寄存器 1 编号 | `id_payload_advance=1` 时采样 | 用于提前完成与等待槽目的寄存器的 5 位比较并送入 HDU |
| `next_reg2_raddr_i` | 模块输入 | `REG_ADDR_WIDTH`（5） | 下一拍将进入派遣级的源寄存器 2 编号 | `id_payload_advance=1` 时采样 | 用于提前完成与等待槽目的寄存器的 5 位比较并送入 HDU |
| `reg_we_i` | 模块输入 | 1 | 目的寄存器写使能（译码级已排除 `x0`） | `inst_valid_i=1` 时有效 | 暂停时保持；控制 HDU 记分牌分配与 WBU 写回 |
| `rs1_re_i` | 模块输入 | 1 | 源寄存器 1 读使能 | `inst_valid_i=1` 时有效 | 暂停时保持；门控 `rs1` 数据冒险检查 |
| `rs2_re_i` | 模块输入 | 1 | 源寄存器 2 读使能 | `inst_valid_i=1` 时有效 | 暂停时保持；门控 `rs2` 数据冒险检查 |
| `csr_we_i` | 模块输入 | 1 | CSR 写使能标志 | `inst_valid_i=1` 时有效 | 暂停时保持；在派遣至执行边界由 `req_csr` 与有效位共同门控 |
| `ex_info_bus_i` | 模块输入 | `EX_INFO_BUS_WIDTH`（3） | 执行类别与旁路属性编码（涵盖 ALU、MUL、DIV、CSR、BJP、加载与其他类别） | `inst_valid_i=1` 时有效 | 暂停时保持；与 HDU 共用以折叠访存与分支控制逻辑 |

#### WBU 提交、记分牌分配与三级流水线编号查询端口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `commit_valid_i` | 模块输入 | 1 | WBU 指令提交有效信号 | 高电平有效 | 释放 HDU 对应 `commit id`、清除 AGU 前递槽并同拍唤醒等待槽 |
| `commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH`（2） | WBU 提交指令的 `commit id` | `commit_valid_i=1` 时有效 | 与 HDU、AGU 前递表及等待槽依赖编号匹配 |
| `commit_reg_we_i` | 模块输入 | 1 | WBU 提交写寄存器使能（输出前已门控非 `x0`） | `commit_valid_i=1` 时有效 | 配合 `commit_reg_waddr_i` 控制 GPR 写回直通与基址选择 |
| `commit_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH`（5） | WBU 提交目的寄存器编号 | `commit_valid_i=1` 时有效 | 非 `x0` 时即使三级配置被 WAW 抑制写使能仍可唤醒等待槽 |
| `commit_reg_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | WBU 提交写回数据 | `commit_valid_i=1` 时有效 | 用于等待槽同拍提交唤醒及访存基址写回直通 |
| `commit_reg_wdata_src_sel_i` | 模块输入 | 3 | WBU 候选写回数据源选择索引（1~7） | `ENABLE_LSU_HOT_CACHE=1` 且非早期 DTCM 模式时有效 | 在 7 路并行 LSU L0 Cache 查表结果中选择当前生效的一路 |
| `commit_reg_wdata_candidates_i` | 模块输入 | 8 × `REG_DATA_WIDTH` | WBU 8 路候选写回数据数组（实际使用索引 1~7） | `ENABLE_LSU_HOT_CACHE=1` 且非早期 DTCM 模式时有效 | 分别并行送入偏移加法与 L0 标签查表，缩短关键路径 |
| `stage3_tag_query_valid_i` | 模块输入 | 1 | 三级流水线 WBU 写回编号表反查请求 | `PIPELINE_STAGES == 3` 时有效 | 高电平时向 HDU 查询对应 `commit id` 的目的寄存器地址 |
| `stage3_tag_query_id_i` | 模块输入 | `COMMIT_ID_WIDTH`（2） | 三级流水线反查的 `commit id` | `stage3_tag_query_valid_i=1` 时有效 | 索引 HDU 内部编号表 |
| `wb_alloc_valid_o` | 模块输出 | 1 | 向 WBU 发出的写回编号分配有效信号 | 派遣确认接收且写入非 `x0` 目的寄存器时有效 | 复位后为 0；暂停、冲刷或异常保持期间置 0 |
| `wb_alloc_waddr_o` | 模块输出 | `REG_ADDR_WIDTH`（5） | 分配的目的寄存器地址 | `wb_alloc_valid_o=1` 时有效 | 跟随当前或等待槽发射指令的目的寄存器地址 |
| `wb_alloc_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 分配给该指令的 `commit id` | `wb_alloc_valid_o=1` 时有效 | 由 HDU 记分牌分配生成 |
| `wb_alloc_rollback_o` | 模块输出 | 1 | 撤销最近一次写回分配的回滚信号 | 延迟冲刷回滚或五级流水线提交回滚有效时拉高 | 复位后为 0；三级流水线配置恒为 0 |
| `wb_alloc_rollback_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 需要回滚的 `commit id` | `wb_alloc_rollback_o=1` 时有效 | 提交回滚优先于分支冲刷回滚选择对应寄存编号 |
| `wb_alloc_prewrite_inhibit_o` | 模块输出 | 1 | 五级流水线增强 BPU 原始异常事件下的预写抑制信号 | `PIPELINE_STAGES==5 && ENABLE_BPU_ENHANCED` 且原始异常事件有效 | 复位后为 0；其余配置恒为 0 |
| `wb_alloc_prewrite_inhibit_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 预写抑制对应的 `commit id` | `wb_alloc_prewrite_inhibit_o=1` 时有效 | 其余配置恒为 0 |
| `stage3_arch_live_o` | 模块输出 | `1 << COMMIT_ID_WIDTH`（4） | 三级流水线当前在途架构 `commit id` 存活位图 | 持续有效（三级流水线专用） | 复位后全 0；随 HDU 分配与提交/回滚更新 |
| `stage3_tag_valid_o` | 模块输出 | 1 | 三级流水线编号反查结果有效标志 | 对应 `stage3_tag_query_valid_i` 组合返回 | 未命中或非三级配置为 0 |
| `stage3_tag_waddr_o` | 模块输出 | `REG_ADDR_WIDTH`（5） | 三级流水线编号反查返回的目的寄存器地址 | `stage3_tag_valid_o=1` 时有效 | 供 WBU 在完成写回时定位目的寄存器 |

#### EXU 旁路反馈、早期 DTCM 就绪与 LSU L0 Cache 同步输入端口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `exu_alu_bypass_valid_i` | 模块输入 | 1 | ALU 执行完成旁路有效信号 | 高电平有效（四/五级流水线） | 唤醒等待槽依赖操作数并参与 AGU 前递写入 |
| `exu_alu_bypass_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH`（2） | ALU 旁路完成对应的 `commit id` | `exu_alu_bypass_valid_i=1` 时有效 | 与等待槽依赖编号及 AGU 前递槽索引匹配 |
| `exu_alu_bypass_bank_i` | 模块输入 | 1 | ALU 旁路结果所在的存储体编号 | `exu_alu_bypass_valid_i=1` 时有效 | 唤醒等待槽时锁存至 `bypass_bank_op1_o`/`op2_o` |
| `exu_alu_bypass_data_i` | 模块输入 | `REG_DATA_WIDTH` | ALU 旁路数据输入 | 保留输入端口 | 由执行级本地旁路总线直接服务常规运算 |
| `exu_alu_agu_forward_valid_i` | 模块输入 | 1 | ALU 结果写入 AGU 前递表有效标志 | 高电平有效（四/五级流水线） | 与同拍提交不冲突时写入 `agu_forward_data` |
| `exu_alu_agu_forward_data_i` | 模块输入 | `BUS_ADDR_WIDTH` | ALU 写入 AGU 前递表的地址数据 | `exu_alu_agu_forward_valid_i=1` 时有效 | 写入对应 `commit id` 槽位（LSU 同拍写入优先） |
| `exu_lsu_bypass_valid_i` | 模块输入 | 1 | LSU 读完成旁路有效信号 | 高电平有效 | 非 L0 命中且非 DTCM 占拍时在本地寄存一拍，并写入 AGU 前递表 |
| `exu_lsu_bypass_hot_valid_i` | 模块输入 | 1 | LSU 读完成来源于 L0 Cache 或早期 DTCM 命中标志 | `exu_lsu_bypass_valid_i=1` 时有效 | 用于屏蔽普通读响应重复打拍 |
| `exu_lsu_dtcm_bypass_lookahead_valid_i` | 模块输入 | 1 | DTCM 读完成前瞻有效信号 | 高电平有效 | 非普通读占拍时寄存为下一拍最高优先级 LSU 旁路 |
| `exu_lsu_dtcm_bypass_lookahead_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH`（2） | DTCM 读前瞻对应的 `commit id` | `exu_lsu_dtcm_bypass_lookahead_valid_i=1` 时有效 | 寄存后于下一拍参与 HDU 与等待槽唤醒 |
| `exu_lsu_bypass_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH`（2） | LSU 读完成对应的 `commit id` | `exu_lsu_bypass_valid_i=1` 时有效 | 写入普通读寄存编号及 AGU 前递槽索引 |
| `exu_lsu_bypass_data_i` | 模块输入 | `BUS_ADDR_WIDTH` | LSU 写入 AGU 前递表的地址数据 | `exu_lsu_bypass_valid_i=1` 时有效 | 写入对应 `commit id` 的 AGU 前递槽 |
| `exu_lsu_bypass_bank_data_i` | 模块输入 | `REG_DATA_WIDTH` | 执行级 LSU 旁路数据总线上的已保存读数据 | 命中已寄存普通读旁路时有效 | 直接在派遣级替换操作数，省去额外响应寄存器 |
| `lsu_dtcm_early_ready_i` | 模块输入 | 1 | LSU 允许派遣级发起早期 DTCM 读就绪信号 | `USE_EARLY_DTCM_READ=1` 时有效 | 在途写或端口冲突时拉低，门控抑制 `dtcm_early_re_o` 与 `issue_lsu_hot_hit` |
| `exu_mul_bypass_valid_i` | 模块输入 | 1 | 乘法单元普通整数乘法完成旁路有效信号 | 高电平有效（四/五级流水线） | 经末级 LUT 注入唤醒等待槽依赖操作数（`Zbc` 结果已在乘法单元过滤） |
| `exu_mul_bypass_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH`（2） | 乘法旁路完成对应的 `commit id` | `exu_mul_bypass_valid_i=1` 时有效 | 与等待槽依赖编号及 HDU 匹配 |
| `lsu_hot_cache_ready_i` | 模块输入 | 1 | LSU 允许 L0 Cache 或早期 DTCM 命中立即完成标志 | `ENABLE_LSU_HOT_CACHE=1` 时有效 | 与 `lsu_hot_cache_hit_o`、无中断及有效标签共同门控同拍快速旁路 |
| `lsu_hot_cache_meta_valid_i` | 模块输入 | 1 | LSU L0 Cache 目录更新有效（非五级流水线增强 BPU 模式） | `ENABLE_LSU_HOT_CACHE=1` 且非早期 DTCM 模式时有效 | 触发更新事件寄存器锁存标签、组索引与路号 |
| `lsu_hot_cache_meta_addr_i` | 模块输入 | `BUS_ADDR_WIDTH` | 目录更新对应的完整访存地址 | `lsu_hot_cache_meta_valid_i=1` 时有效 | 提取 DTCM 区间内字偏移拆分组索引与标签 |
| `lsu_hot_cache_meta_way_i` | 模块输入 | 1 | 目录更新目标路号（双路模式有效） | `meta_hot_event_valid=1` 时有效 | 寄存后控制第 0 路或第 1 路标签与有效位写入 |
| `lsu_hot_cache_meta_clear_i` | 模块输入 | 1 | 目录项清除（失效）控制信号 | 高电平有效 | 置高时下一拍清除对应组两路有效位 |
| `lsu_hot_cache_meta_live_store_valid_i` | 模块输入 | 1 | 实时存储触发目录更新有效（五级流水线增强 BPU） | 高电平有效 | 最高优先级合成紧凑字偏移用于目录更新 |
| `lsu_hot_cache_meta_live_store_beat_i` | 模块输入 | `DTCM_ADDR_WIDTH - $clog2(BUS_DATA_WIDTH/8)` | 实时存储的 DTCM 字偏移地址 | `lsu_hot_cache_meta_live_store_valid_i=1` 时有效 | 用于目录更新组索引与标签提取 |
| `lsu_hot_cache_meta_queued_store_valid_i` | 模块输入 | 1 | 排队存储触发目录更新有效（五级流水线增强 BPU） | 高电平有效 | 次高优先级合成紧凑字偏移用于目录更新 |
| `lsu_hot_cache_meta_queued_store_beat_i` | 模块输入 | `DTCM_ADDR_WIDTH - $clog2(BUS_DATA_WIDTH/8)` | 排队存储的 DTCM 字偏移地址 | `lsu_hot_cache_meta_queued_store_valid_i=1` 时有效 | 用于目录更新组索引与标签提取 |
| `lsu_hot_cache_meta_split_store_valid_i` | 模块输入 | 1 | 拆分存储触发目录更新有效（五级流水线增强 BPU） | 高电平有效 | 第三优先级合成紧凑字偏移用于目录更新 |
| `lsu_hot_cache_meta_split_store_beat_i` | 模块输入 | `DTCM_ADDR_WIDTH - $clog2(BUS_DATA_WIDTH/8)` | 拆分存储的 DTCM 字偏移地址 | `lsu_hot_cache_meta_split_store_valid_i=1` 时有效 | 用于目录更新组索引与标签提取 |
| `lsu_hot_cache_meta_fill_valid_i` | 模块输入 | 1 | 加载填充触发目录更新有效（五级流水线增强 BPU） | 高电平有效 | 第四优先级合成紧凑字偏移用于目录更新 |
| `lsu_hot_cache_meta_fill_beat_i` | 模块输入 | `DTCM_ADDR_WIDTH - $clog2(BUS_DATA_WIDTH/8)` | 加载填充的 DTCM 字偏移地址 | `lsu_hot_cache_meta_fill_valid_i=1` 或 `fill_preflight=1` 时有效 | 同时用于目录更新与预握手填充冲突比较 |
| `lsu_hot_cache_meta_store_pending_valid_i` | 模块输入 | 1 | 预握手存储通知有效信号 | 高电平有效 | 仅用于取消相同组索引的在途 L0 命中，不更新目录 |
| `lsu_hot_cache_meta_store_pending_beat_i` | 模块输入 | `DTCM_ADDR_WIDTH - $clog2(BUS_DATA_WIDTH/8)` | 预握手存储的 DTCM 字偏移地址 | `lsu_hot_cache_meta_store_pending_valid_i=1` 时有效 | 提取组索引参与在途冲突检测 |
| `lsu_hot_cache_meta_full_clear_i` | 模块输入 | 1 | 原子操作触发的预握手整表清除信号 | 高电平有效 | 立即置位在途冲突标志并在下一拍清零整表有效位 |
| `lsu_hot_cache_meta_fill_preflight_i` | 模块输入 | 1 | 预握手填充冲突检测有效信号 | 高电平有效 | 配合填充字偏移触发相同组索引在途冲突取消 |

#### 派遣至执行级通用与旁路控制输出端口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 当前送往执行级的指令 `commit id` | `pipe_inst_valid_o=1` 时有效 | 暂停时冻结保持；同时直接驱动 `mem_commit_id_o`、`mul_commit_id_o` 与 `div_commit_id_o` |
| `pipe_inst_addr_o` | 模块输出 | `INST_ADDR_WIDTH` | 指令 PC | `pipe_inst_valid_o=1` 时有效 | 暂停时冻结保持（四/五级流水线） |
| `pipe_inst_o` | 模块输出 | `INST_DATA_WIDTH`（32） | 指令机器码 | `pipe_inst_valid_o=1` 时有效 | 暂停时冻结保持（四/五级流水线） |
| `pipe_inst_len_2_o` | 模块输出 | 1 | 压缩指令长度标志 | `ENABLE_C=1` 且 `pipe_inst_valid_o=1` 时有效 | 关闭 C 扩展时恒为 0；暂停时保持 |
| `pipe_inst_valid_o` | 模块输出 | 1 | 派遣至执行级指令总有效标志 | 高电平有效 | 异步复位清零；冲刷时清零，暂停时保持 |
| `pipe_stage3_ticket_valid_o` | 模块输出 | 1 | 架构结果分配确认标签 | `pipe_inst_valid_o=1` 且确有写回分配时有效 | 异步复位后为 0；冲刷后防止误认复用编号 |
| `pipe_reg_we_o` | 模块输出 | 1 | 目的寄存器写使能 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `pipe_reg_waddr_o` | 模块输出 | `REG_ADDR_WIDTH`（5） | 目的寄存器编号 | `pipe_reg_we_o=1` 时有效 | 暂停时冻结保持 |
| `pipe_csr_we_o` | 模块输出 | 1 | CSR 写使能 | `pipe_inst_valid_o=1` 且 `req_csr_o=1` 时有效 | 复位与冲刷时为 0；暂停时保持 |
| `pipe_rs1_rdata_o` | 模块输出 | `REG_DATA_WIDTH` | 源寄存器 1 数据 | `pipe_inst_valid_o=1` 时有效 | 暂停时冻结保持 |
| `illegal_inst_o` | 模块输出 | 1 | 非法指令异常标志 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `bypass_src_op1_o` | 模块输出 | `BYPASS_SRC_WIDTH`（2） | 操作数 1 执行级本地旁路源编码（`NONE`/`ALU`/`LSU`/`MUL`） | `pipe_inst_valid_o=1` 且 op1 需旁路时有效 | 暂停时冻结保持；不适用指令恒为 `2'b00` |
| `bypass_src_op2_o` | 模块输出 | `BYPASS_SRC_WIDTH`（2） | 操作数 2 执行级本地旁路源编码（`NONE`/`ALU`/`LSU`/`MUL`） | `pipe_inst_valid_o=1` 且 op2 需旁路时有效 | 暂停时冻结保持；不适用指令恒为 `2'b00` |
| `bypass_bank_op1_o` | 模块输出 | 1 | 操作数 1 对应的 ALU 旁路存储体编号 | `bypass_src_op1_o == BYPASS_SRC_ALU` 时有效 | 非 ALU 旁路时恒为 0；暂停时保持 |
| `bypass_bank_op2_o` | 模块输出 | 1 | 操作数 2 对应的 ALU 旁路存储体编号 | `bypass_src_op2_o == BYPASS_SRC_ALU` 时有效 | 非 ALU 旁路时恒为 0；暂停时保持 |
| `alu_result_bank_o` | 模块输出 | 1 | 当前 ALU 指令结果应写入的旁路存储体编号 | `req_alu_o=1` 时有效 | 暂停时冻结保持 |

#### 各执行单元（ALU、BJP、MUL、DIV、CSR、MEM、SYS）请求与载荷输出端口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `req_alu_o` | 模块输出 | 1 | ALU 执行请求（含条件分支与链接跳转） | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `alu_op1_o` | 模块输出 | `REG_DATA_WIDTH` | ALU 源操作数 1（PC、全零或 `rs1`） | `req_alu_o=1` 时有效 | 暂停时冻结保持 |
| `alu_op2_o` | 模块输出 | `REG_DATA_WIDTH` | ALU 源操作数 2（链接偏移、`rs2` 或立即数） | `req_alu_o=1` 时有效 | 暂停时冻结保持 |
| `alu_op_info_o` | 模块输出 | `ALU_OP_WIDTH`（39） | ALU 独热子操作编码总线 | `req_alu_o=1` 时有效 | 未启用扩展位恒为 0；暂停时保持 |
| `alu_result_sel_o` | 模块输出 | `ALU_RESULT_SEL_WIDTH`（5） | 预编码的 ALU 结果多路选择器索引 | `req_alu_o=1` 时有效 | 暂停时保持；五级流水线最低位由并行路径生成 |
| `req_bjp_o` | 模块输出 | 1 | 分支与跳转单元执行请求 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `bjp_op_jal_o` | 模块输出 | 1 | `JAL` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_op_beq_o` | 模块输出 | 1 | `BEQ` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_op_bne_o` | 模块输出 | 1 | `BNE` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_op_blt_o` | 模块输出 | 1 | `BLT` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_op_bltu_o` | 模块输出 | 1 | `BLTU` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_op_bge_o` | 模块输出 | 1 | `BGE` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_op_bgeu_o` | 模块输出 | 1 | `BGEU` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_op_jalr_o` | 模块输出 | 1 | `JALR` 指令标志 | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bjp_adder_result_o` | 模块输出 | `INST_ADDR_WIDTH` | 预计算的分支目标地址（`PC + imm`） | `req_bjp_o=1` 时有效 | 暂停时冻结保持 |
| `bpu_cond_recovery_pc_o` | 模块输出 | `INST_ADDR_WIDTH` | 条件分支预测失败恢复地址 | `ENABLE_BPU_ENHANCED=1` 且 `req_bjp_o=1` 时有效 | 关闭增强 BPU 时恒为 0；暂停时保持 |
| `pred_taken_o` | 模块输出 | 1 | 寄存后的分支预测方向 | `ENABLE_BPU_ENHANCED=1` 且 `pipe_inst_valid_o=1` 时有效 | 关闭增强 BPU 或冲刷时为 0；暂停时保持 |
| `is_pred_branch_o` | 模块输出 | 1 | 寄存后的预测条件分支标志 | `pipe_inst_valid_o=1` 时有效 | 暂停时保持；等待槽发射时为 0 |
| `is_pred_jalr_o` | 模块输出 | 1 | 寄存后的预测 `JALR` 标志 | `pipe_inst_valid_o=1` 时有效 | 暂停时保持；等待槽发射时为 0 |
| `pred_target_o` | 模块输出 | `INST_ADDR_WIDTH` | 寄存后的分支预测目标地址 | `pipe_inst_valid_o=1` 时有效 | 暂停时保持；等待槽发射时为 0 |
| `req_mul_o` | 模块输出 | 1 | 乘法单元执行请求 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `mul_op_mul_o` | 模块输出 | 1 | `MUL` 操作标志 | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op_mulh_o` | 模块输出 | 1 | `MULH` 操作标志 | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op_mulhsu_o` | 模块输出 | 1 | `MULHSU` 操作标志 | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op_mulhu_o` | 模块输出 | 1 | `MULHU` 操作标志 | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op_clmul_o` | 模块输出 | 1 | `CLMUL` 操作标志（`Zbc` 扩展） | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op_clmulh_o` | 模块输出 | 1 | `CLMULH` 操作标志（`Zbc` 扩展） | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op_clmulr_o` | 模块输出 | 1 | `CLMULR` 操作标志（`Zbc` 扩展） | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op1_o` | 模块输出 | `REG_DATA_WIDTH` | 乘法源操作数 1（`rs1`） | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_op2_o` | 模块输出 | `REG_DATA_WIDTH` | 乘法源操作数 2（`rs2`） | `req_mul_o=1` 时有效 | 暂停时冻结保持 |
| `mul_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 乘法请求携带的 `commit id` | `req_mul_o=1` 时有效 | 与 `commit_id_o` 同源，暂停时保持 |
| `req_div_o` | 模块输出 | 1 | 除法单元执行请求 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `div_op_div_o` | 模块输出 | 1 | `DIV` 操作标志 | `req_div_o=1` 时有效 | 暂停时冻结保持 |
| `div_op_divu_o` | 模块输出 | 1 | `DIVU` 操作标志 | `req_div_o=1` 时有效 | 暂停时冻结保持 |
| `div_op_rem_o` | 模块输出 | 1 | `REM` 操作标志 | `req_div_o=1` 时有效 | 暂停时冻结保持 |
| `div_op_remu_o` | 模块输出 | 1 | `REMU` 操作标志 | `req_div_o=1` 时有效 | 暂停时冻结保持 |
| `div_op_word_o` | 模块输出 | 1 | RV64 32 位字除法与求余操作修饰位 | `ENABLE_RV64=1` 且 `req_div_o=1` 时有效 | RV32 下恒为 0；暂停时保持 |
| `div_op1_o` | 模块输出 | `REG_DATA_WIDTH` | 除法源操作数 1（`rs1`） | `req_div_o=1` 时有效 | 暂停时冻结保持 |
| `div_op2_o` | 模块输出 | `REG_DATA_WIDTH` | 除法源操作数 2（`rs2`） | `req_div_o=1` 时有效 | 暂停时冻结保持 |
| `div_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 除法请求携带的 `commit id` | `req_div_o=1` 时有效 | 与 `commit_id_o` 同源，暂停时保持 |
| `req_csr_o` | 模块输出 | 1 | CSR 单元执行请求 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `csr_addr_o` | 模块输出 | `BUS_ADDR_WIDTH` | 零扩展后的 12 位 CSR 寄存器地址（直接取自 `inst_q[31:20]`） | `req_csr_o=1` 时有效 | 暂停时冻结保持 |
| `csr_read_sel_o` | 模块输出 | `CSR_READ_SEL_WIDTH`（5） | 预译码的 CSR 读选择编码（在 `dispatch` 内前移预译码） | `ENABLE_CSR_READ_PREDECODE=1` 且 `req_csr_o=1` 时有效 | 未启用或未匹配支持 CSR 时为 `CSR_READ_NONE`；暂停时保持 |
| `csr_op1_o` | 模块输出 | `REG_DATA_WIDTH` | CSR 写入操作数（`rs1` 或 5 位零扩展立即数） | `req_csr_o=1` 时有效 | 暂停时冻结保持 |
| `csr_csrrw_o` | 模块输出 | 1 | `CSRRW`/`CSRRWI` 操作标志 | `req_csr_o=1` 时有效 | 暂停时冻结保持 |
| `csr_csrrs_o` | 模块输出 | 1 | `CSRRS`/`CSRRSI` 操作标志 | `req_csr_o=1` 时有效 | 暂停时冻结保持 |
| `csr_csrrc_o` | 模块输出 | 1 | `CSRRC`/`CSRRCI` 操作标志 | `req_csr_o=1` 时有效 | 暂停时冻结保持 |
| `req_mem_o` | 模块输出 | 1 | 加载存储单元执行请求 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `mem_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 访存请求携带的 `commit id` | `req_mem_o=1` 时有效 | 与 `commit_id_o` 同源，暂停时保持 |
| `mem_op_lb_o` | 模块输出 | 1 | `LB` 加载标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_lh_o` | 模块输出 | 1 | `LH` 加载标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_lw_o` | 模块输出 | 1 | `LW` 加载标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_lbu_o` | 模块输出 | 1 | `LBU` 加载标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_lhu_o` | 模块输出 | 1 | `LHU` 加载标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_lwu_o` | 模块输出 | 1 | `LWU` 加载标志（RV64 专用） | `ENABLE_RV64=1` 且 `req_mem_o=1` 时有效 | RV32 下恒为 0；暂停时保持 |
| `mem_op_ld_o` | 模块输出 | 1 | `LD` 加载标志（RV64 专用） | `ENABLE_RV64=1` 且 `req_mem_o=1` 时有效 | RV32 下恒为 0；暂停时保持 |
| `mem_op_load_o` | 模块输出 | 1 | 加载指令总标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_store_o` | 模块输出 | 1 | 存储指令总标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_sb_o` | 模块输出 | 1 | `SB` 存储标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_sh_o` | 模块输出 | 1 | `SH` 存储标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_sw_o` | 模块输出 | 1 | `SW` 存储标志 | `req_mem_o=1` 时有效 | 暂停时冻结保持 |
| `mem_op_sd_o` | 模块输出 | 1 | `SD` 存储标志（RV64 专用） | `ENABLE_RV64=1` 且 `req_mem_o=1` 时有效 | RV32 下恒为 0；暂停时保持 |
| `mem_op_amo_o` | 模块输出 | 1 | 原子内存操作有效标志 | `ENABLE_A=1` 且 `req_mem_o=1` 时有效 | 关闭 A 扩展时恒为 0；暂停时保持 |
| `mem_amo_op_o` | 模块输出 | `AMO_OP_WIDTH`（4） | 原子操作子类型编码 | `mem_op_amo_o=1` 时有效 | 关闭 A 扩展时恒为 `AMO_OP_NONE`；暂停时保持 |
| `mem_op_amo_d_o` | 模块输出 | 1 | RV64 64 位原子操作宽度标志 | `ENABLE_A=1 && ENABLE_RV64=1` 时有效 | 其余配置恒为 0；暂停时保持 |
| `mem_addr_o` | 模块输出 | `BUS_ADDR_WIDTH` | AGU 输出的有效访存地址 | `req_mem_o=1` 时有效 | 非访存指令在 AGU 门控为 0；暂停时保持 |
| `mem_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | 存储写数据（`rs2`） | `req_mem_o=1` 且 `mem_op_store_o=1` 时有效 | 暂停时冻结保持 |
| `mem_wmask_o` | 模块输出 | `BUS_DATA_WIDTH / 8`（4 或 8） | AGU 生成的字节写选通掩码 | `req_mem_o=1` 且 `mem_op_store_o=1` 时有效 | 非存储指令为全 0；暂停时保持 |
| `mem_misaligned_load_o` | 模块输出 | 1 | 加载地址边界检查异常标志 | `req_mem_o=1` 且触发异常时有效 | 复位与冲刷时为 0；RV32 启用非自然边界支持时恒为 0 |
| `mem_misaligned_store_o` | 模块输出 | 1 | 存储地址边界检查异常标志 | `req_mem_o=1` 且触发异常时有效 | 复位与冲刷时为 0；RV32 启用非自然边界支持时恒为 0 |
| `lsu_hot_cache_hit_o` | 模块输出 | 1 | LSU L0 Cache 预检命中指示或早期 DTCM 读命中指示 | `ENABLE_LSU_HOT_CACHE=1` 且无冲突/未暂停回退时有效 | 复位、冲刷、冲突取消或早期 DTCM 模式下暂停保持时清零；关闭时恒为 0 |
| `lsu_hot_cache_way_o` | 模块输出 | 1 | LSU L0 Cache 命中路号（0 或 1） | `lsu_hot_cache_hit_o=1` 时有效 | 早期 DTCM 读模式、单路模式或冲突取消时恒为 0 |
| `dtcm_early_re_o` | 模块输出 | 1 | 派遣级早期 DTCM 读使能输出 | `USE_EARLY_DTCM_READ=1`、`issue_inst_valid=1` 且 `dtcm_early_cand=1` 时有效 | 非早期 DTCM 读模式下恒为 0；暂停或 `lsu_dtcm_early_ready_i=0` 时置 0 |
| `dtcm_early_raddr_o` | 模块输出 | `DTCM_ADDR_WIDTH` | 派遣级早期 DTCM 读字节地址输出 | `dtcm_early_re_o=1` 时有效 | 直接取自预计算访存地址低 `DTCM_ADDR_WIDTH` 位；非早期 DTCM 模式下恒为 0 |
| `sys_op_nop_o` | 模块输出 | 1 | `NOP` 系统操作标志 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `sys_op_mret_o` | 模块输出 | 1 | `MRET` 返回操作标志 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `sys_op_ecall_o` | 模块输出 | 1 | `ECALL` 环境调用异常标志 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `sys_op_ebreak_o` | 模块输出 | 1 | `EBREAK` 断点异常标志 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `sys_op_fence_o` | 模块输出 | 1 | `FENCE` 内存屏障标志 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |
| `sys_op_dret_o` | 模块输出 | 1 | `DRET` 调试返回标志 | `pipe_inst_valid_o=1` 门控有效 | 复位与冲刷时为 0；暂停时保持 |

### 3.7.2 AGU 子模块端口

AGU（`agu`）为纯组合逻辑子模块，不依赖时钟与复位信号，其端口定义如下。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `op_mem` | 模块输入 | 1 | 当前指令为访存类有效标志 | 高电平有效 | 低电平时门控地址输出与字节写选通为全 0 |
| `mem_info` | 模块输入 | `DECINFO_WIDTH`（43） | 经 `op_mem` 掩码后的访存子操作译码控制字 | `op_mem=1` 时有效 | 纯组合输入，随上游暂停自动保持 |
| `mem_addr_i` | 模块输入 | `BUS_ADDR_WIDTH` | 加法器计算得到的原始有效访存地址 | `op_mem=1` 时有效 | 纯组合输入，低位用于字节写选通移位与地址边界检查 |
| `mem_op_lb_o` | 模块输出 | 1 | `LB` 加载子操作标志 | `op_mem=1` 时有效 | 纯组合输出，非访存时为 0 |
| `mem_op_lh_o` | 模块输出 | 1 | `LH` 加载子操作标志 | `op_mem=1` 时有效 | 纯组合输出，非访存时为 0 |
| `mem_op_lw_o` | 模块输出 | 1 | `LW` 加载子操作标志 | `op_mem=1` 时有效 | 纯组合输出，非访存时为 0 |
| `mem_op_lbu_o` | 模块输出 | 1 | `LBU` 加载子操作标志 | `op_mem=1` 时有效 | 纯组合输出，非访存时为 0 |
| `mem_op_lhu_o` | 模块输出 | 1 | `LHU` 加载子操作标志 | `op_mem=1` 时有效 | 纯组合输出，非访存时为 0 |
| `mem_op_lwu_o` | 模块输出 | 1 | `LWU` 加载子操作标志（RV64 专用） | `ENABLE_RV64=1` 且 `op_mem=1` 时有效 | RV32 下恒为 0 |
| `mem_op_ld_o` | 模块输出 | 1 | `LD` 加载子操作标志（RV64 专用） | `ENABLE_RV64=1` 且 `op_mem=1` 时有效 | RV32 下恒为 0 |
| `mem_op_load_o` | 模块输出 | 1 | 加载类指令总标志 | `op_mem=1` 时有效 | 纯组合输出，非访存时为 0 |
| `mem_op_store_o` | 模块输出 | 1 | 存储类指令总标志 | `op_mem=1` 时有效 | 纯组合输出，非访存时为 0 |
| `mem_addr_o` | 模块输出 | `BUS_ADDR_WIDTH` | 门控后的有效访存地址 | `op_mem=1` 时输出 `mem_addr_i` | `op_mem=0` 时输出全 0 |
| `mem_wmask_o` | 模块输出 | `BUS_DATA_WIDTH / 8`（4 或 8） | 字节写选通掩码 | `op_mem=1` 且为存储指令时有效 | 非存储指令输出全 0；非自然边界访问保持自然移位截断 |
| `misaligned_load_o` | 模块输出 | 1 | 加载地址边界检查异常标志 | `mem_op_load_o=1` 且地址低位不满足宽度要求时为 1 | RV32 启用 `ENABLE_MISALIGNED_DATA` 时恒为 0 |
| `misaligned_store_o` | 模块输出 | 1 | 存储地址边界检查异常标志 | `mem_op_store_o=1` 且地址低位不满足宽度要求时为 1 | RV32 启用 `ENABLE_MISALIGNED_DATA` 时恒为 0 |

### 3.7.3 `hot_cache_pending_match` 子模块端口

`hot_cache_pending_match` 为纯组合逻辑子模块，承担发射侧 LSU L0 Cache 标签目录的读后写旁路匹配，当 `WAYS == 1` 时通过条件生成块隔离第 1 路逻辑。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `lookup_cacheable_i` | 模块输入 | 1 | 当前查找地址落入可缓存 DTCM 区间标志 | 高电平有效 | 低电平时强制 `match0_o` 与 `match1_o` 为 0 |
| `lookup_idx_i` | 模块输入 | `IDX_WIDTH` | 查找组索引 | `lookup_cacheable_i=1` 时有效 | 与挂起更新组索引比较以判断是否命中同组 |
| `lookup_tag_i` | 模块输入 | `TAG_WIDTH` | 查找地址标签 | `lookup_cacheable_i=1` 时有效 | 分别与目录 RAM 读出标签及挂起更新标签比较 |
| `stored_valid0_i` | 模块输入 | 1 | 目录 RAM 读出的第 0 路有效位 | 持续有效 | 同组挂起清除或第 0 路覆写时被旁路覆盖 |
| `stored_tag0_i` | 模块输入 | `TAG_WIDTH` | 目录 RAM 读出的第 0 路标签 | `stored_valid0_i=1` 时有效 | 与 `lookup_tag_i` 相等时形成第 0 路已存匹配 |
| `stored_valid1_i` | 模块输入 | 1 | 目录 RAM 读出的第 1 路有效位（双路有效） | `WAYS == 2` 时有效 | 单路模式下不参与逻辑综合 |
| `stored_tag1_i` | 模块输入 | `TAG_WIDTH` | 目录 RAM 读出的第 1 路标签（双路有效） | `WAYS == 2` 且 `stored_valid1_i=1` 时有效 | 单路模式下不参与逻辑综合 |
| `pending_valid_i` | 模块输入 | 1 | 存在尚未写入目录 RAM 的挂起更新事件 | 高电平有效 | 低电平时输出直接等价于目录 RAM 读出匹配结果 |
| `pending_clear_i` | 模块输入 | 1 | 挂起更新为失效清除操作标志 | `pending_valid_i=1` 时有效 | 高电平时屏蔽目标组已有匹配且不产生新命中 |
| `pending_full_i` | 模块输入 | 1 | 挂起清除作用于整表标志 | `pending_valid_i=1` 时有效 | 高电平时无论组索引是否相等均判定影响当前查找 |
| `pending_idx_i` | 模块输入 | `IDX_WIDTH` | 挂起更新组索引 | `pending_valid_i=1` 时有效 | 与 `lookup_idx_i` 相等时触发同组旁路覆盖 |
| `pending_tag_i` | 模块输入 | `TAG_WIDTH` | 挂起更新写入标签 | `pending_valid_i=1 && !pending_clear_i` 时有效 | 与 `lookup_tag_i` 相等时在目标路产生前递命中 |
| `pending_way_i` | 模块输入 | 1 | 挂起更新目标路号（双路有效） | `WAYS == 2` 且挂起写入有效 | 决定覆写第 0 路或第 1 路匹配结果 |
| `match0_o` | 模块输出 | 1 | 旁路修正后的第 0 路最终命中标志 | `lookup_cacheable_i=1` 时有效 | 纯组合输出，反映相邻周期最新目录状态 |
| `match1_o` | 模块输出 | 1 | 旁路修正后的第 1 路最终命中标志 | `WAYS == 2` 且 `lookup_cacheable_i=1` 时有效 | `WAYS == 1` 时恒置 `1'b0` |
