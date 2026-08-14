# No-DBPU Static Branch Prediction Design

Last updated: 2026-06-20

本文档记录 `out_of_order_no_dbpu` 分支中的静态分支预测优化，包括设计约束、统计方法、CoreMark profile、策略推导、RTL 实现、验证结果和后续演进边界。

## 2026-06-20 当前闭合状态

本文第 1 到第 10 节主要记录 2026-06-19 的纯静态 no-DBPU 方案。当前面积/时序候选已经进入“小型方向状态 + 低成本 loop predictor”阶段，不再是纯静态预测；历史闭合结果和当前待 Vivado 复验结果需要分开看。

- 方向预测: `32-entry agree BHT`。计数器学习“是否同意静态偏置”，而不是直接扩大普通 taken/not-taken BHT。
- 静态偏置: 后向分支 taken，前向 `BNE/BGEU` taken，其余前向条件分支 not-taken。
- 当前面积/时序候选 loop predictor: `2 entry`，2-bit trip counter，仅用于补回 `290+` CoreMark 底线。
- 当前面积/时序候选 CoreMark: `291.076751`，cycles `415602`，IPC `0.7708`，CRC `0xe714`；Vivado routed timing 待复验。
- 历史 fast-response 闭合候选曾使用更大的 loop predictor，CoreMark `329.919763`，cycles `362981`，IPC `0.8807`，CRC `0xe714`。
- Dhrystone `DHRY_ITERS=2000`: `DHRYSTONE_METRIC RUNS=2000 CYCLES=656113 DPS=304825`，branch rollback `179`。
- Vivado implementation: post-route phys-opt WNS `+0.024ns`、TNS `0.000ns`、WHS `+0.054ns`、core LUT `4999 / 5000`。
- BHT 容量探针历史上显示 `128-entry`/`512-entry` 可带来 CoreMark 增益，但当前最终候选没有采用扩容。默认保留 `32-entry`，优先满足面积、时序和通用性约束。
- 禁止把 `512/1024-entry` 作为默认容量；任何扩容必须同时给出 CoreMark 之外的通用性收益、LUT/FF/时序结果和替代方案比较。

纯静态前向 `BNE/BGEU` 在 Dhrystone 上曾显著退化，但当前 agree BHT 可以学习静态偏置的反向行为，因此必须把“静态偏置”和“最终预测结果”分开评估。

注意: 本文后续章节中的 `326.x`、`336.x` 和 `340.x` 数字是历史阶段结果，用于解释分支策略演进，不代表当前闭合 RTL 的最终性能点。

## 1. 背景和目标

当前分支属于 no-DBPU 配置，核心目标不是追求最高预测准确率，而是在严格面积约束下获得尽量高的 CoreMark 性能。

本轮优化前后的目标和结果:

| 项目 | 结果 |
| --- | --- |
| 起点策略 | 后向条件分支预测 taken，前向条件分支预测 not-taken |
| 性能目标 | CoreMark `Iterations/Sec > 325` |
| 最终策略 | 后向分支 + 前向 `BNE/BGEU` 预测 taken |
| 最终 CoreMark | `326.064273` |
| Core LUT | `4894 / 5000`，PASS |
| Vivado 综合 | `synth_design` 通过 |
| setup timing | WNS `-1.225ns`，尚未闭合 |

本分支明确不引入动态预测状态表:

- 不引入 BTB。
- 不引入 BHT。
- 不引入 GHR。
- 不引入 TAGE。
- 不引入 loop predictor。
- 不引入训练回写路径。

这些结构应放到动态分支预测分支中评估。no-DBPU 分支的优化原则是: 优先使用已有 decode 信息和立即数方向，避免新增 RAM、寄存器表、复杂训练逻辑和前端时序压力。

## 2. 原始静态策略

原始 `sbpu` 的条件分支策略是经典 BTFNT:

```text
Backward Taken, Forward Not Taken
```

即:

- 条件分支目标地址在当前 PC 之前，预测 taken。
- 条件分支目标地址在当前 PC 之后，预测 not-taken。
- `JAL` 直接预测 taken。
- `JALR` 不在 IF 阶段预测，因为目标需要寄存器值。

这个策略面积很小，而且对循环回边有效。它的问题是，CoreMark 中存在一批稳定 taken 的前向条件分支。若所有前向条件分支都预测 not-taken，这些分支会在 EXU 阶段触发实际跳转修正，造成前端 flush 和 fetch redirect。

## 3. 统计方法

为了避免凭感觉添加静态特例，本轮先在 testbench 中加入分支 profile 统计。统计只存在于 `tb_top.sv`，不参与 Vivado 综合。

统计入口位于 EXU/BRU 可见的真实分支信息:

| 统计项 | 来源/含义 |
| --- | --- |
| `exu_req_bjp` | 当前 EXU 请求是 branch/jump 类 |
| `exu_bjp_cond` | 条件分支，不含 `JAL/JALR` |
| `exu_bjp_taken` | BRU 真实比较结果 |
| `exu_bjp_pred` | 前端是否把该条件分支预测为 taken |
| `exu_bjp_rollback` | 预测 taken 但实际不 taken 时的回退 |
| `exu_bjp_backward` | 执行级目标地址小于 fall-through PC |
| `exu_bjp_beq/bne/blt/bltu/bge/bgeu` | 条件分支类型 |

最终输出三类统计:

```text
BRANCH_METRIC
BRANCH_PROFILE
BRANCH_FWD_PROFILE
```

注意: `pred_rollback` 不是完整的分支误预测计数。当前 BRU 中:

```text
pred_rollback = is_pred_branch_i & req_bjp_i & ~branch_cond
jump_flag     = (branch_cond & ~is_pred_branch_i) | sys_op_fence_i | pred_rollback
```

因此:

- 预测 taken 但实际 not-taken，会进入 `pred_rollback`。
- 预测 not-taken 但实际 taken，不计入 `pred_rollback`，但仍通过 `jump_flag` 做跳转修正。

所以评估静态策略时不能只看 `rollback`，还要把“未预测 taken 但实际 taken”的前向分支一起考虑。

## 4. Baseline Profile

在后向 taken、前向 not-taken 的 baseline 下，CoreMark 结果:

| 指标 | 数值 |
| --- | --- |
| CoreMark | `315.020161` |
| Total ticks | `317458` |
| 条件分支总数 | `57921` |
| 条件分支 taken | `33531` |
| 预测 taken 数 | `23055` |
| `pred_rollback` | `4521` |
| 前向条件分支 | `34866` |
| 前向 taken | `10517` |
| 后向条件分支 | `23055` |
| 后向 taken | `18534` |

方向维度:

| 方向 | taken/total | taken 率 | 结论 |
| --- | ---: | ---: | --- |
| 后向 | `18534/23055` | `80.39%` | 适合预测 taken |
| 前向 | `10517/34866` | `30.16%` | 整体不适合全部预测 taken |

前向分支按类型拆分:

| 前向类型 | taken/total | taken 率 | 策略判断 |
| --- | ---: | ---: | --- |
| `BEQ` | `4820/26418` | `18.25%` | 保持 not-taken |
| `BNE` | `1569/1984` | `79.08%` | 预测 taken |
| `BLT` | `127/278` | `45.68%` | 保持 not-taken |
| `BLTU` | `217/695` | `31.22%` | 保持 not-taken |
| `BGE` | `451/1245` | `36.22%` | 保持 not-taken |
| `BGEU` | `3333/4246` | `78.50%` | 预测 taken |

这个 profile 给出两个关键信号:

- 不能把所有前向分支都预测 taken，因为前向整体 taken 率只有约 `30.16%`。
- 前向 `BNE` 和 `BGEU` 与其他前向分支明显不同，taken 率接近后向分支，适合作为静态特例。

## 5. 策略推导

### 5.1 不选择 all-forward-taken

如果把所有前向分支都预测 taken，前向 `BEQ` 会成为最大负担。

`BEQ` 前向分支:

```text
taken/total = 4820/26418
not_taken   = 21598
```

也就是说，预测前向 `BEQ` taken 会额外制造约 `21598` 次 predicted-taken rollback，远大于节省的 `4820` 次 actual-taken redirect。

因此 all-forward-taken 不是合理策略。

### 5.2 不选择按有符号比较族一刀切

`BLT/BLTU/BGE` 的前向 taken 率分别约为:

```text
BLT  = 45.68%
BLTU = 31.22%
BGE  = 36.22%
```

这些类型没有明显超过 50%，而且加入它们会增加 predicted-taken rollback。它们不适合作为当前 CoreMark/no-DBPU 的静态 taken 特例。

### 5.3 选择前向 BNE

前向 `BNE`:

```text
taken/total = 1569/1984
taken_rate  = 79.08%
not_taken   = 415
```

收益/代价非常明确:

- 节省约 `1569` 次 actual-taken redirect。
- 新增约 `415` 次 predicted-taken rollback。
- 净收益明显。

### 5.4 选择前向 BGEU

前向 `BGEU`:

```text
taken/total = 3333/4246
taken_rate  = 78.50%
not_taken   = 913
```

收益/代价同样明确:

- 节省约 `3333` 次 actual-taken redirect。
- 新增约 `913` 次 predicted-taken rollback。
- 净收益明显。

### 5.5 分支修正 proxy

因为 `pred_rollback` 不覆盖“预测 not-taken 但实际 taken”的分支修正，这里使用一个简单 proxy 估算策略收益:

```text
branch_fix_proxy =
    predicted_taken_but_not_taken
  + predicted_not_taken_but_taken
```

baseline 后向 taken 策略:

```text
backward_not_taken = 23055 - 18534 = 4521
forward_taken      = 10517
proxy_baseline     = 4521 + 10517 = 15038
```

增强静态策略:

```text
backward_not_taken          = 4521
forward_bne_not_taken       = 1984 - 1569 = 415
forward_bgeu_not_taken      = 4245 - 3333 = 912
other_forward_taken_left    = 10518 - 1569 - 3333 = 5616
proxy_enhanced              = 4521 + 415 + 912 + 5616 = 11464
```

近似改善:

```text
15038 - 11464 = 3574 fewer branch fixes
3574 / 15038  = 23.77%
```

这不是周期级精确模型，因为不同分支修正的代价可能受流水线状态、stall、fetch 时机影响；但它很好解释了为什么 `pred_rollback` 绝对值上升时，CoreMark 仍然提升。

## 6. 最终静态预测设计

最终策略:

```text
predict_taken = is_branch && (is_backward || is_forward_bne || is_forward_bgeu)
```

其中:

```text
is_backward     = B-type immediate sign bit is 1
is_forward_bne  = !is_backward && funct3 == BNE
is_forward_bgeu = !is_backward && funct3 == BGEU
```

完整行为:

| 指令类型 | 预测行为 |
| --- | --- |
| 后向 `BEQ/BNE/BLT/BLTU/BGE/BGEU` | taken |
| 前向 `BNE` | taken |
| 前向 `BGEU` | taken |
| 前向 `BEQ/BLT/BLTU/BGE` | not-taken |
| `JAL` | taken |
| `JALR` | not predicted in IF |
| 非控制流指令 | not-taken |

## 7. RTL 实现

修改集中在 `sbpu.sv`。新增 `funct3` 解码:

```systemverilog
wire [2:0] funct3 = inst_i[14:12];
wire inst_branch_bne = (funct3 == 3'b001);
wire inst_branch_bgeu = (funct3 == 3'b111);
```

用 B-type 立即数符号判断分支方向:

```systemverilog
wire inst_branch_backward = inst_b_type_imm[`INST_ADDR_WIDTH-1];
wire inst_branch_forward_likely =
    !inst_branch_backward & (inst_branch_bne | inst_branch_bgeu);
```

最终预测条件:

```systemverilog
wire is_pred_branch =
    inst_valid_i & inst_type_branch &
    (inst_branch_backward | inst_branch_forward_likely);
```

预测地址仍沿用原始逻辑:

- 条件分支: `pc_i + inst_b_type_imm`
- `JAL`: `pc_i + inst_j_type_imm`
- 默认: `pc_i + 4`

`JALR` 仍不预测，因为 IF 阶段没有源寄存器值，强行预测会引入错误目标或额外结构。

## 8. 面积和时序影响

该策略的硬件成本很小:

- 一个 `funct3` wire。
- 两个 branch 类型比较。
- 一个方向判断。
- 一个小 OR/AND 组合。

没有新增:

- RAM。
- CAM。
- 饱和计数器。
- 全局历史寄存器。
- 更新队列。
- 多端口读写路径。
- 预测训练反馈路径。

Vivado 综合结果:

| 项目 | 结果 |
| --- | --- |
| `synth_design` | completed successfully |
| Errors | `0` |
| Synthesis critical warnings | `0` |
| Core LUT | `4894 / 5000` |
| Setup WNS | `-1.225ns` |
| Setup TNS | `-230.030ns` |
| Setup failing endpoints | `468` |
| Hold WHS | `0.048ns` |
| Hold failing endpoints | `0` |

当前 top setup path:

| 项目 | 内容 |
| --- | --- |
| Source | `u_core/u_dispatch/u_dispatch_pipe/rs2_rdata_ff/qout_r_reg[0]/C` |
| Destination | `u_core/u_dispatch/u_dispatch_pipe/div_op2_ff/qout_r_reg[16]/D` |
| Data Path Delay | `11.075ns` |
| Logic Levels | `26` |

结论:

- 新静态分支预测没有成为新的关键路径。
- 剩余关键路径仍在 dispatch 内部的 operand/HDU/wait/div 操作数链路。
- no-DBPU 分支的面积预算仍然通过。

## 9. 性能验证

增强静态策略后的 CoreMark:

| 指标 | 数值 |
| --- | --- |
| `Iterations/Sec` | `326.064273` |
| `Total ticks` | `306793` |
| `CYCLES` | `377137` |
| `INSTS` | `319575` |
| `IPC` | `0.8474` |
| `crcfinal` | `0xe714` |

分支 profile:

| 指标 | 数值 |
| --- | --- |
| branch/jump total | `68872` |
| conditional branches | `57920` |
| taken | `33532` |
| predicted taken | `29284` |
| `pred_rollback` | `5848` |
| `JAL` | `6472` |
| `JALR` | `4480` |
| forward branches | `34865` |
| forward taken | `10518` |
| backward branches | `23055` |
| backward taken | `18534` |

前向类型 profile:

| 前向类型 | taken/total | taken 率 | 最终策略 |
| --- | ---: | ---: | --- |
| `BEQ` | `4820/26418` | `18.25%` | not-taken |
| `BNE` | `1569/1984` | `79.08%` | taken |
| `BLT` | `127/278` | `45.68%` | not-taken |
| `BLTU` | `217/695` | `31.22%` | not-taken |
| `BGE` | `452/1245` | `36.31%` | not-taken |
| `BGEU` | `3333/4245` | `78.52%` | taken |

ISA smoke:

| Test | Result | Cycles | Insts | IPC |
| --- | --- | ---: | ---: | ---: |
| `rv32ui-p-jalr` | PASS | `265` | `160` | `0.6038` |
| `rv32ui-p-add` | PASS | `726` | `478` | `0.6584` |
| `rv32ui-p-lw` | PASS | `527` | `321` | `0.6091` |
| `rv32ui-p-sw` | PASS | `854` | `533` | `0.6241` |
| `rv32ui-p-beq` | PASS | `446` | `310` | `0.6951` |
| `rv32mi-p-csr` | PASS | `283` | `177` | `0.6254` |
| `rv32um-p-mul` | PASS | `717` | `472` | `0.6583` |
| `rv32um-p-div` | PASS | `430` | `147` | `0.3419` |

CoreMark 的 `ERROR! Must execute for at least 10 secs` 是单次迭代运行时间不足 10 秒的 benchmark 有效性提示；CRC 正确，不是功能错误。

## 10. 与动态预测实验的边界

实验中尝试过 128-entry BHT 动态方向预测:

| 方案 | CoreMark | Core LUT | 结论 |
| --- | ---: | ---: | --- |
| 后向 taken baseline | `315.020161` | 约 `4898` | 面积通过，性能不足 325 |
| 128-entry BHT | 约 `336.75` | 约 `5397` | 性能更高，但面积超预算 |
| 后向 + 前向 `BNE/BGEU` | `326.064273` | `4894` | 面积通过，性能达标 |

BHT 的结果证明动态预测有性能潜力，但它不适合当前 no-DBPU 分支目标。静态策略的价值在于:

- 保留低面积特征。
- 没有训练路径。
- 不引入前端状态一致性问题。
- 不把动态预测器验证复杂度带入 no-DBPU 分支。
- 能达到本阶段 `325+` 的性能目标。

## 11. Dhrystone 通用性检查

为了检查该策略是否只是 CoreMark 特化，本轮加入了 bare-metal Dhrystone 跑法:

```sh
make dhrystone DUMPWAVE=0 DHRY_ITERS=10000
```

Dhrystone 来源为仓库根目录的 `benchmark-dhrystone-master.zip`，接入后保留原始 `dhry_1.c`、`dhry_2.c`、`dhry.h` 和 RISC-V `strcmp.S`，并做了 Alkaid bare-metal 适配:

- 使用 `get_cycle_value()` 读取 cycle CSR 计时。
- 使用静态 `Rec_Type` 对象替代 `malloc()`，避免堆依赖。
- 输出 `DHRYSTONE_METRIC`，方便脚本抓取跑分。
- 程序返回后进入原有 done loop，由 testbench 打印 `PERF_METRIC` 和 `BRANCH_*` profile。

### 11.1 A/B 结果

| 策略 | Dhrystone/s | benchmark cycles | TB total cycles | IPC | `pred_rollback` |
| --- | ---: | ---: | ---: | ---: | ---: |
| 后向 taken baseline | `275478` | `3630043` | `3727476` | `0.7281` | `23994` |
| 后向 + 前向 `BNE/BGEU` | `246910` | `4050043` | `4147311` | `0.6544` | `164090` |

相对 baseline:

- benchmark cycles 增加约 `11.57%`。
- Dhrystone/s 下降约 `10.37%`。
- TB total cycles 增加约 `11.26%`。
- `pred_rollback` 从 `23994` 增加到 `164090`。

### 11.2 Dhrystone 分支 profile

Dhrystone 10k baseline 的前向条件分支 profile:

| 前向类型 | taken/total | taken 率 | 对当前策略的含义 |
| --- | ---: | ---: | --- |
| `BEQ` | `21760/85506` | `25.45%` | 不适合预测 taken |
| `BNE` | `62/130103` | `0.05%` | CoreMark 特例在此完全反向 |
| `BLT` | `0/7` | `0.00%` | 样本很少 |
| `BLTU` | `64/155` | `41.29%` | 不适合预测 taken |
| `BGE` | `10009/10018` | `99.91%` | Dhrystone 特化热点 |
| `BGEU` | `94/10144` | `0.93%` | CoreMark 特例在此完全反向 |

这与 CoreMark profile 明显冲突:

| 类型 | CoreMark 前向 taken 率 | Dhrystone 前向 taken 率 |
| --- | ---: | ---: |
| `BNE` | `79.08%` | `0.05%` |
| `BGEU` | `78.52%` | `0.93%` |
| `BGE` | `36.31%` | `99.91%` |

### 11.3 结论

`后向 + 前向 BNE/BGEU` 不是通用静态预测规律，而是 CoreMark profile 驱动的低面积特化策略。

对 no-DBPU 分支有两个可选定位:

- 若当前目标是 CoreMark `325+`，该策略成立，因为它以极小面积换到了明确 CoreMark 收益。
- 若目标是更通用的 benchmark/应用集合，baseline BTFNT 更稳，至少不应该无条件加入 `BNE/BGEU` 前向 taken。

更通用的低面积方向不是继续堆更多 `funct3` 特例，而是:

- 保留 BTFNT 作为 conservative default。
- 把 workload-specific 静态特例做成可配置 profile。
- 对 benchmark 集合统计后再决定是否启用某个前向类型。
- 真正需要跨 workload 泛化时，转到动态预测分支，用 BHT/BTB/TAGE 解决 PC 和历史相关性。

## 12. 设计经验

- 静态预测不应该只按方向判断。方向加 branch 类型可以显著提高启发式质量。
- 前向分支整体 taken 率低，不代表所有前向类型都应该 not-taken。
- `BNE/BGEU` 在 CoreMark 中呈现高 taken 率，适合作为低成本特例。
- Dhrystone 证明 `BNE/BGEU` 前向 taken 并不通用；同一 `funct3` 在不同 workload 上可能完全反向。
- 若只用静态信息，BTFNT 仍是更保守的通用 baseline。
- `BEQ` 在前向分支中数量最大但 taken 率低，错误地预测 taken 会吞掉收益。
- `pred_rollback` 不是总误预测数，分析时必须同时考虑实际 taken 但未预测 taken 的跳转修正。
- no-DBPU 的边界要清晰。动态预测器可以作为独立分支推进，不应该混入面积优先版本。
- testbench-only profile 很有价值。它不会影响综合面积，却能快速指导低成本微结构选择。
- 达标后不要继续堆静态特例。每加一个特例都应该有 workload profile 支撑。

## 13. 后续建议

短期建议:

- 若目标仍是 CoreMark 分数，保留当前 `BNE/BGEU` 特例。
- 若目标切到通用 benchmark 集，建议回到 BTFNT baseline 或加入可配置 profile 开关。
- 保留 `BRANCH_*` profile 输出，用于后续 workload 对比。
- 如果新 workload 的前向类型分布变化，应重新评估 `BNE/BGEU` 特例是否仍成立。

不建议在 no-DBPU 分支继续加入:

- BHT。
- BTB。
- TAGE。
- RAS。
- loop predictor。
- 大量按 PC 或历史索引的预测状态。

下一阶段更值得投入的方向:

- dispatch wait-slot operand 更新路径拆分。
- HDU/wait/div operand 选择链收敛。
- 分支 flush/rollback 对 dispatch operand mux 的扇出收敛。
- 动态分支预测在独立分支中继续评估面积/性能曲线。
