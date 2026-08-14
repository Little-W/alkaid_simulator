# P3 A200T 面积审计与 RTL 收敛方案

## 1. 目的、范围与结论

本文把 P3（`PIPELINE_STAGES=3`）在 A200T 上的面积问题沉淀为一份独立的、可执行的 RTL 审计记录。它只覆盖默认功能配置下的 P3；不通过修改默认配置、BHT/BPU 容量、cache 开关、FPGA 原语或综合约束取得面积数字。

审计结论是：当前 `u_core=3438 LUT` 的主要缺口不在乘法器、分支比较器或普通 EXU 旁路，而在 P3 特有的三类控制/缓冲结构：IDU 指令保留栈、HDU 的四 tag CAM 记分牌，以及通用多事务 LSU。前两个历史筛选已证明前端保存结构存在 **80 LUT 以上** 的总核面积空间；LSU 和 HDU 都有大于 80 LUT 的结构性精简机会，但尚未实施，不能当作已取得的结果。

优先实施顺序建议为：

1. P3-only、单未完成事务的 LSU；
2. 保持 IFU 局部反压的 P3 指令保持结构重构；
3. 在 LSU 收紧后，以固定 producer lane 取代 P3 四 tag CAM。

WBU 的 `tag -> rd`/completion sidecar 优化属于独立工作项；本文不重写它，避免和该项实现发生冲突。

## 2. 审计基线与证据口径

本节所有数字均来自以下同一份综合快照，而非不同候选之间混用的结果：

- RTL 快照：`build/worktrees/p3_p4_area_snapshot`
- 目标器件：`xc7a200tfbg484-3`
- 时钟：`clk=50 MHz`（20.000 ns）
- 综合策略：`AreaOptimized_high`
- 参数：`XLEN=32`、`PIPELINE_STAGES=3`
- 默认功能配置：`ENABLE_MISALIGNED_DATA=0`、`ENABLE_LSU_HOT_CACHE=0`、`ENABLE_BPU_ENHANCED=0`、`ENABLE_BPU_LEGACY=1`
- 报告：`build/worktrees/p3_p4_area_snapshot/build/p3_a200t_50m_snapshot_synth/{utilization_hier_synth.rpt,timing_summary_synth.rpt}`

| 指标 | 结果 |
| --- | ---: |
| `u_core` | 3438 LUT（3148 Logic LUT + 290 LUTRAM） |
| `u_core` FF | 1576 |
| DSP | 4 |
| 综合 WNS / TNS | +2.718 ns / 0 ns |
| P3 面积目标 | `u_core <= 3000 LUT` |
| 距目标缺口 | 438 LUT |

该结果仅为 synthesized timing/area 筛选结果，不能替代 A200T full-routed 签核结果。本文也没有运行 Vivado 或 Verilator；所有判断来自已有报告、综合网表层级和 RTL 静态审阅。

### 2.1 核内层级热点

| 层级 | LUT | FF | 审计判断 |
| --- | ---: | ---: | --- |
| `u_dispatch` / `u_hdu` | 662 / 627 | 226 / 32 | 最大的纯控制逻辑热点；P3 four-tag CAM 是主要候选。 |
| `u_exu` | 775 | 558 | 其中 `u_div=340`、`u_lsu_lsu=289`、`u_mul=80`。LSU 是唯一仍有大块可收敛的 P3 数据通路。 |
| `u_idu` / `u_inst_reserve_stack` | 743 | 5 | P3 的 2-entry IRS 几乎占满整个 IDU。 |
| `u_wbu` | 580 | 90 | 本体 525 LUT，P3 ALU FIFO 只有 55 LUT；不是独立 80-LUT 目标。 |
| `u_ifu` | 527 | 244 | 必须避免把 ID/Dispatch 的 stall 扩散成宽 IFU payload 的 CE/hold。 |

层级数字会受到跨层级优化影响，因此以 `u_core` 的总变化决定是否接受；不能用一个子模块数字单独宣布面积收益。

## 3. 已确认的边界与不应重复的方向

### 3.1 已经在 P3 静态裁剪的逻辑

`exu.sv` 以 `STAGE3_INTERLOCKED = (PIPELINE_STAGES == 3)` 选择 P3 分支。普通 result-bank bypass 在 P3 已固定无效，`exu_bypass_bank` 不例化；`USE_ALU_BRANCH_COMPARE` 在 P3 已为真，使 ALU 和条件分支比较共享运算器。因此：

- 不要再以“删除 P3 普通旁路”作为 80-LUT 候选；历史端口/常量清理量级只有约 20 LUT；
- 不要复制分支比较器或把 ALU/BRU 再拆开；当前结构已经符合共享要求；
- `exu_mul` 在 RV32 P3 已采用单周期乘法，80 LUT + 4 DSP 是完整 RV32M 语义的合理代价，不是首要面积目标；
- `exu_div` 的 `saved_div_waddr` sidecar 在层级报告中仅 16 LUT；删它既达不到目标，也会损害多周期除法提交的正确性。

对 E203 式“DIV 借用 ALU”的额外审阅也已排除其作为当前主路径：Alkaid P3 的
DIV 启动后仍允许无依赖 ALU/分支进入 EXU，因而 ALU 与 DIV 并非天然互斥。安全共享
必须新增 ALU 优先仲裁、DIV 微步暂停与公平/liveness 规则；即使完全移除 `u_div` 的
320 LUT，当前 3354-LUT ticket-sidecar 候选仍高于 3000 LUT，实际可省的仅是一条
33-bit subtract chain、很可能只是几十 LUT。因此不应在尚未收敛 HDU/WBU/IRS 前实施。

### 3.2 不能删除预测侧带信息

虽然默认配置关闭 enhanced BPU，但本次综合明确启用了 legacy BPU。P3 `inst_reserve_stack` 中的 `is_pred_branch`、`is_pred_jalr`、`pred_target`、PC、指令长度等字段是错误路径恢复/预测校验的同一 token 的组成部分。不能为了压缩 IRS 而丢弃、分离或异步重建这些字段。

### 3.3 不把 WBU FIFO 当作独立大目标

`wbu.sv` 中 P3 的 `stage3_alu_fifo` 只有 55 LUT（其中 28 LUTRAM）。历史可移植 FIFO 改写反而使 WBU 从 580 LUT 变为 594 LUT。因此不得单独删除该 FIFO 来追求 80 LUT；它仍承担 long-latency completion 与连续 ALU 写回冲突的解耦。WBU 的 tag/rd sidecar 由独立优化项处理，本审计只要求其他模块保持其已有的 completion/commit 接口。

## 4. 候选 A：P3 专用单未完成事务 LSU

### 4.1 为什么它是第一个实施目标

当前 `exu_lsu.sv` 即使在 P3 默认配置下仍保留：

- `INPUT_FIFO_DEPTH=2` 的完整请求 FIFO；
- 深度为 2 的 read FIFO；
- 深度为 2 的 write FIFO 和写响应状态；
- 为 misaligned、atomic、hot-cache 及并行请求准备的宽 payload/选择控制。

综合后 `u_lsu_lsu=289 LUT / 271 FF`。在默认 P3 中，misaligned、atomic、hot-cache 都关闭，P3 又已经通过 HDU 对数据相关做互锁；以一个单未完成事务状态机取代三组双 entry 队列，保守估计有 **80–140 LUT** 的可收敛空间。该范围是结构性估计，必须以新的 `u_core` 综合报告确认。

### 4.2 精确落点和接口

仅在 `exu_lsu.sv` 新增/选择 `PIPELINE_STAGES==3` 的实现分支；必要时由 `exu.sv` 传入一个静态 P3 参数。P4/P5 的现有 `exu_lsu` 路径不得改变。保持外部端口不变，特别是：

- 请求输入：`req_mem_i`、load/store opcode、`rd_addr_i`、`mem_addr_i`、`mem_wdata_i`、`mem_wmask_i`、`commit_id_i`；
- 背压/事务状态：`mem_stall_o`、`mem_busy_o`；
- 完成侧带：`reg_wdata_o`、`reg_we_o`、`reg_pending_waddr_o`、`pending_commit_id_o`、`reg_waddr_o`、`commit_id_o`；
- 全部 AXI read/write/response 信号。

P3 状态可最小化为 `IDLE`、`LOAD_WAIT_R`、`STORE_WAIT`（对 AXI-Lite 写地址/写数据可用 `aw_sent`、`w_sent` 两位而非 FIFO）。需保存的唯一请求记录为：load type、store size/mask、地址、写数据、`rd`、`commit_id` 和是否写 GPR。默认配置的 hot/misaligned/atomic 侧带在 P3 分支中应通过常量合法地关闭，而不是改变顶层配置。

### 4.3 协议、flush 和性能风险

- 接收一笔内存请求后，直到 R 或 B response 被消费前，`mem_stall_o` 必须阻止下一笔 P3 内存请求；
- store 也必须保留到 B response 结束，不能在 AW/W handshake 后立即复用 P3 transport；
- flush 只能清除该事务的 architectural-live/GPR-write 资格，绝不能丢弃正在进行的 AXI 事务或提前复用其 `commit_id`；response 必须排空；
- `reg_pending_waddr_o` 与 `pending_commit_id_o` 必须在从请求接受到 response 完成的全程稳定，供现有 WBU/HDU liveness 路径识别；
- 性能风险是连续 load/store 的重叠消失。P3 CoreMark 的门槛为 332，因此必须先用 O0 仿真筛选，再看 score 是否仍有余量；若掉分显著，这一候选不应以面积为由强行合入。

### 4.4 最小验证集

1. load-use、store-load、连续 store、连续 load、零寄存器 load；
2. outstanding load 后的 redirect/exception、outstanding store 后的 interrupt；
3. AXI AW 与 W 不同周期 ready、R/B backpressure；
4. default P3 CoreMark，要求 `crcfinal=0xe714`、Iterations/Sec `>=332`、Program Done；
5. `rv32ui` load/store、`rv32mi` trap/interrupt，以及 P3/P4 同源编译检查；
6. A200T `AreaOptimized_high` 综合。仅当总核面积至少减少 80 LUT 且时序仍为正时，再进入 routed 测试。

#### 单事务 LSU 探针结果：拒绝

该方案已在隔离候选中完成编译与真实 cwd 的 P3 default O0 CoreMark。功能结果为 `crcfinal=0xe714`、Program Done，但只有 279.817335 Iter/s、429525 cycles；内部 `input_full/read_full` 累积到159015，证明连续访存窗口被单事务状态机串行化。它远低于332性能门槛，因此不进入综合/route，也不合并。该结果同时说明不能把“默认关闭 hot/misaligned/atomic”误解成可以缩减基本 load 并发。

## 5. 候选 B：保持 IFU 局部反压的 P3 IRS 重构

### 5.1 已有实测说明什么

基线 P3 的 `idu.sv` 固定使用 `inst_reserve_stack` 深度 2，整个 `u_idu` 为 743 LUT。两个历史试验给出了有价值但不可直接接受的边界：

| 试验 | `u_core` | 相对基线 | default CoreMark | 结论 |
| --- | ---: | ---: | ---: | --- |
| 1-entry elastic skid | 3353 | -85 LUT | 348.461195，CRC 正确，Program Done | 证明前端保持结构存在至少 80 LUT 的总面积空间；但 IDU 自身变为 794 LUT，宽 FF/mux 写法不可直接采用。 |
| 无 IRS direct | 3340 | -98 LUT | 336.455641，CRC 正确，Program Done | IRS 可被剪除，但把 `stall_id` 传播至 IFU 后 IFU 从 527 膨胀至 1240 LUT，且性能余量很小；该实现模式必须拒绝。 |

因此，正确目标不是“完全删 IRS”，而是 **在 IDU 内保持一个小而完整的局部弹性边界**，消除重复的存储/选择而不把 late stall 广播到 IFU。

### 5.2 精确落点和实现契约

修改范围限于 P3 elaboration：

- `idu.sv` 的 `gen_three_stage_decode_issue`；
- `inst_reserve_stack.sv` 的 `FIFO_DEPTH==2` P3 实现；
- 如需控制接线，仅允许调整 `ctrl.sv` 的 P3 IF 反压来源，禁止把 `stall_id` 直接变为全宽 IFU payload hold。

推荐从“head + skid”协议审阅开始，而不是直接把两份宽 record 改为普通 DFF：

1. IFU 正常提供的完整 token（instruction、PC、长度、legacy prediction metadata）在同一边界原子地进入 head/skid；
2. Decode/Dispatch 未阻塞时可 fall-through；阻塞时仅保留最多一个后继 token，且 `irs_stall_flag_o` 只在本地容量耗尽时反压 IFU；
3. `CU_FLUSH` 必须同时废弃属于错误路径的 head/skid token，所有预测元数据与指令不可拆开更新；
4. 不能用 `CU_STALL_ID` 驱动 IFU 的全宽 `ifu_pipe` 保持；IFU 只看局部 FIFO 满/可接收条件。

候选的可接受形式可以是二 entry 的专门移位寄存器、经过综合验证的共享 record 选择，或利用已有 IFU head 作为第一 entry、只保存一个 IDU skid record。哪一种更小应由综合决定；历史 1-entry DFF 版本已经表明“看似简单的 FF 方案”未必优于 LUTRAM。

### 5.3 风险与验收

风险集中在三点：head/skid 同周期 push+pop、flush 与前一周期 IFU response 交叠、以及容量从二 entry 降为一 entry 时的 CoreMark 退化。实现后必须至少复跑 branch/redirect directed test、压满 IRS 的依赖序列、default CoreMark，并与基线的 IFU/IDU/LUTRAM 一同比较。只有总 `u_core` 减少至少 80 LUT、IFU 不出现类似 527→1240 LUT 的反弹、且 CoreMark `>=332` 时才可保留。

#### 当前窄控制候选（待综合）

`p3_irs_ctrl_compact` 已实现一个比 head/skid 更保守的 P3-only 候选：保留原 2-entry distributed-RAM payload、fall-through 和“full 时不接受同周期 push+pop”的协议，只将有效项控制从 `count + fifo_full_r` 收敛为合法编码 `00/01/10` 的 `occ`。其中 `occ[1]` 等价于原 `fifo_full_r`，所以移除了一个 FF、其更新锥以及二位加/减计数表达式。flush 优先将 `occ` 和指针归零；数据 RAM 不清零。

该候选使用原模型与新模型的锁步 TB 覆盖 reset、flush、empty/full、指针回绕和 512 个随机控制周期，1041 项 full/valid/数据/预测侧带比较均通过；从候选真实目录的 P3 default O0 CoreMark 得到 348.772321 Iter/s、`crcfinal=0xe714`、Program Done。其后在 A200T 50 MHz `AreaOptimized_high` OOC 得到 WNS `+2.020ns`、`u_core=3441 LUT`，反而比3438-LUT snapshot 增3 LUT，IDU也升至838 LUT。因此该等价控制写法已拒绝、不route；功能等价不代表更好的 LUT 映射。

## 6. 候选 C：P3 HDU 从四 tag CAM 改为固定 producer lane

### 6.1 当前成本和问题

`hdu.sv:hdu_stage3_compact` 目前使用四个 transport tag：`slot_valid[3:0]`、`slot_rd_addr[0:3]`、`slot_ordered[3:0]` 和 `arch_live[3:0]`。它对 rs1、rs2、rd 分别做四路五位 destination CAM，随后再做 tag priority encode、completion match、flush liveness 处理。这一块单独为 627 LUT。

简单把 tag 数从四降到三不是答案。已有三-tag CAM 试验将 `u_hdu` 增至 858 LUT、总核仅降至 3343 LUT，说明 LUT 映射的主导项是 CAM/encoder/control 形式，而不是 tag 位数。

### 6.2 需要的结构性改法

在候选 A 将 LSU 限为一个未完成事务后，P3 可评估以下固定 lane 记分牌，而不是继续使用动态 tag index：

- 两条 short-result lane：ALU/BRU/MUL/CSR 的固定次序结果；
- 一条独立 LSU lane：仅表示单笔待响应 load/store；
- 每条 lane 仅保存 `{transport_valid, arch_live, rd, ordered}`；
- RAW/WAW 是对 2 个 regular lane + 1 个 LSU lane 的固定比较；WBU/dispatch 使用显式 lane ID 或 one-hot live，而非四项数组的可变索引与优先编码。

精确相关文件为 `hdu.sv` 的 `hdu_stage3_compact`、`dispatch.sv` 的 allocation/wait wakeup、`core_top.sv` 的 P3 commit/liveness 接线。WBU 的 tag-to-rd 映射不在此项重写范围；接口协调原则是让 WBU 继续输出原有 `commit_valid/commit_id/commit_reg_waddr`，或增加等价的 P3 lane completion 标识后由 owner 统一转换。

### 6.3 功能契约和风险

- completion 和 allocation 默认不得跨 lane 复用。若要消除 drain/reallocate bubble，只能允许同一 named lane 在目的地址匹配的 completion 边沿重分配；旧 response 已被 WBU 消费而新请求不会在同一边沿返回。该例外必须通过定向回归证明，不得退化为通用 free-list；
- flush 只清 `arch_live`，绝不清 `transport_valid`。已杀 response 必须继续到 WBU 释放 lane；
- 所有非 x0 写者（ALU、MUL、DIV、load、CSR、JAL/JALR link）必须获得一个可追踪的 producer lane；store 不写 GPR但仍要保留必要的有序/barrier 状态；
- 连续 ALU 写回与 WBU 的两个 entry skid FIFO 必须共同验证，不能仅以“普通 ALU 一周期”假设其永远不会并发；
- 此项预期可减少四组 CAM/priority/dynamic-index 控制，目标为 **至少 80 LUT**，但目前没有独立综合数据，故须先做小范围实现和综合筛选。

该方向是面积潜力最大、功能风险也最高的一项。若候选 A 的 LSU 降并发导致 CoreMark 余量不足，不能独立实施此项，因为现有四 tag 的最大 live transaction 数就不再有明确上界。

#### 固定 lane 探针结果：恢复后进入面积筛选

最初两个 P3 default O0 CoreMark 探针确认了容量边界：`2 short + 1 long`（LSU优先）为304.462197 Iter/s、394075 cycles、CRC正确；扩为两个静态 long lane、且禁止 completion 同边沿复用时为331.038135 Iter/s、366009 cycles、CRC正确，未达332。

初版恢复只去除了部分人工 completion bubble：`short0`、`short1` 与 LSU/fallback 只能在自己的目的地址匹配 completion 边沿重新分配，未恢复动态 CAM/free-list allocator。该初版真实候选目录的 default P3 O0 CoreMark 为344.770520 Iter/s、`crcfinal=0xe714`、Program Done、290211 ticks、353492 cycles；23项直接 ISA 程序覆盖 RV32UM、访存、JAL/JALR、六类分支、ma_fetch/illegal/CSR/ecall/ebreak 和 misaligned load/store，均通过。当前 RTL 已将同样的 named-refill 规则扩展到 `serial` lane，必须重新取得对应 CoreMark/定向回归证据后才可把这项成绩归属给最终版本。

该版本尚未得到 A200T 50 MHz `AreaOptimized_high` 综合报告，因而并未证明能节省80 LUT或达到3000 LUT，更不能 route/合并。它是当前应优先进行一次独立高面积综合的 P3 HDU 候选。

## 7. 统一验证与接受流程

所有候选在独立 worktree 中实施，且从候选真实目录运行命令，避免顶层 `make -C` 保留主仓库 `PWD` 而误编译主 RTL。

1. 先只做 RTL 编译/小型 directed regressions；允许本地 Verilator `-O0` 用于筛选，不作为提交内容；
2. 用正确变量名运行 default P3 CoreMark：`RT_NANO_AUTORUN_COREMARK=1`，检查 Program Done、`crcfinal=0xe714` 和分数 `>=332`；
3. 对 MUL/DIV、load/store、branch/flush、trap/interrupt 补充针对性回归；
4. A200T 50 MHz `AreaOptimized_high` 综合，同时记录 `u_core`、LUTRAM、IFU/IDU/HDU/EXU/WBU 层级和 WNS；
5. 只有综合后总核面积 `<=3000 LUT` 且 WNS 为正，才投入 full route；最终接受以 routed WNS > 0 为准；
6. 每项 P3 `generate` 改动后至少做一次 P4/default 构建检查，确保未改变 P4/P5 行为。

## 8. 决策清单

| 优先级 | 工作项 | 是否已实测达 80 LUT | 当前决策 |
| --- | --- | --- | --- |
| P0 | P3-only 单未完成事务 LSU | 否；基于 289-LUT 结构的 80–140 LUT 估计 | 优先实现并先跑 CoreMark 筛选。 |
| P1 | 1-entry P3 IRS skid（保持 IFU 局部反压） | 是；ticket-sidecar 组合实测 -84 LUT | `p3_ticket_sidecar_irs1` 为3270 LUT、WNS +3.758 ns、IFU527 LUT，CoreMark348.461/e714；当前最佳面积候选，但仍超3000目标270 LUT，未route。 |
| 已拒绝 | 固定 producer lane HDU | 性能筛选通过；整核面积无收益 | 2-short+LSU+serial named-refill 版本为3369 LUT、WNS +0.025 ns；不再沿此 lane 分类迭代。 |
| 已拒绝 | E203 式 fixed producer lane | CoreMark 可通过，但整核 +15 LUT | 2 short + LSU + serial named lanes、matched-completion refill 的 A200T50 OOC 为 3369 LUT、WNS +0.025 ns；相对 ticket-sidecar 的 3354 LUT/WNS +3.283 ns 同时面积和时序变差。 |
| 已拒绝 | destination owner-map | HDU 局部 -42 LUT，整核 +70 LUT | 32x2 owner RAM 的多读口复制（`RAM32X1D x6`）虽按预期推断，但 IDU/WBU 跨层回归；不再沿此结构迭代。 |
| 已拒绝 | E203 式 shared ALU/AGU | CoreMark 不变，但整核 +69 LUT | P3-only 将 MEM 地址加法、store mask 和 misalignment 检查移入 EXU 的共享 ALU 路径；A200T50 OOC 得到 3423 LUT、WNS +0.414 ns，比 ticket-sidecar 的 3354 LUT 更差。功能等价没有转化为面积收益，不 route。 |
| 不做 | P3 通用旁路/重复分支比较清理 | 否；已被静态裁剪 | 不投入。 |
| 不做 | 单独删除 P3 WBU ALU FIFO | 否；仅 55 LUT且历史负优化 | 保持，交由独立 tag/rd 任务协调。 |

本文的所有“预期节省”都是实施优先级判断，不是签核数据；签核以同一 RTL 快照的 A200T full-routed 报告和正确配置的功能回归为准。
