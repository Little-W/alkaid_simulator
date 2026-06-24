# FPGA PPA Optimization Skill

## 1. Skill 目标

本 Skill 用于指导 AI 在 FPGA RTL 项目中进行 timing、area、performance 三重约束优化。它总结自 Alkaid soft-core 的 Vivado 优化过程，但目标是形成通用方法：AI 应从真实工程报告理解硬件结构，判断 RTL 会被综合成什么，再做可验证、可回退、边界清晰的优化。

适用场景：

* Vivado/Quartus 综合或实现后 WNS/TNS 不满足。
* 目标 hierarchy 的 LUT/FF/BRAM/DSP 超预算。
* 前仿通过但综合后仿真失败。
* 性能优化、面积优化和时序优化互相冲突。
* RTL 内存在 debug/probe/counter，影响综合面积或语义。
* 需要整理 PPA checkpoint、commit message 或 AI handoff 文档。

不适用场景：

* 没有真实 top/run/report 时断言已经满足 PPA。
* 只靠仿真分数判断 FPGA 可实现性。
* 为了短期性能随意恢复长组合 forward path。
* 用 `ifndef SYNTHESIS` 掩盖无用信号或仿真/综合差异。

---

## 2. 核心原则

### 2.1 真实工程流优先

PPA 数据必须来自最终交付使用的工程流。探索脚本、旧 OOC top、局部 synth 可以辅助定位，但不能作为验收依据。

AI 必须先确认：

* 最终 top 是什么。
* 面积统计哪个 hierarchy。
* 使用 synthesis、placement、route 还是 post-route physopt 数据。
* 脚本是否与 GUI/project strategy 一致。
* IP/generated source 是否同步到真实工程。
* 是否存在 stale DCP、complete marker、旧 ipshared 副本。

Alkaid 经验：

* 旧轻量 synth 与真实 `alioth_soc_t1_wrapper` BD 工程 LUT 差异明显。
* 最终口径固定为真实 Vivado project-mode wrapper synth/impl/post-route physopt。
* 面积统计固定到 `inst/u_core` hierarchy，禁止用旧 `core_top` 或 `syn/*` 报告替代。

---

### 2.2 先修综合语义，再优化 QoR

若综合后仿真失败或 synthesis warning 异常，优先修 RTL 语义。不要在语义不稳定的基础上继续做面积或时序优化。

优先级：

1. 功能正确。
2. 前仿/综合/后仿语义一致。
3. 真实工程流可复现。
4. 时序收敛。
5. 面积下降。
6. 性能达标。

---

### 2.3 从硬件结构理解 RTL

AI 不能只把 RTL 当软件代码看。必须判断代码会变成什么硬件：

| RTL/结构 | 常见硬件结果 | PPA 风险 |
| --- | --- | --- |
| 多级 `if/else` | priority chain | 控制路径长 |
| 宽 `case` | mux tree | LUT 多、fanout 高 |
| `array[idx]` | RAM 或 mux | 推断不稳定 |
| 宽 payload reset | reset mux + 高 fanout | LUT/CE/reset 压力 |
| 变量移位 | barrel shifter | LUT/延迟高 |
| late data 进 branch control | data + control 长链 | WNS 风险 |
| debug counter 在 RTL 内 | 真实寄存器/加法器 | 面积污染 |
| 多份 FU operand register | duplicated FF/mux | 面积浪费 |

---

### 2.4 Checkpoint 是优化的一部分

任何明显影响性能、面积或时序的修改都必须 checkpoint。

好的 checkpoint 需要记录：

* 修改目标和结构边界。
* benchmark 分数、cycles、IPC、CRC 或项目等价指标。
* 目标 hierarchy LUT/FF/BRAM/DSP。
* WNS/TNS/WHS/THS，说明 synth 还是 impl。
* worst path 形态，而不只是路径名。
* 保留理由、风险和回退条件。

推荐 commit message 形式：

```text
area: reduce <module> LUT by <strategy>

- Replace ...
- Remove ...
- Keep ...
- PPA checkpoint: CoreMark <score>, cycles <N>, IPC <N>, CRC <crc>.
- PPA checkpoint: full <top> post-route physopt <cell> <N> LUT, WNS <N> ns, WHS <N> ns.
```

---

## 3. AI 标准流程

### Step 1：识别目标和约束

先回答：

* timing 优先还是 area 优先？
* 性能最低线是多少？
* latency/throughput 是否允许改变？
* 是否允许改接口？
* 是否允许改 reset 策略？
* 验收是 synth WNS、route WNS，还是 bitstream 后结果？
* 面积统计整个 top 还是某个 hierarchy？

默认保守假设：

* 不改变外部接口。
* 不改变 architectural latency。
* 不降低必须保留的 outstanding/queue 能力。
* 不把仿真探针加入可综合 RTL。

---

### Step 2：建立真实基线

收集：

* 当前 commit。
* `git status --short`。
* 功能 smoke/test_all 状态。
* benchmark 和 metrics。
* utilization hierarchy。
* timing summary。
* max 100/500 timing paths。
* synthesis warnings。

推荐 Vivado 报告：

```tcl
report_utilization -hierarchical -hierarchical_depth 8
report_utilization -cells [get_cells -hierarchical *u_core*]
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths 100 -input_pins -routable_nets
report_timing -delay_type max -max_paths 500 -nworst 20 \
    -sort_by slack -path_type full -input_pins -routable_nets
```

---

### Step 3：分类 timing path

不要只看最差一条。抓 100 到 500 条 path 后按形态聚类。

分类方式：

1. Arithmetic path：adder、compare、multiplier、divider。
2. MUX/control path：wide mux、priority chain、case/if decode。
3. Late data path：迟到数据进入深组合逻辑。
4. Late control path：迟到控制驱动 datapath 或 CE。
5. Reset/CE path：flush、stall、valid、reset 高扇出。
6. Memory/address path：RAM index、FIFO pointer、AXI address。
7. Physical path：跨层级、跨区域、高 fanout net。

AI 应把路径翻译成结构语言：

```text
dispatch bypass control -> EXU/BRU compare/update -> ctrl jump/flush
-> IFU PC/AXI FIFO CE
```

这种描述比单纯列 source/destination 更有用。

---

### Step 4：分类 area 热点

从 hierarchy 找：

* 最大 LUT 模块。
* LUT as Logic 与 LUT as Memory 比例。
* FF 是否异常高。
* reset/control set 是否复杂。
* 是否有 debug/probe 被综合。
* 小 FIFO/RAM 是否推断异常。
* 是否有重复 source 或 stale IP。

面积优化应优先处理：

1. 仿真探针污染。
2. 重复 operand/register。
3. 不必要 reset/flush payload。
4. 多组 one-hot 控制。
5. 低收益 bypass/forwarding。
6. 过大的预测表/cache/table。
7. Vivado 推断不佳的小 RAM/FIFO。

---

### Step 5：用 metrics 保护性能

只看总分不够。性能回归要看：

* issue current / issue wait。
* qstall raw/waw/barrier/bywait/waitfull。
* ALU RAW qstall。
* load->ALU、load->MEM、load->BJP。
* branch rollback。
* MUL accept/result/WBU stall。
* LSU read latency/store block。
* IFU request/full/buffer。

如果瓶颈是 `load->BJP`，扩大 MUL bypass 或恢复 CSR bypass 通常没有意义。先用 metrics 找主因，再做结构补偿。

---

## 4. Timing 优化规则

### 4.1 切断跨级组合长链

典型高风险路径：

```text
late data -> wide operand mux -> compare/add -> branch/flush control -> global CE
```

不推荐：

```text
LSU load data -> dispatch operand mux -> BRU compare -> IFU redirect
```

推荐：

* 晚到数据写入 bypass bank 或 registered hold。
* consumer 下一拍在局部 EXU mux 取数。
* branch/flush 只消费稳定的 registered/control token。
* 对无法等待的路径，明确插入 pipeline 并同步 valid/sideband。

Alkaid 例子：

* 问题：LSU forward data 直接进入 BRU/control。
* 修复：删除 LSU->BRU 组合 forward；LSU result 写 bypass bank；HDU 在 bank write 同拍释放 consumer。

---

### 4.2 高扇出控制要局部化

FPGA timing 中，高 fanout control 常比 data path 更危险。

风险信号：

* flush。
* stall。
* valid。
* CE。
* reset。
* bypass select。
* branch redirect。

优化方式：

* 用 compact encoding 替代多组 one-hot 控制。
* 控制随流水寄存。
* 在目标模块本地解码。
* 数据 payload 与 valid/control 分离。
* 不让 data-dependent control 直接驱动远端 IFU/AXI CE。

---

### 4.3 Forwarding、Bypass、Writeback 必须分层

定义：

* Forwarding：结果回到 dispatch/issue，用于发射前替换 operand 或解除 RAW。
* Bypass：结果留在 EXU/FU 内部，通过 bank/register 喂下一拍 consumer。
* Writeback：WBU/GPR/CSR 架构状态更新，用 commit id 释放 scoreboard。
* Local GPR same-address forwarding：寄存器堆读写同地址短路，可以保留；不要把复杂 WBU 仲裁组合接回 GPR 读口。

不推荐：

```text
WBU arbitration -> GPR read -> dispatch/branch control
```

推荐：

```text
HDU/scoreboard: 判断 RAW 是否 ready，给出 source + bank id。
dispatch_pipe: 只传 compact source/bank。
EXU: 只按 source/bank 做局部 mux。
```

收益：

* EXU 不重复 commit-id/rd hit 判断。
* dispatch_pipe sideband 更少。
* 控制 fanout 更低。
* RAW release 语义更清楚。

---

### 4.4 固定延时与变延时单元 release 不同

ALU 是固定延时：

```text
producer 分配时登记 bank id
producer 写 bank 同拍，consumer 发射
consumer 下一拍到 EXU，bank 数据已稳定
```

LSU/load 是变延时：

* 不能用 AR handshake 或预测返回提前放行。
* release valid 必须等价于 bypass bank write enable。
* 同步 RAM/AXI/cache 下必须等真实 data 可用。

规则：

```text
ALU 可预登记 bank；LSU 必须等 data write bank。
```

---

### 4.5 地址类路径不能随便改成 EXU bypass

如果地址在 dispatch/issue 侧提前计算，例如：

```text
MEM/JALR address = rs1 + imm
branch/JAL target = pc + imm
```

那么 MEM/JALR 地址依赖必须在 dispatch forwarding 或 registered hold 中解决。EXU-local bypass 只能修正进入 EXU 后的 operand，例如 branch compare data 或 store data，不能修正已经算好的地址。

面积上可以合并地址加法器，但要检查：

* shared adder 是否引入迟到数据。
* jump target 是否组合驱动 IFU bus。
* control 是否变成全局 CE 长路径。

---

### 4.6 同步 RAM 延迟不能伪造

不推荐：

* 组合读 RAM。
* 同周期 `FAST_RVALID`。
* read-through FIFO-empty fast path。
* 发出 AR 当拍假设 RDATA 可用。

推荐：

* RAM/AXI response 来自已记录请求。
* 用 outstanding、prefetch、queue wakeup、bypass bank 补性能。
* 保留必要 IFU/LSU outstanding，不要为了简化控制无证据缩小队列。

经验：

* 修真实同步 RAM 延迟时，不能同时削弱 IFU/LSU outstanding，否则性能会被人为放大退化。

---

## 5. 面积优化规则

### 5.1 Probe 不应留在 RTL

不推荐：

```text
synthesizable RTL 内保留 perf counters/debug alias/profile FIFO
```

推荐：

* TB-local probe module。
* `bind` 或 TB 层次引用内部信号。
* 保持 metrics 输出格式兼容。
* 删除 RTL 内 debug-only register/port/alias。

Alkaid 移出的内容：

* WBU、LSU、MUL、dispatch、branch、IFU、timed-region counters。
* HDU instruction FIFO probe。
* GPR simulation-only regs alias。

收益：

* 降低综合面积和 fanout。
* 避免前仿/综合语义不一致。
* 避免 AI 把 probe 状态误当硬件状态。

---

### 5.2 Reset/flush 与 payload 分离

不推荐：

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        payload <= '0;
        valid   <= 1'b0;
    end else if (flush) begin
        payload <= '0;
        valid   <= 1'b0;
    end else if (en) begin
        payload <= payload_d;
        valid   <= valid_d;
    end
end
```

推荐：

```systemverilog
always_ff @(posedge clk) begin
    if (en) begin
        payload_q <= payload_d;
    end
end

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        valid_q <= 1'b0;
    end else if (en) begin
        valid_q <= flush ? 1'b0 : valid_d;
    end
end
```

只 reset：

* valid。
* FSM state。
* pointer/count。
* architectural required state。

不 reset：

* valid=0 时无意义的 payload。
* FIFO/RAM data。
* bypass bank data。

---

### 5.3 删除重复 operand 和寄存

只保存不可再恢复的信息。能由 instruction、rs1、rs2、dec_info 派生的字段不要重复打拍。

常见可删项：

* `mul_op1/op2` 如果等于 piped `rs1/rs2`。
* `div_op1/op2` 如果等于 piped `rs1/rs2`。
* `mem_wdata` 如果等于 piped `rs2`。
* `csr_op1` 如果可由 instruction zimm bit 和 piped rs1 派生。
* 多套 FU request/op 控制，如果可由 piped `dec_info` 派生。

Alkaid 例子：

```systemverilog
assign csr_op1_o = payload_q.inst[14] ?
                   {{(`REG_DATA_WIDTH-5){1'b0}}, payload_q.inst[19:15]} :
                   payload_q.rs1_rdata;
```

---

### 5.4 控制编码压缩

不推荐保留大量并行 pass 控制：

```text
alu_pass_op*
lsu_pass_op*
mul_pass_op*
*_bank_op*
```

推荐压缩为：

```text
bypass_src_op1/2
bypass_bank_op1/2
```

HDU 选择 source/bank，EXU 本地 mux。

效果：

* pipeline sideband 减少。
* 端口减少。
* 高扇出控制减少。
* 旁路优先级更明确。

---

### 5.5 小 FIFO/RAM 写法必须看综合结果

浅 FIFO 不一定 array 最省，也不一定 explicit slot 最省。

判断维度：

| 因素 | 影响 |
| --- | --- |
| depth | 影响 pointer、full/empty、RAM 推断 |
| width | 宽 payload 更怕 reset/flush |
| read/write port | 影响 LUTRAM 或 mux |
| data 是否 reset | 影响能否推 RAM/SRL |
| read 是否异步 | 影响 LUT 和 timing |
| target FPGA | Vivado/Quartus 推断不同 |

推荐：

* payload RAM 不 reset。
* valid/count/pointer 单独 reset。
* 2-entry FIFO 可比较 circular FIFO 与 explicit slot。
* 用真实 hierarchy 选择，不靠风格信仰。

---

### 5.6 裁剪低 ROI 功能

优先裁剪：

* 命中低的 forwarding/bypass。
* 重复覆盖同一 RAW 窗口的路径。
* CSR/DIV 等对目标 workload 无收益的旁路。
* 大预测表或相关预测表中收益不稳定的部分。
* 只为旧接口保留的端口和控制。

必须谨慎裁剪：

* ALU 零气泡 RAW bypass。
* load-use 热点路径。
* IFU/LSU outstanding。
* WAW/flush/commit 正确性路径。

---

## 6. 综合语义修复规则

### 6.1 消除前仿/综合 mismatch

常见风险：

* `initial` 初始化硬件状态。
* `ifndef SYNTHESIS` 包裹真实依赖。
* debug alias 只在仿真存在。
* reset data 与 valid bit 语义冲突。
* 多驱动或隐式 latch。

推荐：

* 用真实 reset/valid 表达硬件状态。
* 无用信号直接删除。
* TB 需求做外置 probe。
* data storage 由 valid bit 管理。

---

### 6.2 明确位宽和常量

不推荐：

```systemverilog
{{`DECINFO_WIDTH-`DECINFO_ALU_BUS_WIDTH{1'b0}}, dec_alu_info_bus}
```

当参数组合产生 0 宽复制时，综合器可能 warning 或推断不一致。

推荐：

```systemverilog
wire [`DECINFO_WIDTH-1:0] dec_alu_info_ext = dec_alu_info_bus;
assign dec_info_bus_o = ({`DECINFO_WIDTH{op_alu}} & dec_alu_info_ext);
```

端口连接也要显式：

```systemverilog
.S_AXI_AWADDR(OM1_AXI_AWADDR[`CLINT_AXI_ADDR_WIDTH-1:0])
.dft_cg_enable_i(1'b0)
```

---

### 6.3 修 IP/generated source

若工程使用 IP packager 或 BD，AI 必须检查：

* source 是否同步到 IP repo。
* generated `ipshared/*/src` 是否更新。
* component XML 是否缺新文件。
* duplicate source entry 是否存在。
* stale DCP 是否会被复用。

否则 RTL 改对了，真实 Vivado 仍可能综合旧代码。

---

## 7. 性能保护规则

### 7.1 用 stall metrics 定位性能

性能下降时至少查看：

* qstall raw/waw/barrier/bywait/waitfull。
* ALU RAW qstall。
* load->ALU、load->MEM、load->BJP。
* branch rollback。
* MUL accept/result/WBU stall。
* LSU read latency/store block。
* IFU request/full/buffer。

不要只凭 CoreMark 总分猜原因。

---

### 7.2 先留性能余量，再裁剪

如果性能目标是 `>= 290`，不要在 290 边界反复做高风险裁剪。更稳的方法：

1. 先用低风险结构把性能拉高。
2. 再逐项裁剪 area/timing 差的路径。
3. 每项修改记录分数和 stall 变化。
4. 无面积/时序收益但伤性能的修改回退。

---

### 7.3 不靠扩大预测表掩盖结构问题

BHT/BTB/RAS/loop predictor 扩容可能涨 benchmark，但会增加：

* LUTRAM/FF。
* IFU timing 压力。
* 训练/索引逻辑。
* workload 过拟合风险。

优先做 branch profile，再用小表或低成本 decode 特例补热点。

---

## 8. 典型案例

| 问题 | 策略 | 通用经验 |
| --- | --- | --- |
| 脚本面积与 GUI 面积不一致 | 改用真实 BD wrapper project flow，刷新 IP/generated source，post-route DCP 报告 | 工程流一致性是 PPA 前提 |
| LSU forward 到 BRU/control 长路径 | 删除组合 forward，改用 LSU bypass bank 和 registered release | late data 不能组合进全局 redirect |
| dispatch_pipe 面积大 | payload packed register + valid/control reset 分离，删除重复 operand | 只保存不可再派生的信息 |
| RTL 内 perf counters 多 | TB probe + bind，删除 debug-only regs/ports | 观测逻辑不要污染硬件 |
| 小 FIFO 推断不佳 | 比较 circular FIFO、explicit slot、payload RAM 分离 | 真实 hierarchy 决定写法 |
| 旁路控制太宽 | HDU 产出 compact source/bank，EXU 本地 mux | 控制编码压缩能同时降面积和 fanout |
| 综合后仿真失败 | 删除 `ifndef SYNTHESIS` 假状态，修 width/reset/valid 语义 | 先修语义再谈 QoR |

---

## 9. 反模式清单

避免以下行为：

* 用错误 top、旧 synth 脚本或旧 DCP 宣称达标。
* 只看最差 1 条 timing path。
* 用 `ifndef SYNTHESIS` 包住无用信号。
* TB 依赖 RTL debug alias。
* 把 LSU 变延迟结果当固定延时 release。
* 恢复所有 bypass 追性能。
* EXU 重复 HDU 的 commit-id/rd hit 判断。
* reset 所有 payload/FIFO data/bypass bank。
* 用组合乘法/除法塞入主关键路径换 benchmark。
* 缩小 IFU/LSU outstanding 来省控制，却不看性能。
* 面积优化只看代码行数，不看 Vivado hierarchy。
* 把已知 legacy testcase failure 误判为新回归或全绿。

---

## 10. AI 执行清单

开始前：

* 读 README、docs、Makefile、Vivado TCL。
* 找真实 top、run、hierarchy、constraint。
* 记录 baseline commit 和 dirty status。
* 明确 benchmark、smoke、已知失败项。

分析：

* 导出 utilization hierarchy。
* 导出 timing summary 和 max 100/500 paths。
* 聚类 worst paths。
* 找最大 area module。
* 查 synthesis warnings。
* 查 probe/debug 是否进入 RTL。

修改：

* 一次一个主题。
* 先语义，再 timing，再 area，再性能补偿。
* 拆 reset/payload。
* 删除重复 storage。
* 压缩控制编码。
* 根据 metrics 裁剪低 ROI 路径。

验证：

* `git diff --check`。
* 相关 ISA/smoke。
* benchmark + metrics。
* 真实 Vivado synth/impl。
* 对比 hierarchy LUT 和 WNS/WHS。

提交：

* 标题对应主题。
* bullet 写清修改点。
* 写 PPA checkpoint。
* 不提交日志、波形、压缩包、scratch 文件。

---

## 11. 最短记忆版

* 真实工程流优先，否则 PPA 数据无效。
* 500 条 path 聚类，比盯一条 path 有用。
* late data 不要组合进 branch/flush/global CE。
* forwarding、bypass、writeback 三者边界必须清楚。
* HDU 决定 source/bank，EXU 只做局部 mux。
* ALU 可预登记 bank，LSU 必须等 data write bank。
* reset valid，不 reset 无效 payload。
* probe 放 TB，不放 RTL。
* 只存不可再派生的信息。
* 小 FIFO/RAM 写法用真实 Vivado hierarchy 选择。
* 裁低 ROI 功能，不裁热点路径。
* 性能补偿基于 metrics，不靠猜。
* 有效实验 checkpoint，无效实验回退。
