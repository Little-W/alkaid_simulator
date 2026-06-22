# Bypass And Forwarding Knowledge Base

本文记录当前 Alkaid core 中 RAW relay、旁路和前递的边界。后续优化数据相关性时，应先判断路径属于哪一类，避免把 EXU 内部直连旁路和送回 dispatch 的前递混用。

## 术语边界

- RAW relay:
  - 统一讨论“提前解除 RAW、允许消费者发射/执行”的数据或控制传递时使用这个总称。
  - 它包含 `dispatch forwarding` 和 `EXU-local bypass` 两类。BJP/MEM 这类消费者可能同时使用地址 forwarding 和比较/store-data bypass，因此统计表和文档应先归入 RAW relay，再说明子类。
  - RAW relay 的性能语义是“生产者结果已可用时，消费者不应额外等待写回”。ALU->ALU RAW 是基准场景，相关 ALU consumer 不应产生 qstall 气泡。

- 旁路 bypass:
  - 数据在 EXU 内部功能单元之间直接连接，不回到 dispatch，也不经过 GPR 读口。
  - 典型形式是某个 FU 的结果寄存器或等价保持结构接到另一个 FU 的操作数 mux。当前面积优先 RTL 已删除多 entry `alu_result_bypass_bank`，只保留 ALU `last_result_reg` 和受限 LSU load-next relay。
  - 旁路和前递在“解除 RAW 后允许消费者发射”的表现延时上应保持一致；二者的差异是数据通路和 mux 位置，而不是一个天然比另一个晚一拍。
  - 控制/tag 可以从 dispatch/scoreboard 侧产生并随流水传递，但它只能表达“消费者操作数可能匹配某个 EXU-local 结果”。真正的数据选择必须在 EXU 内部由 `valid + commit_id + rd` 再次命中确认。
  - 控制信号通常命名为 `*_pass_op*` 或 `*_result_pass_op*`，语义是“该 FU 的某个操作数使用 EXU 内部旁路数据”。不要只靠寄存器号选择旁路数据。
  - 旁路的核心价值不仅是缩短一拍 RAW，也是在 WBU 写回端口或 FIFO 仲裁冲突时，把“结果已经可被后继消费”和“结果已经写回架构寄存器”解耦。
  - 对同一个 RAW 消费点，bypass 和 forwarding 通常应二选一。若 forwarding 已经把同一份数据送到 dispatch 并随指令进入 EXU，再额外增加 EXU mux 选择同一结果，只是重复数据路径，不应作为默认设计保留。

- 前递 forwarding:
  - 数据从 EXU 组合结果、LSU/CSR/MUL 完成端或 WBU commit 端送回 dispatch 或等待队列，用于提前解除 RAW，或在发射前替换 rs1/rs2 操作数。
  - 典型信号是 `exu_alu_forward_*`、`exu_lsu_forward_*`、`exu_csr_forward_*`、`commit_reg_*`。
  - ALU direct forwarding 数据应直接来自 EXU ALU 完成端，服务于必须在 dispatch 阶段解决的消费者。若为了时序使用 `forward_hold` 等保持结构，它仍属于 forwarding，不属于 EXU-local bypass。
  - `shared_addr_sum` 的 rs1 数据选择属于 dispatch forwarding/提前求址；它服务 MEM 地址和 BJP 目标地址，不能等到 EXU 内部再由 bypass 修正。
  - `forward_hold` 是 dispatch 内对已完成但尚未 commit 的 ALU/MUL 结果做保持，用于补上“完成脉冲已过、WBU commit 未到”的窗口；它是 forwarding 的保持结构，不是 bypass。
  - 这种路径会影响 dispatch 的发射、等待队列填数和 HDU 记分牌释放，但不是 EXU 内部旁路。
  - 如果只把数据送回 dispatch 再随下一条指令送入 EXU，本质仍是前递；它可能恢复性能，但也可能拉长 dispatch 组合路径。
  - 当前先不对 dispatch 内的前递/旁路输入控制打一拍；若后续 Vivado 显示时序问题，再只对 forward 控制做定向延迟，bypass 控制仍要求收到可旁路信息即可放行。

- 写回 writeback:
  - WBU 仲裁后写 GPR/CSR，并产生 `commit_valid_o/commit_id_o` 来释放 HDU 记分牌。
  - 当前 GPR 不再做 WBU 写口到读口的组合前递，读口只读寄存器阵列。

## 当前数据路径概览

```
IDU/GPR -> dispatch -> dispatch_pipe -> EXU FU -> WBU -> GPR
                       ^                 |
                       |                 |
       forwarding -----+                 +---- EXU-local bypass
```

- dispatch 前递路径服务于“发射前得到正确操作数”。
- EXU 内部旁路服务于“已经进 EXU 的指令，在 EXU 内部选择来自其他 FU 的新鲜结果”。
- WBU/GPR 写回是最终架构状态更新，不应再承担短路径 RAW 解除。

### shared_addr_sum 边界

- `dispatch.sv` 的 `issue_shared_addr_sum` 是共享前置加法器:
  - JAL/branch 使用 `PC + imm`。
  - JALR/MEM 使用 `rs1 + imm`，其中 rs1 可来自 commit、ALU direct forwarding、LSU direct forwarding 或 `forward_hold`。
- 这个结构的本意是复用 MEM/BJP 地址加法并降低 EXU 内 AGU/BRU 路径压力。AGU 当前只消费已寄存的 `mem_addr_i`，再生成访存类型、mask、store data 和 misalignment。
- 因为地址在 dispatch/pipe 进入 EXU 前已经确定，地址 RAW 必须通过 dispatch forwarding 解决。EXU-local bypass 只能覆盖已经进入 EXU 的比较或 store-data 操作数。
- 因此 BJP/MEM 的统计口径不要写成“纯 bypass consumer”: 条件分支比较可吃 LSU->BRU EXU-local bypass，JALR/MEM 地址吃 dispatch forwarding，store data 可吃 ALU result-register bypass。统一称 RAW relay，再分解子路径。

## EXU 内部旁路现状

### ALU/LSU 旁路源

- ALU/LSU/MUL 结果通过 EXU 内部 two-bank bypass 寄存器提供给下一拍到达 EXU 的 consumer。
- ALU/LSU bypass consumer 的发射时刻是生产者写入 bank 的同一拍；dispatch/HDU 只传递 hit 与 bank id，不使用 LSU AR 握手或 `load_bypass_next` 预唤醒。release valid 必须与对应 bank write enable 同义，不能用未被 WBU 接收的组合结果提前放行。
- ALU 是固定延时特例: HDU 在 ALU 分配时预登记即将写入的 bank，使相邻 ALU RAW consumer 可在生产者写 bank 的同一拍发射。当前 ALU bank write enable 为 `exu_alu_reg_we_o`；若 WBU backpressure 同拍发生，`alu_stall` 会冻结 dispatch_pipe，bank 中结果保持可被下一拍 EXU consumer 使用，因此 release 不再额外等待 `wbu_alu_ready_o`。
- `exu.sv` 在操作数级按 dispatch_pipe 传下来的 bypass 类型和 bank id 选择 ALU/LSU/MUL bank 数据。

### EXU 内部旁路消费者

- ALU:
  - `alu_pass_op1_i ? alu_result_bypass_op1_i : alu_op1_i`
  - `alu_pass_op2_i ? alu_result_bypass_op2_i : alu_op2_i`
  - 用于普通 ALU consumer。ALU 相关依赖取 ALU `last_result_reg`，load-next 依赖取 LSU 返回数据。

- BRU:
  - BRU 不再接入多 entry ALU bypass bank。
  - 条件分支比较的 ALU 相关 operand 依赖 dispatch 侧 direct forwarding/forward_hold 后随 pipe 进入 BRU。
  - 条件分支比较的 load 相关 operand 可使用受限的 LSU->BRU next-cycle EXU-local bypass，前提是同步 RAM 的 load 响应会在消费者进入 BRU 的周期可用。
  - JALR 目标地址由 dispatch `shared_addr_sum` 生成，不能使用 EXU-local bypass 修正；其 rs1 地址 operand 可使用 ALU/LSU direct forwarding 或 `forward_hold`。

- CSR:
  - 当前 RTL 将 `csr_pass_op_i` 置零，CSR 不接入 ALU bypass bank。

- MUL:
  - 当前 RTL 保留 `mul_pass_op1_i/mul_pass_op2_i`，MUL operand 可消费 ALU `last_result_reg`。
  - ALU->MUL RAW 同时可由 dispatch direct forwarding/forward_hold 覆盖较晚窗口；该 pass 只服务相邻热点，不表示 MUL 结果旁路。
  - 当前没有 MUL 结果到 MUL/ALU/BRU 的 EXU-local bypass。

- DIV:
  - 当前 RTL 将 `div_pass_op1_i/div_pass_op2_i` 置零，DIV 不接入 ALU bypass bank。

- MEM/AGU:
  - `mem_pass_op2_i ? alu_result_bypass_op2_i : rs2_rdata_i`
  - 仅用于 store data。load/store 地址不能靠 EXU-local bypass 修正；地址相关必须在 dispatch/pipe operand 阶段通过 forwarding 解决。
  - MEM 地址来自 dispatch `shared_addr_sum` 并随 pipe 进入 AGU；不要把地址重新搬回 AGU 内组合计算。

### 重要限制

- `dispatch_pipe.sv` 当前只随指令寄存并传递 6 bit pass 控制: `alu_pass_op*`、`mul_pass_op*`、`mem_pass_op*`。DIV/CSR pass 输出在 pipe 末端常量置零。
- `dispatch_pipe.sv` 的 FU request/op 控制不再单独打一组寄存器，而是由流水后的 `dec_info_bus` 重新派生，减少控制位面积和输入扇出。
- 因此 EXU 内部旁路接口仍在主路径上可用，但当前只保留 ALU `last_result_reg` 到 ALU/MUL/MEM-store-data，以及 LSU load result 到 ALU/条件 BRU compare/store-data 的受限 next-cycle relay。DIV/CSR 的端口为兼容接口或历史接口，当前不作为有效消费者。
- 如果要新增真正的 MUL 旁路，应优先在 `exu_mul` 内部或 EXU 内部 FU 互连中完成，而不是只新增 `exu_mul_forward_*` 回 dispatch。

## Dispatch 前递机制

### 当前前递输入

`core_top.sv` 将以下执行结果送回 `dispatch.sv`:

- ALU:
  - `exu_alu_forward_valid_i`
  - `exu_alu_forward_rd_i`
  - `exu_alu_forward_data_i`
  - `exu_alu_forward_commit_id_i`

- LSU:
  - `exu_lsu_forward_valid_i`
  - `exu_lsu_wait_forward_valid_i`
  - `exu_lsu_forward_rd_i`
  - `exu_lsu_forward_data_i`
  - `exu_lsu_forward_commit_id_i`

- CSR:
  - `exu_csr_forward_valid_i`
  - `exu_csr_forward_rd_i`
  - `exu_csr_forward_data_i`
  - `exu_csr_forward_commit_id_i`

- MUL:
  - `exu_mul_forward_valid_i`
  - `exu_mul_forward_rd_i`
  - `exu_mul_forward_data_i`
  - `exu_mul_forward_commit_id_i`

- WBU commit:
  - `commit_valid_i`
  - `commit_id_i`
  - `commit_reg_we_i`
  - `commit_reg_waddr_i`
  - `commit_reg_wdata_i`

当前已有 MUL 结果回 dispatch 的前递输入。注意这仍然是 forwarding，不是 EXU 内部 bypass。

### EXU -> dispatch 前递路径总览

当前设计中，真正从 EXU 侧回到 dispatch 的前递路径如下:

- ALU 完成端:
  - 源: `exu_alu_reg_we_o/exu_alu_reg_waddr_o/exu_alu_reg_wdata_o/exu_alu_commit_id_o`。
  - dispatch 输入: `exu_alu_forward_valid_i` 与 `exu_alu_forward_fast_valid_i` 当前都来自 ALU 写回有效。
  - 当前指令消费者: MEM 地址 rs1、JALR 地址 rs1、条件分支比较 operand、MUL operand。
  - wait-slot 消费者: 非地址生成类等待项可由 ALU 完成端唤醒/填数。
  - 保持结构: `forward_hold` 会保存 ALU 结果，覆盖完成脉冲到 WBU commit 之间的窗口。

- LSU load 完成端:
  - 源: `exu_lsu.sv` 的读响应 FIFO 头项与 `M_AXI_DMEM_RVALID` 命中。
  - dispatch 输入: `exu_lsu_forward_valid_i/exu_lsu_wait_forward_valid_i/exu_lsu_forward_*`。
  - 重要约束: LSU 不再接受 D-MEM read response。TCM 使用同步读 RAM，响应只能来自已记录读请求的后续返回；`FAST_RVALID` 端口链已删除。
  - 当前指令消费者: rs1/rs2 数据 operand，条件分支比较数据，以及在结果已到达 dispatch 时的 JALR/MEM 地址 rs1。load/store 地址不能靠 EXU-local bypass 修正。
  - wait-slot 消费者: 非地址生成类等待项可由 LSU load 完成端唤醒/填数。
  - 保持结构: LSU 不写入 `forward_hold`；错过完成脉冲后依赖 WBU commit。

- MUL 完成端:
  - 源: `exu_mul_reg_we_o/exu_mul_reg_waddr_o/exu_mul_reg_wdata_o/exu_mul_commit_id_o`。
  - dispatch 输入: `exu_mul_forward_valid_i/exu_mul_forward_*`。
  - 当前指令消费者: 不做同周期 direct forward。
  - wait-slot 消费者: 当前不直接由 MUL 完成端唤醒。
  - 保持结构: `forward_hold` 保存 MUL 结果，供后续当前指令使用，覆盖 MUL 完成到 WBU commit 的短窗口。

- CSR 完成端:
  - 源: `exu_csr_forward_*`。
  - dispatch 输入仍保留，HDU 也接收 CSR result bypass id。
  - 当前指令消费者: 当前没有 direct-forward 命中路径。
  - wait-slot 消费者: 当前不直接由 CSR 完成端唤醒。
  - 保持结构: CSR 不写入 `forward_hold`；依赖 WBU commit。

- WBU commit:
  - 源: `commit_valid_i/commit_id_i/commit_reg_we_i/commit_reg_waddr_i/commit_reg_wdata_i`。
  - 当前指令和 wait-slot 都可使用 commit 数据解除 RAW。
  - 这属于写回后前递，不是 EXU-local bypass。

### 当前指令的前递选择

`dispatch.sv` 对当前指令做几类匹配:

- `current_mem_addr_alu_forward`: MEM 地址使用 ALU direct forwarding。该路径不能由 EXU-local bypass 替代。
- `current_bjp_addr_alu_forward`: JALR 地址使用 ALU direct forwarding。它与 MEM 地址共用 dispatch `shared_addr_sum`，语义属于 forwarding，不属于 bypass。
- `current_bjp_cmp_alu_forward_op*`: 条件分支比较使用 ALU direct forwarding 后随 pipe 进入 BRU。
- `current_mul_alu_forward_op*`: MUL 操作数使用 ALU direct forwarding 后随 pipe 进入 MUL。
- `current_lsu_forward_op*`: 使用 LSU load 完成结果。
- `current_csr_forward_op*`: 使用 CSR 写回结果。
- `current_rs*_commit_forward`: 使用 WBU commit 结果。
- `current_rs*_alu_direct`: 用于必须在 dispatch 阶段拿到 ALU 结果的消费者，例如 MEM 地址、JALR 地址、条件分支比较、MUL operand。普通 ALU consumer 走 `alu_pass_op*` EXU-local bypass。
- `current_rs*_mul_direct`: 当前置零，MUL 完成结果通过 `forward_hold` 或 WBU commit 覆盖短窗口。

如果 RAW 依赖尚未 ready，当前指令会进入 wait slot，并记录:

- `wait_rs1_ready/wait_rs2_ready`
- `wait_rs1_dep_id/wait_rs2_dep_id`
- `wait_rs1_rdata/wait_rs2_rdata`

等待队列之后可以被 ALU/LSU/CSR/WBU commit 结果填数。

### 前递缓存

`dispatch.sv` 中已恢复更明确的 `forward_hold` 结构:

- 深度为 3，按 commit id 保存 `valid/rd/data`。
- 写入来源为 ALU/MUL 完成端，若同周期已经 commit 则不保持。LSU 继续走 direct forwarding，不写入 `forward_hold`；CSR 当前无保持命中，不保留写入路径。
- flush/int 清空，WBU commit 对应 id 时清除。
- 当前指令和 wait slot 都可查询该保持结构来替换操作数或唤醒 RAW。

语义边界:

- `forward_hold` 不改变 ALU direct forwarding 的要求。MEM 地址、JALR 地址、条件分支比较和 MUL operand 仍依赖 dispatch 侧快速前递。
- `forward_hold` 不是 EXU-local bypass；普通 ALU 和 MEM-store-data 消费 ALU 结果时，优先通过 EXU 内部 ALU result-register bypass 覆盖。
- 如果 Vivado 显示 dispatch 侧时序超限，优先拆分 ALU direct forward 与 `forward_hold`/wait-slot 唤醒路径，而不是把二者重新混成同一套控制。

## HDU 记分牌机制

### 分配与释放

- dispatch 发射有写回的指令时，HDU 分配一个 commit id。
- `fifo_valid/fifo_rd_addr/fifo_exu_type` 记录未完成写回目的寄存器和执行类型。
- WBU 输出 `commit_valid_i/commit_id_i` 后，HDU 清除对应槽位。
- `flush_pop_i` 会回滚上一条 push。

### RAW 检测

- `rs*_match0/1` 在两个 scoreboard slot 中查找源寄存器依赖。
- `rs*_latest_id` 选择最新相关生产者。
- `raw_hazard_o` 反映是否存在 RAW 依赖。

### 当前旁路控制输出

HDU 输出:

- `alu_pass_op1_o/alu_pass_op2_o`
- `mul_pass_op1_o/mul_pass_op2_o`
- `div_pass_op1_o/div_pass_op2_o`
- `csr_pass_op1_o`
- `bjp_pass_op1_o/bjp_pass_op2_o`
- `mem_pass_op2_o`

这些输出目前只表示“消费者可使用 ALU 结果寄存器旁路数据”。其核心条件是:

- RAW 命中 scoreboard。
- `alu_raw_valid` 中记录的生产者 id 匹配。
- 当前消费者类型允许使用 `is_alu_bypass_inst`。

当前最终 RTL 中:

- `alu_pass_op1/2` 被消费，用于 ALU。
- `mul_pass_op1/2` 被消费，用于 MUL operand 的相邻 ALU last-result pass；它不表示 MUL 结果前递。
- `mem_pass_op2` 被消费，用于 store data。
- `bjp_pass_op1/2` 不再表示 ALU bypass-bank 到 BRU；条件分支的 ALU 相关比较数据走 dispatch direct forwarding，load 相关比较数据可走 LSU->BRU next-cycle relay。
- `div_pass_op1/2`、`csr_pass_op1` 置零，不再作为有效消费者。

这套控制没有覆盖 MUL 结果生产者。换句话说，`mul_pass_op*` 不能表示“MUL 结果旁路给下一条”。

JALR 和 MEM 地址是例外: 它们依赖 dispatch 内的 `shared_addr_sum`，不能等到 EXU 内部再用 bypass 修正地址。因此这类 rs1 相关必须走 forwarding，而不是 EXU-local bypass。当前 MEM 地址和 JALR 地址都保留 ALU direct forwarding，并可使用 commit/LSU direct/forward_hold 已可见数据。如果后续时序不过，应优先只切 forward 控制/数据路径，而不是把它误并入 EXU-local bypass。

### 2026-06-20 Forward/Bypass 拆分基线

- 修改内容: 撤回 `dispatch.sv` 的 `result_forward_*` 前递缓存；MEM 地址、JALR 地址使用同周期 ALU direct forwarding；ALU/BRU 比较、MUL/DIV/CSR、MEM store data 使用 ALU result-register bypass 控制。
- CoreMark 结果: `Iterations/Sec 327.705536`、`cycles 366088`、`IPC 0.8730`，CRC `0xe714` 正确。
- 相比 forward-cache 基线 `329.085930 / 364559 cycles`，RAW 等待从 `3840` 增至 `6589`，`issue_wait` 从 `2055` 增至 `3879`。
- 结论: 时序语义更清晰，但撤回前递缓存暴露出未被旁路覆盖的 RAW 窗口。后续性能恢复应优先补真正的 result-register bypass 或 wait-slot 唤醒，而不是恢复混用控制的前递缓存。

### 2026-06-20 历史闭合候选: forward_hold + ALU bypass + 小型分支预测

- 该候选恢复 `forward_hold`，但保留严格命名: `forward_hold` 属于 forwarding 保持结构，EXU 内部 `*_pass_op*` 才是 bypass 控制。
- 闭合候选: `32-entry agree BHT + 16-entry loop predictor + FORWARD_HOLD_DEPTH=2 + ALU_BYPASS_DEPTH=3`。
- CoreMark 结果: `Iterations/Sec 329.919763`、`cycles 362981`、`IPC 0.8807`，CRC `0xe714` 正确，超过前一可用基线 `329.085930`。
- Dhrystone `DHRY_ITERS=2000` 结果: `DHRYSTONE_METRIC RUNS=2000 CYCLES=656113 DPS=304825`，整体程序 cycles `735412`，branch rollback `179`。
- Vivado 实现结果: post-route phys-opt WNS `+0.024ns`、TNS `0.000ns`、WHS `+0.054ns`、core LUT `4999 / 5000`。
- BHT 当前默认选择 `32-entry`，不是靠扩大 BHT 逼近分数；更大的 BHT 只保留为受控探针，必须同时证明面积、时序和通用性。
- CoreMark 当前 RAW relay 消费者统计:
  - `RAW_RELAY_CONSUMER_METRIC: alu=28149 bjp=0 mul=0 div=0 csr=0 mem_store=3923`
  - 这证明当前有效消费者只剩 ALU 和 MEM store-data；BRU/MUL/DIV/CSR 没有保留 mux/control 的收益依据。
- `FORWARD_HOLD_METRIC: rs1=1066 rs2=1773 alu=1046 mul=1793 load=0 csr=0 other=0`。CoreMark 中 load/CSR 保持未命中，因此当前不让 LSU/CSR 写入 `forward_hold`。
- 被拒绝的关键探针:
  - `ALU_BYPASS_DEPTH=2` 降到 `326.882845`，拒绝。
  - `FORWARD_HOLD_DEPTH=1` 降到 `328.256302`，拒绝；`FORWARD_HOLD_DEPTH=3` 为 `329.363406`，弱于当前 depth2。
  - 关闭 MEM store-data bypass 降到 `326.336675`，拒绝。
  - 移除 MUL/branch compare 的 current-cycle ALU forwarding 降到 `322.563996`，拒绝。

### 2026-06-20 当前同步 RAM 恢复基线

- 修改内容: TCM RAM 固定为同步读；`pdram_axi_controller.sv` 删除 read-through fast path；`axi_interconnect.sv` 删除 IMEM/DMEM same-cycle response select；IFU/LSU 均只消费已记录请求的后续响应。
- 同步 RAM 修复过程中曾错误收窄 IFU/LSU outstanding；该做法会把真实 1-cycle RAM 延迟放大成前端/访存吞吐退化，禁止再出现。
- 当前恢复点: `32-entry agree BHT + 16-entry loop predictor + FORWARD_HOLD_DEPTH=3 + ALU_BYPASS_DEPTH=3`，IFU/LSU outstanding 保持 4-entry，MEM/JALR/branch 地址回到 dispatch `shared_addr_sum`，store barrier 不再因 older LOAD/DIV 写回 scoreboard 阻塞。
- 当前 CoreMark 结果: `Iterations/Sec 295.928030`、program cycles `407708`、IPC `0.7837`，CRC `0xe714` 正确。该点恢复到顺序发射静态分支预测基线附近，低于历史高性能候选 `329.085930`，但高于当前面积优先阶段的 `290` 性能底线。
- 当前关键统计: `ALU_RAW_METRIC to_alu_qstall=0`，说明 ALU->ALU RAW 已由 EXU-local bypass 覆盖；`LOAD_RAW_QSTALL mem=295` 和 `qstall_raw div/mul/load` 仍是下一步优化对象。
- 早期 32-entry BHT + 同步 RAM 全面收紧低点: `Iterations/Sec 175.011200`、program cycles `671186`、IPC `0.4760`，CRC `0xe714` 正确。该点是错误 outstanding/relay 处理的反例，不是当前基线。
- 删除 LSU fast response 但尚未全面同步 RAM 前的 CoreMark 结果: `Iterations/Sec 298.871461`、program cycles `397323`、IPC `0.8048`，CRC `0xe714` 正确。
- 主要性能变化: `DISPATCH_WAIT_METRIC dep_load=11397`、`DISPATCH_QSTALL_METRIC raw=18474`、`FORWARD_HOLD_METRIC lsu_direct_rs1=22115 lsu_direct_rs2=838`，说明 load-use 窗口现在是真实的一拍以上等待，后续优化不能再假设 TCM 同周期返回。

### 2026-06-20 面积优先 RAW relay 候选

- 修改内容: 删除多 entry ALU bypass bank，保留 ALU `last_result_reg`；新增 LSU load-next relay，只允许 ALU、条件 BRU compare 和 store-data 这几类热点 consumer 提前发射。
- 同时将 `COMMIT_ID_WIDTH` 收敛为 2 bit，WBU FIFO 收敛为 `MUL=1`、`ALU=2`；DIV/CSR 不再实例化写回 FIFO。
- CoreMark 结果: `Iterations/Sec 295.704012`、program cycles `408127`、IPC `0.7829`，CRC `0xe714` 正确，高于当前 `290` 底线。
- ISA smoke: `rv32ui-p-lw/sw/st_ld/ld_st/beq/jalr/add`、`rv32um-p-mul/div`、`rv32mi-p-csr` 全部 PASS。
- 关键边界: 不恢复 MEM/JALR 地址 load-next，不恢复 LSU 写入 `forward_hold`，不恢复 WBU->GPR 组合前递。

### 2026-06-20 当前 290 面积控制候选

- checkpoint: `990badb` 将 `dispatch_pipe` 的 FU request/op 控制改为由流水后的 `dec_info_bus` 重新派生；`cf3d916` 裁剪 DIV/CSR EXU-local pass；`8f06753` 使用 `32-entry agree BHT + 2-entry loop predictor` 达到 290 分底线。
- 当前 pass bundle: `alu_pass_op*`、`mul_pass_op*`、`mem_pass_op*` 随 pipe 传递；`div_pass_op*` 和 `csr_pass_op1` 在 HDU/dispatch_pipe/EXU 侧常量为 0，供综合删除。
- 当前 CoreMark: `Iterations/Sec 291.293810`、program cycles `413911`、IPC `0.7722`、CRC `0xe714`。`Errors detected` 仍来自单次 CoreMark 时间不足 10 秒，不是 CRC 错误。
- `make test_all DUMPWAVE=0` 返回成功；历史已知项仍为 `rv32ui-p-ma_data`、`rv32mi-p-breakpoint`、`rv32mi-p-illegal`、`rv32mi-p-instret_overflow`、`rv32mi-p-shamt` 失败，`rv32mi-p-ma_fetch` 未完成。
- 该候选还未写入 Vivado 面积结论；下一步必须用真实 alioth_soc OOC/wrapper synthesis 报告 CORE hierarchy LUT。

## WBU 与 GPR

### WBU

- WBU 对 LSU、MUL、DIV、CSR、ALU 结果做仲裁。
- LSU 最高优先级。
- 当前只有 MUL/ALU 写回 FIFO，普通输入和 FIFO 输出共同参与仲裁；DIV/CSR 不再实例化写回 FIFO。
- WBU 输出一级寄存器后的:
  - `reg_wdata_o/reg_we_o/reg_waddr_o`
  - `commit_valid_o/commit_id_o`
- 当前 WBU 只有一个 GPR 写回出口，仲裁优先级大致为:
  - LSU 始终最高优先。
  - 已有 FIFO 输出优先于普通输入。
  - 普通同周期输入里 ALU 优先于 MUL/DIV/CSR。
  - MUL/ALU 可在冲突时进入各自 FIFO，但 DIV/CSR 只有在当前仲裁可接收时 ready。
- 这类冲突会造成“结果已经在 EXU 端生成，但架构写回和 commit 尚未发生”的窗口。CoreMark 统计中曾观察到大量 `mul_alu_conflict`、`mul_lsu_conflict` 和 `mul_fifo` 事件，说明 MUL 性能不能只看乘法器本身延迟，也要看写回仲裁后的可消费时间。
- 当前 FIFO 深度为 `MUL=1, ALU=2, DIV=0, CSR=0`。WBU 通过 slot-level latest filtering 避免恢复全寄存器 latest map，同时允许 HDU 关闭 WAW stall。

### GPR

- GPR 使用两个 distributed RAM 副本支持双读口。
- 写口来自 WBU。
- 当前读口不做 WBU 写口组合前递:
  - `rdata1_o = regs_rp1[raddr1_i]`
  - `rdata2_o = regs_rp2[raddr2_i]`

这意味着写回可见性依赖 WBU commit 和 dispatch/HDU 时序约束，不能指望 GPR 自己修正同周期读写 RAW。

## WBU 冲突下的旁路意义

WBU 写回冲突的直接症状是:

- FU 已经产出结果，但单写口当周期被 LSU、ALU 或已有 FIFO 占用。
- 结果被推入 WBU FIFO，`commit_valid_o` 和 GPR 写回延后。
- 如果后继相关指令只依赖 WBU commit 或 dispatch 从 WBU/GPR 取数，就会产生额外等待。

EXU 内部旁路可以把这个等待拆开:

- 数据路径留在 EXU 内部，例如 `mul_result_bypass_data` 从 `exu_mul` 或 EXU 顶层的小保持寄存器送到 ALU/BRU/CSR/MUL/DIV/AGU 操作数 mux。
- 控制路径可以只向 dispatch/HDU 暴露“某 commit id 的结果已经可旁路消费”，用于允许相关指令发射；大数据不必绕回 dispatch。
- 若控制/tag 从 dispatch 传到 EXU，EXU 仍必须再次比较 `valid + commit_id + rd`。这条比较是旁路正确性的最后防线，尤其用于 WAW、flush 和 interrupt 场景。
- WBU 继续负责最终 commit、GPR 写回和异常/flush 后的架构状态，不再承担短 RAW 的性能路径。

因此，“解决 WBU 写回冲突”的优先方向不是恢复 WBU 到 GPR 读口的组合前递，而是建立可验证的 EXU 本地结果旁路:

- 旁路源需要在 WBU FIFO 延迟期间保持稳定，不能只依赖一拍 `mul_reg_wdata_o` 脉冲。
- 旁路条目必须带 `commit_id`、`rd`、`valid`，并能被 flush/int_assert 清除。
- 若存在 WAW，消费者必须匹配最新生产者 commit id，不能按寄存器号误用旧结果。
- dispatch 可以用轻量 ready/tag 信号解除等待，但真正的数据 mux 应留在 EXU 内部。
- 对 MUL 来说，这比“把 `exu_mul_forward_data_i` 拉回 dispatch 再送入 EXU”更符合旁路定义，也更有机会避开 WBU 仲裁和 dispatch 数据 mux 的长路径。
- 消费者覆盖范围必须以统计数据决定。新增旁路时可先覆盖 ALU/BRU/MUL/DIV/CSR/AGU 等主要消费者，但必须记录每类 hit 和总性能；长期没有 hit、没有性能收益或明显恶化时序/面积的消费者应删除。

## 对 MUL 优化的结论

- 如果目标是“前递”，已有 `exu_mul_forward_*` 到 dispatch，可让等待队列和当前指令在 MUL 完成时提前拿到数据。
- 如果目标是“旁路”，路径应留在 EXU 内部，例如:
  - `mul_result_bypass` 在 `exu_mul` 内部或 EXU 顶层保留最近完成且尚可能被消费的 MUL 结果。
  - 对连续 MUL 或 MUL 后进入 EXU 内部其他 FU 的操作数，在 EXU 内部 mux 中选择该结果。
  - 控制信号不应只从 dispatch 的 forward 数据网络获得，而要能表达“生产者是 MUL，消费者在 EXU 内部取数”；如果来自 dispatch，也必须携带/对应 `commit_id` 和 `rd`，并在 EXU 端重新命中检查。
- 当前代码中 `mul_pass_op*` 已被占用为“当前 MUL 消费 ALU 类结果”的语义，不适合直接改名为 MUL 结果旁路；建议新增更明确的信号名，例如 `mul_result_pass_op1/2` 或 `exu_mul_bypass_hit_op1/2`。
- 对 CoreMark 性能最敏感的是低位 `MUL/MULW` 从 ALU 单周期移到 `mul.sv` 后增加的生产者延迟。仅做 EXU 内部旁路可能改善连续进入 EXU 的相关 MUL/BRU/ALU 场景，但如果消费者还没发射，仍需要 dispatch 前递或等待队列填数来恢复 IPC。
- 若瓶颈来自 WBU 冲突，MUL 结果旁路应优先覆盖“结果已完成但仍在等待 WBU/FIFO commit”的窗口；这要求旁路源有保持能力，而不是只接当前周期的 MUL 输出线。

### 2026-06-20 MUL 结果旁路探针结论

- 实验内容: 在 EXU 顶层增加一项 `mul_result_bypass` 保持寄存器，并让 dispatch 传递 `mul_result_pass_op* + commit_id + rd` 到 EXU，先覆盖 ALU/AGU，再统计 BRU/MUL/DIV/CSR 是否值得保留。
- CoreMark 结果: `Iterations/Sec 329.085930`、`cycles 364559`、`IPC 0.8764`，与整理前 forward-only 基线一致。
- CoreMark 命中: `req=4575 hit=4575 alu=4503 mem=72 bru=0 mul=0 div=0 csr=0`。
- Dhrystone `DHRY_ITERS=1` 命中: `req=3 hit=3 alu=3 bru=0 mul=0 div=0 csr=0 mem=0`。
- 结论: ALU/MEM 命中没有转化为性能收益，因为这些消费者已经通过 `exu_mul_forward_*` 在 dispatch/wait-slot 侧拿到同一份数据；BRU/MUL/DIV/CSR 为零命中，不具备保留 mux/control 的依据。
- 当前默认设计已撤回该探针 RTL，仅保留现有 MUL forwarding。后续若重新做 MUL bypass，必须让它替代对应 forwarding 数据路径或解除 forwarding 无法解决的 WBU/FIFO 窗口，不能与同一消费点重复存在。

### 2026-06-22 MUL bank bypass 受控恢复

- 实验内容: 按“只保留 bypass、bank 选择由 HDU 预判”的新规则，在 EXU 顶层增加 2-entry `mul_result_bypass_bank`，HDU 记录 `commit_id -> bank`，dispatch_pipe 只传递 per-operand hit 和 bank bit。数据不回到 dispatch，EXU 内部 ALU/BRU/MUL/store-data operand mux 从 ALU/LSU/MUL bank 中选择。
- 同时修正 wait-slot BJP issue 控制: wait slot 由 LSU/MUL bypass 唤醒时，必须同步置位 `bjp_pass_op*`，不能只置位 `lsu_bypass_op*`/`mul_bypass_op*`，否则 BRU 可能仍读旧 pipe operand。
- CoreMark 结果: `Iterations/Sec 255.477436`、program cycles `464509`、IPC `0.6899`、CRC `0xe714`。相对 checkpoint `058f2d26` 的 `253.982444` 只提升约 `+1.49` 分。
- ISA smoke: `rv32um-p-mul/mulh/mulhu/mulhsu`、`rv32ui-p-beq/bne/blt/bge/lw/sw/st_ld/jalr` 通过。
- alioth_soc OOC synth 10ns: `u_core=4380 LUT / 3235 FF`，WNS `-0.033ns`，TNS `-0.070ns`；仍满足 synth WNS `>-1` 的中间规则，但比上一 LSU bank checkpoint 的约 `+0.150ns` 更紧。
- 当前最坏路径不是 MUL 数据 mux，而是 `u_axi_interconnect`/LSU read-valid 相关控制经 `dispatch_pipe`/HDU 写 `fifo_alu_bank_valid`、`fifo_lsu_bank_valid` 的 CE/D 逻辑。说明 bank bookkeeping 的控制扇入已经成为下一阶段应优先压缩的对象。
- 结论: 该恢复符合用户要求的 MUL bypass 全开方向，可以作为有数据的 checkpoint 保留；但收益很小，不是 290+ 性能恢复的主路径。后续若 implementation timing 不能收敛，应优先考虑裁剪 MUL->BRU/store/MUL consumer 或压缩 HDU bank-valid 写使能，而不是扩大 bank 表。

## 后续设计检查清单

- 新增路径前先标注它是 bypass 还是 forwarding。
- 对同一 producer-consumer RAW，明确选择 forwarding 或 bypass；若二者同时存在，必须说明各自覆盖的不同窗口，并用统计证明没有重复。
- 不要把 MUL 结果送回 dispatch 的路径命名为 bypass。
- 不要把 `mul_pass_op*` 的现有语义直接复用成 MUL 结果旁路，除非同步重命名并更新文档。
- 若新增 EXU 内部 MUL 旁路，需要验证:
  - 连续 `mul -> mul`
  - `mul -> div`
  - `mul -> csr`
  - `mul -> alu`
  - `mul -> branch/jalr`
  - WBU busy 时旁路结果保持稳定
  - flush/int_assert 时不会使用被冲刷指令的结果
- 新增消费者必须记录 per-consumer hit。若某类消费者命中极少，或命中不转化为 CoreMark/Dhrystone/ISA 场景收益，应移除对应 mux/control，避免无效面积和时序负担。
- 若新增 dispatch 前递，需要验证:
  - wait slot 可由 MUL 完成结果填数
  - HDU scoreboard 不会因 MUL 未 commit 而阻塞已满足 RAW 的消费者
  - WAW 最新生产者选择仍正确
  - 不重新拉长 WBU/GPR 组合路径
