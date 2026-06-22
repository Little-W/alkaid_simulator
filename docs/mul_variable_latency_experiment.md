# MUL Variable Latency Experiment

Last updated: 2026-06-20

本文档记录本轮乘法器优化实验。目标是在不恢复 `32x32` 宽组合乘法器的前提下，验证“流水线吞吐是否真的被 workload 用上”，并尝试用状态式可变延时、低位快速路径和 EXU 内部输入缓冲改善 CoreMark/Dhrystone 的乘法相关停顿。

## Background

此前三周期分段流水 MUL 的问题不是功能错误，而是吞吐利用率偏低:

- CoreMark 中 MUL 请求约 `9756` 次，back-to-back accept 只有几十次量级。
- Dhrystone 中 MUL 请求约 `10014` 次，back-to-back accept 只有个位数。
- 这意味着多级流水的“每周期接收一条”能力大多没有变成实际性能，反而保留了固定延迟和更多状态寄存器。

同时必须遵守既有乘法器规则:

- 不能用 `32x32` 组合乘法器恢复低位 MUL 单周期性能。
- RV64 不能增加单个乘法器复杂度，仍需保持 `16x16` 分段。
- MUL 逻辑统一留在 `mul.sv` / `exu_mul.sv`，ALU 中不重新引入 MUL。

## Design

### Variable-Latency MUL State Machine

`mul.sv` 从固定流水改成三态状态机:

| 状态 | 作用 |
| --- | --- |
| `ST_IDLE` | 接收新请求；低位快路径可直接产生结果 |
| `ST_ROW` | RV64 slow path 对 16 个 partial product 做 row sum |
| `ST_RESULT` | 归约 partial product / row sum，并输出最终结果 |

新增 `ready_o`，由 `exu_mul.sv` 根据乘法器是否可接收来决定是否把当前请求送入 MUL。

### Low Fast Path

低位快速路径只计算结果低 32 位，使用三个 `16x16` partial product:

```text
p00 = a[15:0]  * b[15:0]
p01 = a[15:0]  * b[31:16]
p10 = a[31:16] * b[15:0]
low32 = {p00[31:16] + p01[15:0] + p10[15:0], p00[15:0]}
```

适用范围:

- RV32 `MUL`
- RV64 `MULW`

RV64 `MUL` 不走低位快路径，因为它需要低 64 位，不能退化成更宽组合乘法。

### High/Slow Path

高位类操作仍使用 `16x16` 分段:

- RV32 `MULH/MULHU/MULHSU`: 接收后保存 4 个 partial product，下一拍在 `ST_RESULT` 输出。
- RV64 slow path: 接收后保存 16 个 partial product，`ST_ROW` 做 row sum，再到 `ST_RESULT` 输出。

这保留了 RV64 时序边界，避免形成 `64x64` 或宽组合归约关键路径。

### EXU MUL Input Buffer

`exu_mul.sv` 增加一项请求缓冲:

- 当 MUL 忙且缓冲为空时，当前 MUL 请求先被 EXU 内部捕获，dispatch 可继续前进。
- 当缓冲已有请求且 MUL ready 时，缓冲请求发出，同时可接住当前新请求。
- 只有“缓冲满且 MUL 仍不可接收”时才对 EXU 发出 stall。

这里是 EXU 内部缓冲，不是把结果送回 dispatch 的前递，也不是 WBU-to-GPR 组合前递。

## Validation

### ISA Smoke

| Test | Result | Cycles | IPC |
| --- | --- | ---: | ---: |
| `rv32um-p-mul XLEN=32` | PASS | `641` | `0.7363` |
| `rv64um-p-mul XLEN=64` | PASS | `700` | `0.6771` |

### CoreMark

Command:

```sh
env CCACHE_DISABLE=1 make coremark XLEN=32
```

Result:

- `Iterations/Sec = 327.980688`
- `Total ticks = 304930`
- Internal `PERF_METRIC: CYCLES=366701 INSTS=319594 IPC=0.8715`
- `MUL_METRIC: req=9756 accept=9756 b2b=85 result=9756 wb_stall=0 buffer=0`
- `WBU_METRIC: mul_alu_conflict=7218 mul_lsu_conflict=1080 mul_fifo=8298 alu_fifo=9022`

Compared with the earlier low-path experiment, CoreMark improves from about `327.430846` to `327.980688`. The improvement is real but still below the `330+` target.

### Dhrystone

Command:

```sh
env CCACHE_DISABLE=1 make -B dhrystone XLEN=32 DHRY_ITERS=10000 SIM_OPTIONS_COMMON=+define+DISABLE_TIMEOUT
```

Result:

- `DHRYSTONE_METRIC: RUNS=10000 CYCLES=3540079 DPS=282479`
- Internal `PERF_METRIC: CYCLES=3621209 INSTS=2714004 IPC=0.7495`
- `MUL_METRIC: req=10014 accept=10014 b2b=3 result=10014 wb_stall=0 buffer=0`
- `WBU_METRIC: mul_alu_conflict=10004 mul_lsu_conflict=0 mul_fifo=10004 alu_fifo=20008`

The Dhrystone result also confirms that MUL pipeline throughput is barely used in this workload.

## Negative Experiment

Tried changing WBU ordinary same-cycle priority from ALU-first to MUL-first:

- MUL FIFO pushes decreased.
- ALU FIFO pushes increased sharply.
- CoreMark internal cycles changed from `366701` to `366708`, so there was no performance win.

Conclusion: keep ALU-first ordinary writeback priority. MUL already has FIFO buffering; delaying high-frequency ALU writeback is more expensive than delaying MUL commit by one cycle.

## Lessons

- The old MUL pipeline mostly behaved like a latency machine for CoreMark/Dhrystone because back-to-back MUL issue is rare.
- A variable-latency state machine can recover useful low-MUL latency without adding a forbidden `32x32` combinational multiplier.
- The remaining CoreMark gap is not only MUL execution latency. WBU conflicts and dispatch wait/raw stalls still dominate after the low path is shortened.
- Early MUL result forwarding to dispatch/wait-slot already helps RAW dependencies, but WAW/commit-id release cannot be moved ahead of WBU without a safer generation or result/commit split.
- CoreMark-specific branch static specialization should not be combined with this result by default; Dhrystone branch profile shows it is not generic.

## Next Steps

- Use this checkpoint as the MUL baseline before trying BHT capacity, lightweight dynamic branch, or wait-slot changes.
- If optimizing MUL further, prefer measured high-op fast paths using `16x16` partials and avoid broadening the accept-to-result timing path blindly.
- If optimizing beyond MUL, inspect dispatch wait-slot and WBU/scoreboard interaction; the easy MUL latency win is mostly consumed.
- Run Vivado on `/home/etc/FPGA/jichuangsai/alioth_soc` after selecting a final RTL candidate.
