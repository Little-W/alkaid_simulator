# FPGA PPA Timing/Area Optimization Knowledge

## 1. 目标

本文总结 FPGA RTL 项目中的 timing、area、performance 三重约束优化经验。核心目标是从真实综合/实现报告理解硬件结构，判断 RTL 会被综合成什么，再做可验证、可回退、边界清晰的优化。

适用场景：

* Vivado/Quartus 综合或实现后 WNS/TNS 不满足。
* 目标 hierarchy 的 LUT/FF/BRAM/DSP 超预算。
* 前仿通过但综合后仿真失败。
* 性能优化、面积优化和时序优化互相冲突。
* RTL 内存在 debug/probe/counter，影响综合面积或语义。
* 需要总结可复用的 RTL 写法和 PPA checkpoint。

不适用场景：

* 没有真实综合/实现报告时断言已经满足 PPA。
* 只靠仿真分数判断 FPGA 可实现性。
* 为了短期性能随意恢复长组合 forward path。
* 用 `ifndef SYNTHESIS` 掩盖无用信号或仿真/综合差异。

---

## 2. 核心原则

### 2.1 验收口径必须固定

PPA 数据必须来自同一个目标配置、目标频率、目标 hierarchy 和目标实现阶段。局部综合、OOC 结果或早期 place 结果可以辅助定位，但不能替代最终验收。

必须先确认：

* 面积统计哪个 hierarchy。
* 频率约束是多少。
* 使用 synthesis、placement、route 还是 post-route physopt 数据。
* LUT/FF/BRAM/DSP 是否来自同一层级、同一配置。
* WNS/TNS/WHS/THS 是否来自同一实现阶段。

Alkaid 经验：

* 面积统计固定到 `inst/u_core` hierarchy，禁止用非目标层级或非目标配置报告替代。
* 最终口径固定为 full implementation 或 post-route physopt；synth/place 只能说明趋势。
* OOC synth 是筛选工具，不是最终结论。多个 Alkaid 实验在 OOC WNS/LUT 看似正向，但 full alioth_soc route 后明显回退。

---

### 2.2 先修综合语义，再优化 QoR

若综合后仿真失败或 synthesis warning 异常，优先修 RTL 语义。不要在语义不稳定的基础上继续做面积或时序优化。

优先级：

1. 功能正确。
2. 前仿/综合/后仿语义一致。
3. PPA 报告口径一致且可复查。
4. 时序收敛。
5. 面积下降。
6. 性能达标。

---

### 2.3 从硬件结构理解 RTL

优化 RTL 时不能只把它当软件代码看。必须判断代码会变成什么硬件：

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

checkpoint 只记录 PPA 事实和保留理由。

---

## 3. 标准流程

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

* 功能 smoke/test_all 状态。
* benchmark 和 metrics。
* utilization hierarchy。
* timing summary。
* max 100/500 timing paths。
* synthesis warnings。

基线要同时覆盖 area、timing、performance。只看单个分数或单条 timing path，容易把问题从一个 cone 移到另一个 cone。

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

应把路径翻译成结构语言：

```text
dispatch bypass control -> EXU/BRU compare/update -> ctrl jump/flush
-> IFU PC/AXI FIFO CE
```

这种描述比单纯列 source/destination 更有用。

注意 OOC 与 full-route 的分歧：

* OOC 可用于快速排除明显负优化，例如把 branch equality 复用到 carry-chain 后 OOC WNS 直接从 `+0.886 ns` 掉到 `+0.315 ns`。
* OOC 不能用于接受最终改动。bypass select 高/低半拆分、`dispatch_pipe` bypass control 解包、CLINT jump fanout localize 都曾在 OOC 中性或正向，但 full-route WNS 分别退到 `+0.403 ns`、`+0.390 ns`、`+0.162 ns`。
* 若 route 后路径簇从原问题转移到 IFU PC CE、reserve stack WE、dispatch shared_addr_sum 或 WBU/IDU 控制，说明 RTL 只是移动压力，不是闭合问题。

---

### Step 4：分类 area 热点

从 hierarchy 找：

* 最大 LUT 模块。
* LUT as Logic 与 LUT as Memory 比例。
* FF 是否异常高。
* reset/control set 是否复杂。
* 是否有 debug/probe 被综合。
* 小 FIFO/RAM 是否推断异常。

面积优化应优先处理：

1. 仿真探针污染。
2. 重复 operand/register。
3. 不必要 reset/flush payload。
4. 多组 one-hot 控制。
5. 低收益 bypass/forwarding。
6. 过大的预测表/cache/table。
7. 综合器推断不佳的小 RAM/FIFO。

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

### 4.7 宏隔离必须隔离结构，而不只是隔离值

当优化只面向某个配置，例如 RV64、C/A、misaligned-data 或 hot cache，必须让无关配置在 elaboration 中不出现新增结构。

推荐：

```systemverilog
generate
    if (ENABLE_FEATURE) begin : gen_feature
        // 新 mux、新寄存器、新控制、新表项
    end else begin : gen_no_feature
        assign feature_o = 1'b0;
    end
endgenerate
```

不推荐：

```systemverilog
assign new_control = ENABLE_FEATURE ? complex_expr : 1'b0;
```

后一种写法经常假设综合器会完全优化掉结构，但在真实工程中可能仍改变公共表达式、控制 fanout 或 mux 形态。

Alkaid 经验：

* `ALKAID_ENABLE_MISALIGNED_DATA` 下的 bypass mux 关联改写，macro-on full-route WNS 从 `+0.518 ns` 提升到 `+0.610 ns`。
* 同一写法若无条件作用到 macro-off RV32IM，CoreMark 虽保持 `293.703007`，full implementation WNS 却退到 `+0.239 ns`。
* C/A 优化必须保持 RV32IM baseline 不漂移。C/A 可接受 `289/290` 级性能地板，RV32IM 仍必须保持 `293.703007`。

---

### 4.8 FIFO status flag 不一定总是正向

把 `empty/full = count == 0/depth` 改成随 push/pop 同步维护的 flag，可能截断 count compare 到远端控制的组合路径，但它不是通用银弹。

正向条件：

* count compare 确实在 500-path 顶部。
* flag 更新逻辑局部，不进入更关键的 PC/AXI/flush cone。
* 不改变 FIFO depth、outstanding 能力和 response ordering。

负向信号：

* 新 flag 成为 IFU PC CE、AXI addr FIFO 或 branch redirect 的控制输入。
* route 后 failing endpoint 数增加，TNS 大幅恶化。
* 性能保持但 WNS 迁移到更全局的控制路径。

Alkaid 经验：

* LSU input FIFO status flag 清除了 `input_fifo_count` 顶部路径簇，full post-route physopt 为 `u_core=4041 LUT`、WNS `+0.481 ns`，小幅好于上一 `+0.465 ns` checkpoint。
* IFU addr/inst FIFO flag 实验在 150 MHz route 下回退到 `u_core=4835 LUT`、WNS `-0.974 ns`、TNS `-349.739 ns`，虽然 CoreMark 保持 baseline。该类修改必须 full-route 判定。

---

### 4.9 Bypass mux 的关联形态会影响布线

同一逻辑功能，不同 mux 关联顺序可能改变 LUT packing、局部连线和控制 fanout。尤其是三源或多源 bypass mux:

```text
old: select among ALU / LSU / MUL with one flat priority tree
new: first form two local candidates, then select by low-bit control
```

这类改写要遵守：

* 只在目标配置中 generate 出来。
* 不新增计算单元。
* 不增加 branch compare 输入复杂度。
* 用 full-route 验证，而不是只看 OOC。

Alkaid 经验：

* macro-on misaligned-data 下重关联 ALU/LSU/MUL 三源 bypass mux，full WNS `+0.518 ns -> +0.610 ns`，面积增加 `+31 LUT` 但仍低于预算。
* 试图把 bypass select 拆成高/低半控制，在 OOC 看似提升到 `+1.380 ns`，full implementation 却回退到 `+0.403 ns`。

---

### 4.10 性能优化也要做时序友好的结构分割

高性能不一定等于恢复长组合 fast path。更稳的模式是把“早判定”和“宽数据”分开:

```text
early narrow control:
    tag / ready / source / bank / hit bit

late local data:
    local RAM / bypass bank / FU-local mux
```

Alkaid LSU hot cache 是这个模式的正向例子：

* dispatch 保存 DTCM tag/valid shadow，提前判定 hot hit。
* `dispatch_pipe` 只携带 `lsu_hot_cache_hit` 一个 bit。
* EXU LSU 只保存 data byte RAM，hit 后在 LSU 内部选择数据并沿原 load writeback/bypass 路径释放 consumer。
* 不恢复 LSU data -> dispatch/HDU/BRU 的组合路径，不使用 LSU AR handshake 或 TCM read 预判。

结果：

```text
CoreMark        293.703007 -> 304.699687
TIMED_LOAD_RAW  q_bjp 13806 -> 6673
full impl       u_core=4314 LUT, WNS=+0.532 ns, WHS=+0.072 ns
```

通用经验：

* 如果 profile 指向 `load->BJP`，优先减少该类真实等待，不要扩大无关 bypass 或预测表。
* 小型 hot structure 可以比完整 D-cache 更适合 FPGA PPA，因为它只覆盖热点模式，不引入 miss FSM、dirty/writeback、replacement 和一致性控制。
* tag/control 和 data body 分阶段，可以同时保性能和时序。

---

### 4.11 150 MHz 目标必须单独验收

100 MHz 或默认约束正向，不代表 150 MHz 可用。150 MHz 检查必须确认:

```text
clk_out1 period = 6.667 ns
frequency       = 150.000 MHz
routed/post-route WNS > 0
```

place checkpoint 可以记录趋势，但最终仍要 route 或 post-route physopt。

Alkaid 经验：

* 一个 150 MHz place checkpoint 达到 WNS `-0.459 ns`，比前一 place 点改善 `+0.137 ns`，但仍不能作为达标。
* IFU FIFO flag 实验在 routed 阶段退到 WNS `-0.974 ns`，后续收敛趋势仍不足，因此不能保留为 checkpoint。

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
* 避免把 probe 状态误当硬件状态。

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

### 5.7 参数化要裁掉总线和结构宽度

功能开关的目标不只是让行为关闭，还要让无关配置的 RTL 不携带多余总线位、decode field、mux 输入和寄存器。

推荐：

* 在 `config.svh` 中派生 `HAS_*`、bus width 和 op width。
* disabled extension 的 decode/control field 不进入 packed payload。
* A/C/Zb/RV64 专属逻辑用 generate-if 包起来。
* RV32IM 默认路径保持窄 decode bus 和窄 ALU op。

Alkaid 经验：

* RV32/RV64、Zba/Zbb/Zbs、C、A 和 misaligned-data 等功能开关要在 elaboration 阶段裁剪结构。
* 对 RV32IM baseline，disabled extension 不应只变成常量 0，而要裁掉字段、寄存器、mux 输入和控制锥。

---

### 5.8 合并 bank/缓存前要验证消费者语义

多份 bypass bank、cache bank 或 forwarding hold 可能有重复覆盖窗口，是面积裁剪候选。但合并或删除前必须确认:

* 哪些 consumer 真正命中。
* release valid 是否和 bank write enable 同义。
* WBU backpressure 时数据是否仍稳定。
* ISA smoke 是否覆盖相关 RAW。

Alkaid 经验：

* LSU/MUL bypass bank collapse 是面积方向上的有效整理，但必须保留 MUL producer bypass 的正确性路径。直接关闭 MUL producer bypass 曾导致 `rv32um-p-mul` fail testnum 23，即使 `rv32ui-p-ma_data` 仍 PASS。
* 因此面积裁剪不能只跑一个 memory smoke；对 MUL/LSU/BRU/CSR 等消费者要选对应 ISA smoke。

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

### 7.4 用高 ROI 指标选择性能补偿

性能补偿要优先打最大 stall 簇，而不是“看起来高级”的结构。

例子：

```text
TIMED_LOAD_RAW q_bjp = 13806
```

这说明 CoreMark 的主缺口是 load-dependent conditional branch。对这个指标最直接的补偿，是减少热点 load 的真实等待，或让条件分支在 load 数据可用时零额外等待。扩大 MUL bypass、恢复 CSR direct forwarding、增加 BPU 表项，都很可能不是第一优先级。

接受性能补偿前要回答：

* 目标 stall 簇下降了吗？
* 总 cycles/ticks 是否随之下降？
* IPC 是否合理改善，而不是靠减少 instruction count 或 benchmark hack？
* full-route WNS/LUT 是否仍在预算内？
* 相关 ISA smoke 是否覆盖正确性？

---

## 8. 典型案例

| 问题 | 策略 | 通用经验 |
| --- | --- | --- |
| LSU forward 到 BRU/control 长路径 | 删除组合 forward，改用 LSU bypass bank 和 registered release | late data 不能组合进全局 redirect |
| dispatch_pipe 面积大 | payload packed register + valid/control reset 分离，删除重复 operand | 只保存不可再派生的信息 |
| RTL 内 perf counters 多 | TB probe + bind，删除 debug-only regs/ports | 观测逻辑不要污染硬件 |
| 小 FIFO 推断不佳 | 比较 circular FIFO、explicit slot、payload RAM 分离 | 真实 hierarchy 决定写法 |
| 旁路控制太宽 | HDU 产出 compact source/bank，EXU 本地 mux | 控制编码压缩能同时降面积和 fanout |
| 综合后仿真失败 | 删除 `ifndef SYNTHESIS` 假状态，修 width/reset/valid 语义 | 先修语义再谈 QoR |
| C/A front-end timing 差 | IFU 输出 raw 16/32-bit，IF/ID 后再 decompress，SBPU non-taken target 当 don't-care | 把 decode/预测复杂度推过 pipeline register |
| macro-on 优化污染 macro-off | generate-if 隔离 bypass mux 关联写法 | 目标配置正向不代表 baseline 正向 |
| LSU input FIFO count 在路径顶部 | 同步维护 empty/full flag，保留 depth/outstanding | flag 可切 count compare，但必须 full-route 验证 |
| IFU FIFO count 路径 | 同步 flag 实验被 route 拒绝 | 同一技巧换模块可能变负优化 |
| load->BJP stall 高 | dispatch tag-shadow + EXU data-only hot cache | 用窄早判定加局部数据路径替代长组合 fast path |
| OOC 正向 full-route 负向 | 保留负优化记录，按 500-path 聚类解释迁移 | OOC 只筛选，不验收 |

---

## 9. 反模式清单

避免以下行为：

* 用局部报告或过期报告宣称达标。
* 只看最差 1 条 timing path。
* 用 OOC synth 正向结果直接接受 RTL。
* 用 `ifndef SYNTHESIS` 包住无用信号。
* TB 依赖 RTL debug alias。
* 把 LSU 变延迟结果当固定延时 release。
* 用 LSU AR handshake、TCM read 预判或 cache tag late hit 提前释放 branch consumer。
* 恢复所有 bypass 追性能。
* EXU 重复 HDU 的 commit-id/rd hit 判断。
* reset 所有 payload/FIFO data/bypass bank。
* 用组合乘法/除法塞入主关键路径换 benchmark。
* 缩小 IFU/LSU outstanding 来省控制，却不看性能。
* 把 macro-on timing 写法无条件应用到 RV32IM baseline。
* 看到 FIFO count compare 就机械改同步 flag。
* 为了 WNS 使用 `max_fanout/keep` 等属性掩盖真实结构问题。
* 面积优化只看代码行数，不看 utilization hierarchy。

---

## 10. PPA 执行清单

开始前：

* 明确目标配置、频率、hierarchy 和面积预算。
* 明确 benchmark、smoke、已知失败项和性能底线。
* 固定 area/timing/performance 的 baseline 口径。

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

* 相关 ISA/smoke。
* benchmark + metrics。
* synthesis/implementation timing。
* 对比 hierarchy LUT 和 WNS/WHS。

---

## 11. 最短记忆版

* 验收口径固定，否则 PPA 数据无效。
* 500 条 path 聚类，比盯一条 path 有用。
* late data 不要组合进 branch/flush/global CE。
* forwarding、bypass、writeback 三者边界必须清楚。
* HDU 决定 source/bank，EXU 只做局部 mux。
* ALU 可预登记 bank，LSU 必须等 data write bank。
* reset valid，不 reset 无效 payload。
* probe 放 TB，不放 RTL。
* 只存不可再派生的信息。
* 小 FIFO/RAM 写法用真实 utilization hierarchy 选择。
* 裁低 ROI 功能，不裁热点路径。
* 性能补偿基于 metrics，不靠猜。
* 宏隔离要隔离结构，不只隔离值。
* OOC 可筛选，full-route 才验收。
* 早判定走窄控制，宽数据留在局部路径。
* 有效实验 checkpoint，无效实验回退。

---

## 12. E203/Hbirdv2 小面积执行单元参考

### 12.1 参考范围与边界

本节是对 E203/Hbirdv2 RTL 的结构性阅读笔记，不复制其 RTL，也不把
E203 的两级、valid-ready 微架构直接套到 Alkaid 的多流水级实现。

参考根目录：

```text
/home/etc/FPGA/e203_simulator/deps/hardware-level/src/e203/hbirdv2
```

重点文件：

* `rtl/core/e203_exu_alu.v`：按互斥指令组分发请求，并汇聚结果。
* `rtl/core/e203_exu_alu_dpath.v`：ALU、BJP、AGU、可选 MULDIV 的共享
  运算 datapath。
* `rtl/core/e203_exu_alu_bjp.v`、`e203_exu_alu_lsuagu.v`：功能单元只描述
  operand、operation 和握手，不各自再复制算术单元。
* `rtl/core/e203_exu_oitf.v`：小型 outstanding-instruction table（OITF）。
* `rtl/core/e203_exu_branchslv.v`、`e203_ifu_litebpu.v`：把分支 target 的
  计算和分支比较分开布置。

### 12.2 核心秘诀：按“请求者”共享，而不是按“模块名”复制

E203 的 ALU datapath 接收多个 requestor 的 `{op1, op2, operation}`：普通
ALU、branch/jump、AGU，以及可选的 MULDIV。译码保证同一条单发射指令只会
激活其中一个 requestor；因此 datapath 只需一套宽加/减、比较、XOR 和移位
结构。requestor 的宽输入选择采用 one-hot mask/OR 形式，计算结果再回送给
对应的功能控制单元。

```text
single issued instruction
       │
       ├── ALU request  ─┐
       ├── BJP request  ─┼─> shared operand/op mux
       ├── AGU request  ─┤          │
       └── MULDIV uop   ─┘          v
                                shared datapath
                                      │
                  result/flags ──────┴──> selected requestor
```

这里真正节省的不是“把三个模块合成一个大模块”，而是让 AGU、BJP 和 MULDIV
控制器不再各自实例化 32-bit adder/subtractor/comparator。功能单元保留协议、
状态和异常判断；算术资源只保留一份。

### 12.3 E203 的三个关键配套做法

| 做法 | E203 结构 | 可复用的原则 |
| --- | --- | --- |
| 共享 datapath | `e203_exu_alu_dpath.v` 将 add/sub、signed/unsigned compare、EQ/NE compare、shift 等集中；BJP/AGU 仅发起微操作请求 | 只有在 requestor 互斥或已被仲裁时，才共享宽算术单元 |
| 长指令表 | `e203_exu_oitf.v` 只保存 valid、rd、写使能、PC 等退休真正需要的元数据，并用小 CAM 做 RAW/WAW 检查 | 不要为每个功能单元保存整份 payload；transport tag 与 architectural live 应分开 |
| 缓冲与握手 | AGU/MULDIV 可在共享 buffer 中保留中间值；valid-ready 定义 owner，避免用宽全局 stall 维持状态 | 用窄 token/slot 维持协议，把宽数据限制在局部 datapath |

另外，E203 把 branch compare 放入共享 ALU，但把 branch target 的产生放在 IFU
预测/branch-solver 一侧。这样一条条件分支不会要求同一条加法链同时完成
`rs1-rs2` 比较和 `PC+imm` target 计算。这是它能做资源复用而不形成不可能的
同周期双操作的关键。

### 12.4 对 Alkaid P3 的直接映射

P3 是单发射、低频、面积优先配置，适合吸收 E203 的“功能单元提出微操作，
共享 datapath 执行”思想；但 P3 仍必须保持其 CoreMark 排序和精确异常/flush
协议。

| P3 项目 | 当前事实 | E203 启示 | 接受条件 |
| --- | --- | --- | --- |
| BRU 条件比较 | 已由 `exu_alu` 的 EQ/SLT/SLTU flag 解决，P3 不再有独立 branch comparator | 保持这条复用，不恢复 BRU compare tree | 分支/跳转 ISA、CoreMark、route 均不退化 |
| AGU 地址 | 当前 `dispatch_logic` 已让 MEM `rs1+imm` 与 BJP `PC+imm` 共用一条 dispatch adder | 只有当 branch target 已在 IFU/独立前置位置可得时，才能让 MEM address 改用 ALU adder 而真正少一条链 | 不可引入 address/hot-cache 组合环；性能配置的 LSU 协议不变 |
| DIV/MULDIV | P3 的多周期 DIV 是少数可以和 ALU 串行互斥的 requestor | 优先评估复用现有 ALU add/sub 链；独立“窄 subtractor + 多阶段 FSM”必须以综合数据证明其确有收益 | `rv32um` DIV/DIVU/REM/REMU 必须通过；forward-progress 有界 |
| HDU/WBU | P3 需要小型 tag/CAM 和精确 flush liveness，而不是 E203 的完整 OITF 原样复制 | 仅保留退休、RAW/WAW 和 flush 必需元数据；删除重复 owner map/宽 payload | 不允许 killed response 写 GPR；同 edge 完成/分配语义需测试 |

### 12.5 不应直接照搬的部分

1. **不能把 P3 强行压成 E203 的单加法器而不处理分支 target。** 条件分支同拍
   需要比较和 target；若 target 仍在 EX 计算，单加法器会把二者串行化，通常会
   增加 branch penalty 并破坏 P3 高于 P4 的性能要求。
2. **不能直接移植 E203 OITF。** Alkaid 的 commit ID、LSU 响应、WBU 优先级和
   precise flush 语义不同；应借鉴“最小元数据 + tag liveness”，不能照抄接口。
3. **WBU 不以 FPGA primitive 伪造面积优势。** E203 思路应通过 portable RTL、
   一热选择和状态复用实现；Alkaid P3 的 WBU 仍禁止用 `CARRY4` 等原语做数据 mux。
4. **不因面积牺牲默认配置或测试覆盖。** 任何 P3 专属 generate 分支必须使 P4/P5
   的结构保持不变，并按各自配置重新验证。

已有一次反例说明为什么必须量化：曾实现过 P3 专属的 18-bit 两半减法器，将一次
RV32 DIV 拆成更多相位。虽然它缩短了每拍的 carry 链，但状态、片段 mux、符号恢复
和额外寄存器抵消了收益；A200T OOC 中 `u_div` 约为 375 LUT，而当前一拍一位的
实现约为 340 LUT。因此“把减法器做窄”本身不是面积优化结论；更接近 E203 的候选
是让多周期 DIV 在 ALU 空闲时借用已有的 add/sub datapath，并单独测量输入 mux 的
代价。

### 12.6 采用顺序

1. 先量化 P3 hierarchy，处理真实大头（HDU、WBU、DIV、LSU），不要只按代码印象
   改 BRU/AGU。
2. 对互斥的 ALU/BRU/AGU/MULDIV 请求建立显式资源所有权和 ready 协议，再移动
   运算器；不要先删单元、后补冒险处理。
3. 先验证功能和 CoreMark，再以 A200T full route 判断面积/时序；OOC 只用于筛选。
4. 每个共享化实验单独 checkpoint，记录被消除的硬件、增加的 state、PPA 和性能。
