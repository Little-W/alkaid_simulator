# 缓存、AXI 弹性边界与 P6 存储子系统设计

## 1. 文档范围和实现状态

本文是缓存/总线存储子系统的**当前代码审计说明**，服务于 P3/P4/P5/P6
参数化流水线的后续集成。它不以接口名称推断功能，也不把候选 worktree
中的代码写成已合入主仓库的能力。

审计范围是当前主仓库工作区、`build/worktrees/p5_a200_directpc`、正在迭代的
`build/worktrees/p6_request_boundary_d865`，以及仅作历史对照的
`build/worktrees/p6_timing_stage`。主仓库当前存在用户未提交的 RTL、工具和
生成物；因此下表的“当前工作区”并不表示已经成为可发布 checkpoint，更不
表示已经通过 PPA 签核。

| 部件 | 当前工作区代码 | P5 候选 | P6 request-boundary 候选 | 当前结论 |
|---|---|---|---|---|
| LSU hot cache（L0） | 已实现于 core/dispatch/EXU | 性能配置已使用 | 仅关闭 `ENABLE_LSU_HOT_CACHE` 并不足以关闭；`ENABLE_DCACHE=1` 仍会复用 L0 | 已有独立历史验证；仍须按各 profile 重验 |
| 指令读 cache wrapper | `axi_lite_read_cache` 已在工作区存在且由 SoC 实例化 | 只有兼容参数，无功能实例 | request-boundary、miss-overlap 和响应预填候选；request-ring 已验证后拒绝 | 主工作区集成未完成签核；P6 版仅候选 |
| AXI ping-pong slice | `axi_lite_pipeline` 已在工作区存在且由 SoC 实例化 | 只有兼容参数，无功能实例 | 已实现并接入 P6 候选；M1 forward 使用 registered-ready | 工作区/候选均未以目标 profile full-route 验收 |
| 通用 D-cache | **没有**独立 SoC D-cache；`ENABLE_DCACHE` 被映射到内部 hot cache | 只有兼容参数 | 当前候选仍复用内部 L0 型存储，不含外置 D-cache | `axi_lite_dtcm_cache` 只在旧的 P6 历史候选，尚未合入 |

这里的“L0”特指已有 LSU hot cache；它不是通用 D-cache。当前 P6 request-
boundary 候选中，`ENABLE_DCACHE` 仍复用这块内部存储；因此即使性能筛选配置
明确关闭 `ENABLE_LSU_HOT_CACHE`，只要 `ENABLE_DCACHE=1`，有效 L0 仍然开启。
旧 `p6_timing_stage` 中存在另一种外置、
write-through 的 `axi_lite_dtcm_cache` 实验；它不能被描述为当前
`ENABLE_DCACHE` 的实现。

### 1.1 代码依据

- 参数默认值和 profile 选择：
  `deps/hardware-level/src/alkaid/rtl/core/config.svh`。
- 当前工作区 SoC 接线：
  `deps/hardware-level/src/alkaid/rtl/soc/alkaid_soc_top.sv`。
- 当前工作区 I-cache 和 AXI slice：
  `rtl/subsys/axi_lite_read_cache.sv`、`rtl/subsys/axi_lite_pipeline.sv`。
- 已实现 L0：`rtl/core/dispatch.sv`、`rtl/core/exu_lsu.sv`、
  `rtl/core/core_top.sv`；详细设计另见
  [LSU Hot Cache Design](../lsu_hot_cache_design.md)。
- P5 参数兼容层：
  `build/worktrees/p5_a200_directpc/.../rtl/soc/alkaid_soc_top.sv`。
- 当前 P6 候选 I-cache、ping-pong 和接线：
  `build/worktrees/p6_request_boundary_d865/.../rtl/subsys/axi_lite_read_cache.sv`、
  `.../rtl/subsys/axi_lite_pipeline.sv`、`.../rtl/soc/alkaid_soc_top.sv`。
- 历史 P6 外置 D-cache 实验：
  `build/worktrees/p6_timing_stage/.../rtl/subsys/axi_lite_dtcm_cache.sv`、
  `.../rtl/soc/alkaid_soc_top.sv`。

## 2. 设计目标与不变条件

缓存和弹性总线边界的目的不是把所有数据路径都打一拍，而是在 P6 中把 AXI
握手、IFU 取指和 LSU 存储器响应从核心长组合锥中隔离出来，并尽量回收新增
延迟带来的 CoreMark 损失。设计必须同时满足以下边界：

- AXI-Lite 的 AW/W 独立握手、B/R 响应顺序、`VALID` 稳定性和
  backpressure 不得因 cache/slice 改变。
- 仅 DTCM 区间可由 L0 或 P6 候选 D-cache 缓存；MMIO、CLINT、PLIC、APB
  及其它地址必须直通，不能投机返回旧数据。
- 不能将 load 数据、cache tag 比较或 `ARREADY` 的长组合结果回拉到
  Dispatch/BRU/PC 选择路径。性能优化须以 token、局部 metadata 或已寄存
  的响应实现。
- P3/P4/P5 默认协议保持原状。`PIPELINE_STAGES=6` 以外的 profile 不得因
  默认打开 cache 或 bus slice 改变可见行为。
- P6 的 cache、ping-pong 和 IF→ID 主取指流水线切分是相互独立的工作项：
  前两者不能被当作“已经增加了主流水级”的替代品。

## 3. 分层和接口位置

```text
                             取指 M0 (AR/R)
core_top / IFU  ------------------------------------+
                                                   v
          当前工作区:  axi_lite_read_cache (可选 I-cache)
                                                   |
                    axi_lite_read_pipeline (0/1/2 ping-pong)
                                                   |
                                              AXI interconnect -> IMEM

                             数据 M1 (AW/W/B/AR/R)
core_top / EXU LSU -----------------------+----------+
                                         |          |
                         当前工作区:  axi_lite_pipeline (可选)
                                         |          |
                                      AXI interconnect -> DMEM/MMIO

当前 P6 request-boundary 候选：
core_top / IFU F0 -> axi_lite_read_cache (request boundary / ordered response)
                  -> axi_lite_read_pipeline -> AXI interconnect
core_top / EXU LSU -> 内部 L0 型 DTCM storage（可选）
                   -> axi_lite_pipeline -> AXI interconnect

历史 P6 外置 D-cache 实验：
core_top / EXU LSU -> axi_lite_dtcm_cache (可选、DTCM-only)
                   -> axi_lite_pipeline -> AXI interconnect

core 内独立 L0：
Dispatch tag/valid shadow <== metadata ==> EXU LSU data body
```

`alkaid_soc_top`（SoC 顶层）对 `ENABLE_DCACHE` 的处理需要特别注意：
`USE_DCACHE = ENABLE_LSU_HOT_CACHE || ENABLE_DCACHE`，随后将该值传给
`core_top.ENABLE_LSU_HOT_CACHE`。所以当前工作区和 P6 request-boundary 候选中
打开 `ENABLE_DCACHE` 实际会复用**内部 L0 型存储**，并不会产生
`axi_lite_dtcm_cache`。这是接口存在但语义尚未统一的状态，不应用于宣称“主
仓库已经具有外置 P6 D-cache”。

## 4. 已实现的 LSU hot cache（内部 L0）

### 4.1 职责和结构

L0 的目标是减少重复 DTCM load 的同步 read 等待，特别是 load-dependent
branch 的等待，而不是提供完整 cache hierarchy。它由两部分组成：

- Dispatch 保存窄的 tag/valid shadow，形成 cacheability、index/tag 和 hit
  决策；命中位及 way 随 dispatch payload 下传。
- EXU LSU 保存按字节组织的数据体；normal AXI read 返回时填充数据体，hit
  时选择本地数据而不发普通 read。填充、store、冲突和清除通过 metadata
  更新 Dispatch shadow。

代码将 `LSU_HOT_CACHE_WAYS` 规整为一或两路，并将深度规整为受支持的几何。
默认是 1 路；性能配置长期使用 `ENABLE_LSU_HOT_CACHE=1`、深度 64。两路只是
RTL 可配置能力，不应在没有面积、时序和命中率证据时作为默认配置。

### 4.2 命中、miss 与反压

- 只有已发射、DTCM、地址操作数 ready、非 AMO、非保守拒绝的非对齐访问才有
  资格命中。
- load hit 还要求 `lsu_hot_cache_ready_i`，因此不绕过未完成 read/write、
  split access 或 atomic 状态；store hit 不跳过 AXI store，只用于正确更新本地
  数据体。
- hit 后 LSU 用本地 byte RAM 代替 `M_AXI_RDATA`，仍走现有 load extend、
  writeback 和完成/释放协议；没有把宽 load data 送回 Dispatch。
- miss 仍走正常 AXI 读路径。读响应携带的 cache metadata 在无冲突时填充；
  tag/valid shadow 的更新是由 LSU 事件驱动的，不以组合读响应反推。

### 4.3 复位、flush 与一致性边界

valid/tag shadow 和数据体只对 DTCM 内部事务负责。reset 清除有效状态；AMO、
不安全的 split/misaligned 情形及 store 冲突采用保守清除或禁止命中。它没有
外部总线 snoop，也没有为一般 MMIO 提供一致性。任何未来的 D-cache 不得复用
该 L0 的“Dispatch 提前 tag、EXU 保存 data”机制来向前端输出组合数据。

历史功能、CoreMark 和路由数据见 `docs/lsu_hot_cache_design.md`；这些是 L0
本身的历史证据，并不能证明 P6 cache/ping-pong 或当前 profile 已验收。

## 5. 指令 I-cache 与 P6 取指请求边界

`axi_lite_read_cache` 是 read-only、word-addressed、直接映射的 AXI-Lite
interposer。`ENABLE_CACHE=0` generate 分支逐信号直通，故关闭时不改变时序或
协议。开启后每一行保存一个 32-bit word、tag 和 valid；它不是 cache-line
refill、burst cache，也没有替换策略或外部 DMA snoop。

### 5.1 顺序、miss 和一致性

- 一个两项 request queue 吸收 IFU lookahead 和下游反压；请求按接受顺序退休。
- queue 为空时，当前请求可 fall-through 到 tag lookup。无 backpressure 的 hit
  直接产生上游 `RVALID`，不会再增加一拍；若上游 `RREADY=0`，则保存到一项
  response register，使 `RVALID` 和 payload 保持稳定。
- miss 按序下发，并保存 index/tag metadata；`ENABLE_MISS_OVERLAP=0` 时只允许
  一个未完成 miss，开启时最多允许两个。返回的 response 仍按原请求顺序交付。
- `invalidate_i` 在 M1 对 ITCM 的 AW handshake 被接受时置位，清除全部 I-cache
  valid；正在飞行的 miss 被标记为 killed，响应仍依 AXI 顺序交付、但不能回填。
  这样 core 经数据端写 ITCM 的代码修补或 fence 不会看到旧 instruction line。

### 5.2 P6 request-boundary 与已拒绝的两 bank request ring

以下逻辑只在 `p6_request_boundary_d865` 中以
`PIPELINE_STAGES == 6` 选择，尚未作为 P3/P4/P5 的行为变更：

- `REGISTERED_REQUEST_READY=1` 使用 `pc_issue_grant_q`，只公布前一时钟边沿
  已知的 queue 容量。它不借用同周期 hit/miss pop 产生的空间；满 queue 即使
  当拍 pop，`ARREADY` 也在下一拍才恢复。这将 tag/miss/下游 `ARREADY` 的长
  组合锥留在 F1 一侧，而不再直接进入 PC bank 的 D 输入。
- 曾测试的 `USE_REQUEST_RING=1` 以两个固定的 `{ARADDR, ARPROT}` payload bank、1-bit
  `rd_ptr`/`wr_ptr` 与 2-bit count 取代 payload shift queue。pop 仅改变窄的
  ownership pointer/count，不会将 35-bit request 从 q1 拷贝到 q0；push 只写
  `wr_ptr` 指向的空 bank。empty 状态下 push+pop 仍允许 fall-through hit，因而
  不为普通 hit 增加可见周期。
- ring 变体的 no-borrow 规则保证 full queue 不会同拍 push，因此不会覆盖尚未退休的
  head。redirect 类上游撤销只可撤销尚未 handshake 的 AR；已接受 request 仍按
  AXI 顺序退休。

ring 针对的原始关键锥是 `request_q0 -> tag/miss -> request_pop -> q0/q1
clock-enable`，而不是在 cache hit 数据路径额外插入一级流水。但 OOC 表明它暴露
了更慢的 direct-PC→request-bank→tag/miss issue 锥，故当前最佳候选将回退到
request-boundary 的原始 shift queue；本节保留实现细节，防止日后重复该实验。

### 5.3 P6 IFU/BPU payload 预填

P6 候选还有两个必须成对使用的窄接口优化：IFU `ENABLE_RESPONSE_PREFILL` 在
instruction FIFO 有 free bank 时预写 instruction data/address/direct-target；
enhanced BPU `ENABLE_FETCH_META_PREFILL` 同样预写对应 fetch metadata。随后 R
response push 只发布已寄存 bank 的 count/ptr ownership。两者保持原有可见响应
延迟、满 FIFO 不覆盖、redirect/epoch cleanup 语义不变。仅启用 BPU metadata
预填曾恶化 OOC 时序，因此它不是可独立合入的优化。

### 5.4 registered head action（功能通过后拒绝并回退）

为切断当前 dual-prefill 的 `q0 -> tag RAM -> request_hit -> count/CE -> q0`
首簇，已实现并测试过 P6-only 的单槽 F1 `head_action`，状态为 `EMPTY`、
`HIT_RESP`、`MISS_AR`：

- q0/q1 的 pop/shift 只由 F1 槽的 `transfer`/可用性决定，绝不由同周期 tag
  hit/miss 决定；这样可切断 `q0 -> tagRAM -> hit/miss -> q0 CE`。
- F1 捕获已 handshake 的 request 后才作 tag lookup。hit 保持至上游 `RREADY`；
  miss 保持至下游 `ARREADY` 和 miss metadata FIFO 都可接受，再按序投递。
- `invalidate_i` 必须将已捕获的 hit 标为 revalidate/miss，而不能丢弃 request；
  miss response 继续使用既有 response register 和顺序规则。
- 该结构可能增加首个 I-cache hit 一拍，因此只有 directed TB 全部通过、
  CoreMark 仍不低于当前 P6 性能筛选线、且 200 MHz OOC 确实改善时才可保留。

第一版曾在启动卡死（dispatch PC `0x80000024`、IF PC `0x80000028`）。根因不是
IFU 不支持额外 request-side latency：扩展后的 `ifu_axi_master_cov_tb` 在两个 AR
后插入三周期延迟 R stream 仍以 28 pass/0 fail 通过。根因是空 request FIFO 时，
`head_action_transfer` 错把 raw `S_AXI_ARVALID` 当作已接受 request；若
`S_AXI_ARREADY=0`，会捕获一个未 handshake 的 PC。修复为：非空 FIFO 可 transfer，
空 FIFO 则必须以 `request_push`（有效 AR handshake）限定 transfer。

修复后，cache ready/hit-miss/head-action negative handshake-order-invalidate、AXI
pipeline、BPU metadata 共五项 focused TB 及扩展 IFU coverage 均通过；P6 性能
CoreMark 为 351.914414 Iter/s、ticks 284403、`crcfinal=0xe714`。这比 dual-
prefill 基底低约 3.20 分、但仍高于当前 P6 347 分筛选线。D128/200 MHz OOC 得到
WNS -1.834 ns（比基底改善 0.064 ns），但 TNS -1888.523 ns、2953 failing
endpoints，分别比基底恶化 146.419 ns 和 393 个；`u_core` 为 11076 LUT。新首簇
已转为 CLINT `int_state`→Dispatch/HDU wait/bypass→IDU decode-immediate reset/set
控制（6.337 ns，其中 route 5.021 ns、9 级），不再是 I-cache。按“不能只改善
首条路径却恶化 TNS”的筛选规则，该变体不能单独接受为最佳 PPA 基底；仅保留为
I-cache request-side F0→F1 切分的功能证据。top-200 structural dedup 进一步确认拒绝：22 个
cluster（178 paths folded）中，新的 #1 是宽 19-bit 的 CLINT→Dispatch/HDU→IDU
decode-immediate set/reset 簇；它在 dual-prefill 中已存在但从 `mret_pending_q`
出发为 -1.762 ns，head-action 下变为 -1.834 ns。与此同时 action 自身仍产生
30+8+42 folded cache CE clusters（-1.774 ns）及 q0/q1 CE clusters（-1.750 ns）。
因此它既没有共同消除控制簇，又增加 I-cache 拥塞，RTL 已完全回退到
dual-prefill+two-boundaries。IFU outstanding/token RTL 没有改动。这里的 F0→F1
仅指 I-cache request-side 的局部切分，不能算作 P6 的核心主流水级。

### 5.5 P6 真正的 IF→ID elastic response stage（功能通过但 PPA 退化，已拒绝并回退）

审计确认，现行 dual-prefill P6 的“第六级”主要仍来自 I-cache/AXI profile：核心
内部 IFU 已有 address/instruction FIFO 到 `ifu_pipe` 的边界，IDU 已有
decode/operand register，Dispatch→EX 也已有 `dispatch_pipe`；该基底尚未比 P5
多出一条可独立验收的核心主流水寄存边界。为满足 P6 不能只靠 L0/cache 打拍的
要求，曾在 `ifu_axi_master -> ifu_pipe` 之间增加一项仅 P6 启用的 elastic
response stage；以下记录其完整验收和回退原因。

- 单槽保存 instruction、PC、length、prediction target/taken、GHR、JALR/fetch
  metadata 与 epoch；满时通过既有 IFU PC/FIFO backpressure 停止输入。
- 稳态必须维持一拍一条；所有架构 resolved/CLINT redirect 都必须使旧 epoch
  payload 不可见。该 bank 接现有 `CU_FLUSH`，其来源为 ctrl 的 resolved jump 或
  CLINT flush；不能接 IFU 本地 `jump_flag`，后者还包含 early BPU prediction，清空
  response bank 会错误丢掉本应保留的 branch packet。flush 只杀该槽 valid，已经
  接受的 AXI response 不能丢失或重排。该改动不改变 L0 hit/load 的可见延迟。
- 先以 P6 性能配置 CoreMark `>=347.360853`、`crcfinal=0xe714` 筛选，再跑 branch、
  JALR、load/store、CSR、RV32M/div smoke 和 D128/A200T/200 MHz OOC。

这是主 IF→ID 的流水切分，不应误称为 I-cache request/tag/count 临界的直接修复。
dual-prefill 基底的 top-200 中仍有 171 条 I-cache、26 条 CLINT/control、3 条
EXU→WBU 路径；若该候选的 OOC 仍以 I-cache 为主且整体 WNS/TNS 未改善，就应回退。
该 RTL 只在 `p6_request_boundary_d865` 候选 worktree 中短暂编码，未进入主仓库。
其定向 RTL 测试
`verif/tb/ifu_response_pipe_tb.sv` 已由 Verilator 通过：单槽 full hold、release
与同沿 replacement、flush 丢弃旧 packet、flush 后第一条新 packet，且逐字段核对
instruction/PC/length/prediction/direct/JALR/epoch sideband。实现复用现有
`flush_flag`（`CU_FLUSH`）作为架构清空 contract；c-stream 额外接收 local
`jump_flag` 是其半字流 cleanup 的独立需求，不适用于 response bank。`flush_pending`
周期可在 ID 未 ready 时捕获第一条新 response，之后由满槽向上游回压，不能覆盖该
packet。该候选还已通过 `verilator --lint-only --top-module ifu`，并重新运行既有
`ifu_axi_master_cov_tb` 28/28 PASS（fast redirect、同沿 queue push/pop、延迟 R 的
两条 address/epoch token 和两条 payload）；这些仍只是前端定向证据。
另以候选真实目录、P6 性能参数和 `-O0` 跑过整机 `rv32ui-p-add` smoke：TEST_PASS，
end cycle 1484（总 1509）；branch metrics 为 total 19、prediction 1、rollback 1、
false-positive 1、false-negative 1。因此 PC 前进和 prediction/rollback redirect 已
穿过新 bank。随后单 job、限时 O0 CoreMark 得到 350.022401 Iter/s、ticks 285865、
`crcfinal=0xe714`：通过 P6 347.360853 的功能/性能门槛，但比 dual-prefill 基底
355.113636 低 5.091235 分，因此尚不是性能接受结论；完成其余 ISA smoke 前更不能
进入 OOC/PPA 结论。其后 13/13 直接整机 ISA smoke 全部 `TEST_PASS`：beq、bne、
jalr、lw、sw、store→load、load→store、CSR、mul/mulh/mulhsu/mulhu、div；branch
用例同时确认 prediction/rollback 计数。A200T D128/200 MHz OOC 最终为 WNS
-2.299 ns、TNS -2039.531 ns、2660 failing endpoints、`u_core` 11118 LUT（8798
logic/2320 LUTRAM，top LUT 16537）。相对 dual-prefill 基底（-1.898 ns、-1742.104
ns、2560 endpoints、10996 core LUT）分别退化 0.401 ns、297.427 ns、100 endpoints
和 122 LUT。top-200 structural dedup 为 52 条，首簇从 I-cache
`request_q0[6]` 延至新增 response `payload_q[*]/CE`（6.972 ns、67% route，32+31
等宽 endpoint 重复），说明新增 bank 没有截断 I-cache 控制锥，反而扩大 CE 扇出。
该变体 CoreMark 亦低 5.091235，故已完整回退到 dual-prefill+two-boundaries。

### 5.6 P6 同步 BRAM I-cache（协议 TB 通过，CoreMark 未过门槛，吞吐调试中）

当前 P6-only 候选不再把 I-cache 的组合 response 扇到一个额外 bank，而是把
1024-entry I-cache 本身改为 throughput=1 的同步 lookup 主取指级。dual-prefill
基底的 OOC top-200 只有 21 个结构簇，首簇为
`request_q0[6] -> distributed tag RAM -> miss/index/count -> q0/q1/AR/IFU CE`：
WNS -1.898 ns、6.571 ns、66% routing，tag-RAM 地址网 fanout 144。I-cache 本体为
2903 LUT（1751 logic/1152 LUTRAM）、1166 FF、0 BRAM；因此仅在 core 内部加寄存器
不能让这一首簇过时序。

候选只在 `PIPELINE_STAGES==6` 且显式 `P6_SYNC_ICACHE` 参数启用；P3–P5 和默认
配置均保持原实现。data 32×1024 与 tag 约20×1024 分别推断一个同步 RAMB36（预计
总 BRAM36 从约48增至约50），不实例化 FPGA primitive，也不使用任何 KEEP、
DONT_TOUCH、max-fanout 类约束。预期减少约1152 LUTRAM，并将分布式 tag RAM 的
144-fanout 地址锥移出关键路径。

```text
F0 command FIFO head
  -> [edge: synchronous tag/data BRAM read]
F1 lookup_q {addr, prot, index, tag, epoch} + BRAM Q
  -> hit compare / ordered miss AR
F2 existing response skid (only when S_RREADY=0)
```

- `lookup_q` 是 hit/miss/response 的唯一 metadata 来源；不能回读 queue head 或 live
  `S_AXI_ARADDR`。head 只能在 hit 被接受或 miss AR handshake 后释放。
- 连续 warm hit 必须每周期退休一条；只允许 cold-start/redirect 首 hit 多一拍，不能
  退化为每条指令多一拍。现有 head-action 的 351.914414 分是吞吐退化红线；本候选
  优先筛选目标为 CoreMark `>=352` 且 `crcfinal=0xe714`，硬门槛仍为 347.360853。
- miss 期间禁止下一 lookup 以维持 AXI-Lite response 顺序；refill 使用第二写端，
  保留按 AR 顺序的 miss metadata。ITCM write invalidate 当拍强制 lookup miss，
  翻转/清除 generation 并杀死飞行 refill；已对 S-side 断言的 response 可按 AXI
  完成，但不能填入新 generation。
- 首先补齐 cold/continuous hit、`RREADY` backpressure、两 miss、invalidate 与
  lookup/miss-response 同拍、redirect epoch 的 cache TB，再从候选真实目录跑 O0
  CoreMark。通过后才做 A200T D128/200 MHz OOC，检查 RAMB36 推断、WNS/TNS/LUT
  和 top-200 是否不再以 distributed tag/144-fanout 为首簇。

当前实现已经修正 live invalidate 对 lookup/miss-fill 的 poison 优先级，并通过新
独立协议 TB（首 miss、连续 hit、backpressure、连续 miss、invalidate）以及两个
legacy cache TB。候选本地 O0 性能 CoreMark 得到 249.441251 Iter/s、ticks 401144、
`crcfinal=0xe714`，低于 347.360853 硬门槛且远低于 dual-prefill 的
355.113636/281635；因此没有启动 OOC。当前仅在定位 F1 返回和 IFU tracking FIFO
的吞吐耦合，必须先恢复至少 352/e714，再讨论资源或时序收益。计数已确认不是
F1 同边 replacement 或 response skid：100k/200k/300k 周期内的 hit replacement
分别为 59716/123045/184733，接近 hit；但 `addr_fifo_full` 对
`ar_ready_for_req` 的阻断为 35944/70653/106061，`req_id_fifo_full` 为
1066/1784/2827，而 cache `S_ARREADY` 始终可接受。同步 hit 的两拍返回使原本深度2
的 IFU address/epoch token FIFO 在 response 同拍之前满，形成约三分之一的 AR 空洞。

第一轮吞吐修正已将 P6 的 address FIFO、request-epoch token FIFO，以及 enhanced/
legacy BPU 的同一地址 metadata ownership 统一扩为深度4 binary ring；P3–P5 仍为
深度2，response metadata 仍保持原深度2。实现不把 `RVALID` 或 cache hit 组合借位
回 PC。定向 TB 覆盖四个 outstanding token、full+R response 同拍（不借同拍容量）、
fast redirect 的 canonical slot0 选择以及陈旧 response 过滤，均通过。100k-cycle
短计数中 `ar_hs=86661`、`r_hs=86659`、`addr_full=0`、`req_id_full=0`，证明原本约
`35944/100k` 的 address-full 空洞已经消失。

候选本地 O0 CoreMark 仅恢复到 339.969538 Iter/s、ticks 294346、
`crcfinal=0xe714`。它明显优于 depth2 的 249.441251，但仍低于 347.360853 硬门槛和
352 的筛选目标；因此未启动 OOC。随后用同一 `d865866c` 基础、相同 P6 性能参数作
100k-cycle A/B，已定位剩余吞吐损失而不是猜测性改变 PC ready：

| 计数（100k cycles） | dual-prefill distributed I-cache | sync BRAM + IFU/BPU token depth4 |
|---|---:|---:|
| cache `S_AR` handshake / lookup launch | 89743 / 89743 | 86662 / 86661 |
| cache hit / miss issue | 86771 / 2972 | 83597 / 3063 |
| request queue 占用周期 `{0,1,2}` | `{94086,5914,0}` | `{4182,86695,9123}` |
| lookup / response hold | `0 / 0` | `0 / 452` |
| IFU PC stall | 6437 | 10817 |
| IFU `addr_full` / `req_id_full` | `5327 / 5914` | `0 / 0` |
| IFU inst FIFO full / cache AR backpressure | `535 / 0` | `2478 / 9079` |
| architectural redirect count（jump / fast） | `857 / 0` | `862 / 0` |

`AR≈launch` 表明不存在可安全回收的 empty-queue launch 空洞；不应为此引入从 live
PC 到 BRAM 的特殊 bypass。depth4 token ring 已消除旧的 IFU address/epoch full，
但同步 lookup 使 cache 原有两项 request queue 长期处于 count=1/2，registered-ready
规则在 full 时产生 9079 次 AR backpressure；已完成的 response 同时使两项 instruction
FIFO full 增至 2478。

已做 P6-only cache request FIFO depth4 binary-ring A/B（仍只广告寄存空闲容量、没有
same-cycle ready borrowing），并通过 q4、queue-full+lookup-pop 不借贷及既有 C/D
distinct-order 协议 TB；但 O0 CoreMark 进一步降至 337.910899 Iter/s、ticks 295952、
`crcfinal=0xe714`，故拒绝并恢复集成 profile 的 request FIFO depth2。其 100k-cycle
计数为 cache AR 86461、cache q-full 0、response hold 846，IFU `addr_full=7228`、
`req_id_full=9325`、`inst_full=3082`、cache AR backpressure 0。即 q4 没有消除系统性
反压，只把它从 cache 队列转移回固定深度4的 IFU tracking FIFO，并增加 response
停顿。下一轮只对 `response_hold` 归因（`S_RREADY` 低、inst FIFO full、`stall_axi`）
做计数，不能先盲目扩大 buffer；若未来尝试响应缓冲，必须同步扩展 BPU response
metadata 的顺序/epoch 验证，且它仅是 cache-support，不能冒充 P6 必需的主流水切分。
恢复 q2 后的实际候选 cwd 复测保持 339.969538/e714；100k 中 IFU
`rready_low=2478` 且与 `inst_full` 的交集同为2478（与 `stall_axi` 的交集仅1738），
说明每一个低 `RREADY` 都是已完成 response 填满两项 instruction FIFO，而不是 cache
skid 自身在拖住消费者。cache 侧真正的 `response_hold` 只有452；另一方面 cache
q-full/registered-ready 仍有9123 次 AR backpressure。故扩大 response buffer 不能回收
主损失，q4 又已证明只把它移回 IFU tracker 并更差。同步 BRAM cache 暂停在 q2 作为
已拒绝候选；下一方向应是主流水线或取指响应可见延迟的实质性校正，而不是继续堆叠
cache-support buffer。未恢复 `>=352/e714` 前仍禁止 OOC。

## 6. AXI ping-pong 边界

### 6.1 结构

`alkaid_rv_pingpong_stage` 是两个 entry 的 elastic FIFO：数据和 `VALID` 在寄存器
中终止。常规模式允许 full+pop 同拍 replacement；`REGISTERED_READY=1` 时则不
从同拍 pop 借 `READY`，将反向 ready 锥终止在该局部存储边界。其上层
`alkaid_rv_pipeline` 可以串联 0、1 或 2 个该 stage。

- `axi_lite_read_pipeline` 当前只在 AR 正向插入 `STAGES` 个 slice；R 维持直接
  通道，因为片内 RAM/interconnect response 已寄存，且核心 completion token
  是浅且固定的。
- `axi_lite_pipeline` 将 AW、W、AR 正向分为独立的 slice；B、R 也保持独立但
  当前为 `STAGES=0` 直通。因此不会错误地把 AXI-Lite 的 AW/W 合并为同一握手。
- P6 的 M1 实例使用 `REGISTERED_READY=1`，使 full 的 AW/W/AR forward stage
  不从同拍 downstream pop 借 ready，切断 interconnect ready/count 到内部
  DTCM storage fill/write-enable 的反向锥。P3/P4/P5 保持原 replacement-on-pop
  语义。
- `STAGES=0` 是组合直通。P6 使用 `BUS_PIPE_STAGES=1` 作为一个已寄存的外部
  总线 transport segment；它可与 I-cache request-boundary 的局部 request-side
  切分配合，但两者都不是 IF→ID 主流水线切分的替代品。legacy profile 维持零级，
  直到其 IFU/LSU handshake 有单独验证。

### 6.2 时序和性能权衡

一项 slice 增加了请求/响应在必要时排队的周期，同时把 AXI endpoint 的
`VALID`、数据和大部分 backpressure 锥限制在 SoC 边界。它只能处理外部总线
时序，不能取代 Dispatch→EXU→BRU 的主流水线寄存切分。P6 必须分别报告：

1. 无 slice、仅 slice、cache、主流水线切分的增量 CoreMark；
2. 顶层和 `u_core` 的 routed WNS/TNS/WHS；
3. slice queue 满/空、IFU outstanding token、LSU read/write 反压下的协议测试。

## 7. 历史 P6 外置 DTCM cache 实验（未合入、非当前方案）

`p6_timing_stage` 候选将数据 cache 放在 SoC 的 M1 与 data-bus slice 之间，
并在 P6 时令 `core_top` 的内部 L0 selector 为 0。这一布局的意图是避免 L0
tag/data/ready 反馈重新进入核心 Dispatch/LSU 时序锥。

### 7.1 已编码的行为

候选 `axi_lite_dtcm_cache` 具有以下明确语义：

- 仅 `DTCM_BASE_ADDR` 至 DTCM 窗口的 word 可缓存；其它地址完整直通。
- 读是 direct-mapped、single-outstanding miss；hit 在被接受的 AR 后由本地
  response register 在固定一拍返回。`LOOKAHEAD_HIT` 只是一条窄的资格信号，
  不能代替 AXI handshake。
- store 是 write-through。AW 和 W 保持独立；各有小 metadata FIFO，只有两者
  都已下游接受后，才允许对应 B response 向上游完成。
- 完整 word、成功 write 会分配/覆盖 line；部分 write 只在已有 tag match 时
  合并；失败写会使匹配 line 无效。read 与任何未完成 write 互斥，write 与未
  消费 read response 也互斥，因而同址读写有确定顺序。
- reset 清除 valid；payload RAM 不 reset，以保持 RAM 推断。没有 DMA/调试主机
  snoop、没有外部 flush/fence 接口，也不缓存 MMIO。

该候选还把 `external_dcache_lookahead_hit` 接为 P6 DTCM load lookahead 的
资格条件。因此若外置 D-cache 关闭或 miss，不能继续假设直接 DTCM 的固定
一拍 bypass；这是避免把 cache miss 伪装为可旁路 load 的必要条件。

### 7.2 仍未完成的集成和签核

外置 D-cache 文件、SoC 接线和 IP 打包记录只存在历史 P6 worktree。当前主仓库
没有该模块，当前 request-boundary 候选也没有选用它，P5 候选只有参数兼容层。
尚缺少针对该块的独立 AXI directed TB、P6 end-to-end ISA/异常/自修改代码测试、
CoreMark 结果及目标频率 full-route 结果。因此它是“已编码的历史候选”，不是
“当前 P6 cache”或“已验收的 P6 D-cache”。

## 8. 参数和推荐组合

参数均应在候选 worktree 的真实目录传入，且必须固定所有显式值，避免 profile
默认值随分支不同而产生误导。尤其 Vivado 的顶层 geometry 是
`alkaid_soc_top` 的 **SystemVerilog parameter**，不是单纯 Verilog define；OOC
脚本必须经 `synth_design -generic`（或等价 IP parameter）确认最终 elaboration
的 `ICACHE_ENTRIES`/`DCACHE_ENTRIES`，否则“传了 I=512/D=32”可能仍综合旧的
I=1024/D=128 配置。

双 prefill reference（当前最佳 P6 基底）以 `PIPELINE_STAGES=6` 推导默认
`BUS_PIPE_STAGES=1`、`ENABLE_ICACHE=1`、`ENABLE_DCACHE=1`、I=1024、D=128。
其中 D=128 是传入 core 的共享内部 DTCM storage 容量，**不是**本章第 7 节的
外置 `axi_lite_dtcm_cache`。虽然性能筛选明确设 `ENABLE_LSU_HOT_CACHE=0`，
但当前顶层会把 `ENABLE_DCACHE=1` 映射为 core 的内部 L0 enable；因此该参考
配置仍含 shared L0/DTCM 控制锥。真正的无 L0 A/B 必须同时设
`ENABLE_DCACHE=0` 和 `ENABLE_LSU_HOT_CACHE=0`，且会失去当前 `D=128` 这个
内部 storage 语义。
第 5.6 节的 `P6_SYNC_ICACHE` 仅存在于候选 worktree 的调试/筛选 RTL，当前未通过
CoreMark 门槛，不能写入该基底或作为 P6 默认选择。

| 用途 | `PIPELINE_STAGES` | AXI slice/I-cache/D-cache | LSU hot cache | 使用原则 |
|---|---:|---|---|---|
| P3 极小面积 | 3 | `0 / 0 / 0` | 0 | 不引入 cache 或总线寄存状态 |
| P4 平衡 | 4 | `0 / 0 / 0` | 0 | 与 P3 保持同一外部协议 |
| P5 默认 | 5 | `0 / 0 / 0` | 0 | 维持基线默认配置 |
| P5 性能 | 5 | `0 / 0 / 0` | 1，depth 64，ways 1 | 仅使用已验证 L0；其它性能开关单独列出 |
| P6 双 prefill 基底 | 6 | `1 / 1 / 1`，I=1024/D=128 | 0（但 D=1 有效开启 shared L0） | request boundary、双 prefill、M1 registered-ready；D 是共享内部 storage |
| P6 外置 D-cache 历史实验 | 6 | 历史候选的 `1 / 1 / 1` | 0 | 仅用于重新评估外置 DTCM cache，不能与现行结果混用 |

表中的 `slice/I-cache/D-cache` 分别是 `BUS_PIPE_STAGES`、`ENABLE_ICACHE`、
`ENABLE_DCACHE` 的意图。对于 P6，若共享 DTCM storage 或未来外置 D-cache 的
面积/关键路径超过收益，应以测量结果关闭相应 feature；不能简单把内部 L0 打一
拍后仍称作 L0 优化，那会失去 L0 的低延迟目标并重新扩大控制锥。

## 9. 验证清单与验收状态

### 9.1 已有证据

- L0 的设计、历史 ISA/CoreMark/路由记录在
  `docs/lsu_hot_cache_design.md`，但必须以当前 profile 的重新运行结果为准。
- I-cache 和 slice 均含 clear 的 generate bypass 分支；这是 RTL 结构证据，
  不是功能/PPA 验收结果。
- P6 request-boundary 候选已在候选本地通过：
  `axi_lite_read_cache_ready_tb`（request ring、full+pop、ARREADY stall、
  withdrawal）、`axi_lite_read_cache_hit_miss_tb`、
  `axi_lite_pipeline_registered_ready_tb`、`ifu_axi_master_cov_tb`（response
  prefill 连续 push/pop）和 `enhanced_bpu_fetch_meta_prefill_tb`（metadata
  ordering/backpressure/redirect cleanup）。这些是 Icarus directed TB，不替代
  CPU 完整回归或 routed signoff。

### 9.2 P6 当前实验记录（A200T 200 MHz OOC）

下表均为 `xc7a200tfbg484-3`、200 MHz、性能 profile（P6 I=1024/D=128，
Zba/Zbb/Zbs、misaligned、enhanced BPU、TAGE 开启）。除特别标明的“true no-L0”
行外，历史 D128 条目使用 `ENABLE_DCACHE=1`；按当前顶层映射，它们即使
`ENABLE_LSU_HOT_CACHE=0` 也会有效启用 shared L0/DTCM storage。OOC 只用于
筛选，LUT 是 `u_core`，不能替代 full route。

| 变体 | CoreMark / CRC | OOC WNS | TNS | failing endpoints | `u_core` LUT | 结论 |
|---|---|---:|---:|---:|---:|---|
| request-boundary + M1 registered-ready（双边界基底） | 355.113636 / `0xe714` | -2.091 ns | -2041.526 ns | 2660 | 11099 | 相比原 D128 控制锥明显改善，但未过时序 |
| 仅 BPU metadata prefill | 355.113636 / `0xe714` | -2.159 ns | -2181.188 ns | 3324 | 11238 | 拒绝：时序、TNS 均变差 |
| IFU+BPU dual prefill | 355.113636 / `0xe714` | -1.898 ns | -1742.104 ns | 2560 | 10996 | 暂保留；IFU/BPU FIFO WE 簇已从 top path 消失 |
| dual prefill + P6 IF→ID elastic response | 350.022401 / `0xe714`，ticks 285865 | -2.299 ns | -2039.531 ns | 2660 | 11118 | 拒绝并回退：13/13 ISA smoke 通过，但性能、WNS、TNS、endpoint 和面积均退化 |
| P6 同步 BRAM I-cache，depth2 token FIFO | 249.441251 / `0xe714`，ticks 401144 | 未运行 | — | — | — | 协议 TB 通过但未过性能门槛；F1 response 使 depth2 IFU token FIFO 形成约三分之一 AR 空洞 |
| P6 同步 BRAM I-cache，IFU/BPU token ring depth4、cache request queue depth2 | 339.969538 / `0xe714`，ticks 294346 | 未运行 | — | — | — | 4-token/redirect TB 通过；IFU `addr_full`/`req_id_full` 清零；q-full 9123 次，而所有 2478 次低 RREADY 均与 inst FIFO full 重合，故不能以 response skid/buffer 解决 |
| P6 同步 BRAM I-cache，IFU/BPU token ring depth4、cache request queue depth4 | 337.910899 / `0xe714`，ticks 295952 | 未运行 | — | — | — | 拒绝并恢复 q2：cache q-full 清零，却将反压推回 IFU tracker 且增加 response/inst FIFO 停顿 |
| dual prefill + request ring | 355.113636 / `0xe714`，ticks 281635 | -2.162 ns | -1747.591 ns | 2506 | 10996 | 拒绝：虽少 54 endpoints，WNS 退化 0.264 ns，TNS 也变差 |
| dual prefill，I=512/D=128 | 349.084003 / `0xe714`，ticks 286548 | -3.384 ns | -2338.252 ns | 3189 | 11010 | 拒绝：虽仍过 P6 性能筛选线，但 PPA 显著恶化 |
| registered head action（D128） | 351.914414 / `0xe714`，ticks 284403 | -1.834 ns | -1888.523 ns | 2953 | 11076 | 拒绝并回退：WNS +0.064 ns，但 TNS/endpoints 变差，且聚类显示新增 cache CE 拥塞 |
| CLINT next-event 边界（非 cache 对照） | 355.113636 / `0xe714`，ticks 281635 | -2.120 ns | -2057.938 ns | 3218 | 11273 | 拒绝并回退：功能/中断周期对齐通过，但布局与 shared DTCM 控制锥整体恶化 |
| shared L0/DTCM storage 关闭（受控 A/B） | 283.472423 / `0xe714`，ticks 352954 | 未运行 | — | — | — | 拒绝：性能低于 P6 347 分筛选线，不能以直接关闭 L0 换时序 |
| retire-control boundary，true no-L0（`DCACHE=0`、`HOT=0`） | 当前候选未重跑无 L0 CoreMark；历史无 L0 A/B 为 283.472423 / `0xe714` | -2.377 ns | -2298.165 ns | 2458 | 8266 | 有效 L0 的 -4.037 ns 顶层消失，说明关 L0 是正确时序隔离；新首簇转为 I-cache request/tag/meta→IFU FIFO CE，尚未满足性能或时序目标 |

CoreMark 使用候选真实目录执行，筛选阶段可以使用 `VERILATOR_CXX_OPT=-O0`，
但它不是最终提交配置。双 prefill、仅 metadata prefill、request-ring 和 CLINT
边界四项均保持基底的分数、ticks 和 CRC，说明这些边界本身没有给热点取指增加
可见周期；I=512、head-action 与关闭 shared storage 则分别有表中记录的性能损失。
这些结果也不证明其它程序或异常路径已完整验收。dual prefill 的报告目录是
`build/p6_dual_prefill_d128_a200t_200m_ooc/`；被拒绝的 request-ring 报告在候选本地
`build/p6_request_ring_d128_a200t_200m_ooc/`。其新首簇为 direct-PC
`predict_pc_r[3] -> I-cache miss_index/tag clock-enable`（6.835 ns、route
4.503 ns、12 级），说明移除 payload shift 后暴露了更差的 PC→bank→tag/miss
issue 锥。I=512/D=128 的报告在
`build/p6_geom_i512_d128_a200t_200m_ooc/`；其首簇变为 direct-PC→I-cache
tag RAM→`response_valid/request_hit`→fetch-meta/inst-FIFO count CE（8.057 ns、
route 5.621 ns、13 级），故不能以“缩小 I-cache”替代 IF→ID 主取指边界切分。

为验证 cache 之外的高扇出控制锥，曾以 `int_assert_next` 使 P6 的 ctrl、
Dispatch、EXU 各自捕获“本边沿后 raw interrupt assert”的等价事件；外部 IRQ、
同步 trap、MRET、atom/LSU busy 保持及 assert→flush→jump/addr 周期均通过定向
TB，且 CoreMark 不变。但 OOC 退化到 WNS -2.120 ns、TNS -2057.938 ns、3218
endpoints、`u_core` 11273 LUT，首簇变为
`lsu_hot_cache_stale_q -> LSU/HDU -> IDU decode-immediate set`（6.623 ns，route
5.210 ns）。这说明当前 P6 的 `ENABLE_DCACHE` 所复用 shared L0 型 storage 已经
进入关键控制锥；该 CLINT 变体已回退。后续是否关闭该 storage 或改用独立外置
D-cache，必须保持 BPU 选择不变作受控 A/B，不能把 `ENABLE_DCACHE=0` 与 BPU
切换混为一个实验。

随后做了受控的 shared-L0 A/B：候选专用、默认值为 0 的测试开关只令 P6 传给
core/EXU 的 shared L0 enable 为 0；I=1024/D=128、ping-pong、I-cache miss
overlap、legacy+enhanced BPU/TAGE、BPU 尺寸及所有 ISA feature 都保持基线值，
P3–P5 与 P6 默认配置不变。开关为 1 时 CoreMark 仍有正确 CRC，但仅
283.472423 Iter/s（352954 ticks），远低于 347 分门槛，故未浪费时间跑 OOC，
测试 RTL/Tcl 已完全回退。结论是当前 shared DTCM/L0 对性能关键；不能把它
直接关掉，后续必须在不增加该存储层级可见延迟的条件下局部化其控制锥，或用
保持相同可见延迟的独立 D-cache 方案替换它。

### 9.3 合入/签核前必须补齐

1. **AXI 协议测试**：AW-first、W-first、AW/W 分离、B/R 长反压、slice 满时
   同拍 pop/push、read miss 后连续请求、错误 `RRESP/BRESP`，并比较 bypass 与
   enable 两个 generate 分支。
2. **I-cache 一致性测试**：ITCM store 后重新取同一 word、invalidate 与
   未返回 miss 同拍、error response 不填充、reset 后第一取指。
3. **P6 数据路径测试**：共享 DTCM storage 的 hit/miss/refill、full/partial/
   failed store、store→load、load→store、MMIO 直通、lookahead hit/miss
   qualification、reset；若重新启用第 7 节外置 D-cache，再单独覆盖其 AXI
   metadata FIFO。
4. **CPU 端到端测试**：最少执行 RV32 load/store、misaligned、AMO（若开启）、
   `rv32um-p-mul`、异常/中断/redirect；P6 加上 cache 开关矩阵。
   若启用第 5.5 节 response stage，还须覆盖单槽满时 ID hold、同拍 pop+push、
   所有 redirect/flush 与已接受 response 的交错，以及 prediction/JALR/epoch
   sideband 与 instruction/PC 的逐条对齐。
5. **性能和 PPA**：同一软件/参数下记录 CoreMark 分数、ticks、cycle count 和
   `crcfinal=0xe714`，再在目标频率 full route 检查 `u_core` LUT、WNS/TNS/WHS。
   OOC/synth 只能筛选，不能代替 routed acceptance。
6. **发布一致性**：合入 P6 时必须把 RTL、仿真 file list、Vivado IP packaging、
   board project 和该文档的参数默认值同步；否则产生“仿真有 cache、IP 没有
   source”或反向的假阳性。

截至本文快照，P6 cache/ping-pong 尚无满足 A200T 200 MHz、6000 LUT 和
CoreMark 目标的完整 routed 证据；P3/P4/P5 也不应因本文件出现而被视为已启用
外部 cache。
