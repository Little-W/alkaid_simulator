# OoO-lite Dual-Issue Iteration Log

## 2026-06-30: 自研重窗口 OoO 双发射快照

### 背景

优化方向已经从早期小步 OoO-lite 调优，推进到 Alkaid 自研重窗口乱序双发射架构。阶段目标仍然是约 `4.5 CoreMark/MHz`。本检查点用于记录暂停性能优化前的已验证 RTL 状态，并作为后续文档化和 git 分类提交的依据。

### 已实现架构

- 2-wide RV32 fetch/decode/dispatch 路径。
- 64-bit fetch beat，可覆盖两条 RV32 指令。
- 自研前端预测结构：
  - 512 set、2-way BTB。
  - 4096 项 2-bit BHT。
  - speculative fetch history 与 RAS 元数据。
  - commit 顺序分支上下文学习。
- `branch_context.sv` 按 ROB id 保存 execute 阶段写入的最终分支上下文，并按 commit 顺序 drain learn event。
- 重窗口后端配置：
  - `COMMIT_ID_WIDTH=7`.
  - 128 个 commit-id scoreboard 槽。
  - 128-entry ROB。
  - 128 个物理/重命名寄存器项。
  - 64-entry IQ。
  - 64-entry LQ。
  - 64-entry SQ。
  - 32 个 branch checkpoint。
- 双整数 ALU，单 LSU，单 MUL，单 DIV。
- Store queue 通过顺序 ROB commit 授权后 drain。
- Load 不再全局等待 `store_pending_q`，只在存在真实 older-store hazard 时等待。
- 早期 Alkaid LSU hot-cache 实验不属于当前架构方向，当前保持关闭；timed run 中 `hot_hit=0`。

### 已验证 CoreMark 结果

命令：

```text
make coremark DUMPWAVE=0
```

CRC：

```text
crclist   = e714
crcmatrix = 1fd7
crcstate  = 8e3a
crcfinal  = e714
```

指标：

```text
Total ticks      : 234469
Iterations/Sec   : 426.912568
Total cycles     : 287028
Instructions     : 220206
IPC              : 0.7672
Estimate @100MHz : 348.3981 CoreMark
```

计时区间细节：

```text
TIMED_REGION_METRIC: cycles=234468 issue_cur=164412 qstall=24614 raw=78258
TIMED_QSTALL_METRIC: raw=12677 waw=0 barrier=6 nonqueue=2340
TIMED_LOAD_RAW: q_alu=421 q_mem=5863 q_bjp=3845 lsu_byp_alu=1240 lsu_byp_bjp=3364
TIMED_BRANCH_METRIC: total=49448 cond=43127 pred=27167 rollback=1364
DP_MIRROR_METRIC: full_rob=906 full_iq=5 full_lq=0 full_sq=0 max_rob=128 max_iq=64 max_lq=34 max_sq=47 max_br=18
```

短 CoreMark 回归仍会打印官方 10 秒有效性提示；这是 `ITERATIONS=1` 的预期现象。当前架构回归以 CRC 一致作为正确性判断。

### 与前序检查点对比

- 96/96/SQ48 已验证快照：
  `ITERATIONS_PER_SEC_AT_100MHZ=347.5613`.
- 移除全局 store-pending load 阻塞后：
  `ITERATIONS_PER_SEC_AT_100MHZ=348.1943`.
- 当前 128/128/SQ64 重窗口快照：
  `ITERATIONS_PER_SEC_AT_100MHZ=348.3981`.

重窗口降低了 ROB-full 压力，但分数提升很小。这说明剩余性能差距不能靠单纯扩大窗口解决。

### 当前瓶颈

- load 依赖消费者：
  `TIMED_LOAD_RAW q_mem=5863 q_bjp=3845`.
- 分支恢复：
  `TIMED_BRANCH_METRIC rollback=1364`.
- legacy commit-id scoreboard 和 WBU latest-write scan 已扩大到 128 entry，后续可能成为 Vivado 时序压力。
- LSU 已具备 LQ/SQ 顺序约束，但还缺少完整 load replay、hazard prediction 和 dedicated DCache 路径。

### 已停止实验

曾启动过 24-bit fetch-history 实验。用户要求暂停性能优化后，该实验已中断，未纳入验证快照。当前检查点保留最近完成 CoreMark 验证的 12-bit history 状态。

### 文档化之后的后续工作

1. 将宽 legacy dependency scoreboard 拆成更窄的物理寄存器依赖表。
2. 为 load-use 链条加入 load replay 或 reschedule 支持。
3. 从干净工作区重新验证 24-bit GHR。
4. 评估 dedicated DCache 或 SRAM-hit speculation，不恢复旧 hot-cache 实验。
5. 在继续增加宽 CAM 或大 fanout 结构前先跑 Vivado timing。

## 2026-06-28: Iteration 1 - Expand Producer Tags and Add RS Scaffold

Branch: `ooo_lite_dual_issue_4p2`

### RTL Changes

- Default `COMMIT_ID_WIDTH` is now `3`, so the existing commit-id scoreboard can track 8 producer slots.
- Added override-friendly config macros:
  - `COMMIT_ID_WIDTH`
  - `OOO_RS_DEPTH`
  - `OOO_CQ_DEPTH`
- Parameterized `hdu.sv` scoreboard depth as `1 << COMMIT_ID_WIDTH`.
- Replaced hardcoded 4-slot free-id and RAW dependency encoders with parameterized loops.
- Added compile-clean `dispatch_rs.sv` scaffold:
  - 8-entry default depth.
  - valid/control reset only; payload is not reset.
  - tag-based two-port wakeup.
  - oldest-ready select using compact age.
  - single enqueue / single issue first, ready for dispatch integration.

### Verification

- `git diff --check`: pass.
- `make alkaid XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0`: pass.
- `make alkaid_test XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=0 DUMPWAVE=0`: pass.
- `rv32ui-p-add`: `TEST_PASS`.
- `rv32um-p-mul`: `TEST_PASS`.
- CoreMark RV32IM simulation completed and produced the same one-iteration metric profile as the baseline.  The harness still prints the expected official-validity warning / error text because this is not a 10-second official CoreMark run.

### CoreMark Metrics

Current CoreMark timed-region result is unchanged from the pre-dual-issue baseline:

```text
Total ticks      : 340563
Program cycles   : 401220
Program insts    : 320124
Program IPC      : 0.7979
CoreMark/MHz     : 2.937
TIMED qstall     : 39325
TIMED raw        : 31744
TIMED bywait     : 7338
TIMED load->BJP  : q_bjp=13806, lsu_byp_bjp=17123
TIMED branch rb  : 1642
```

Conclusion:

- 8 producer slots are functionally safe but do not move CoreMark by themselves.
- The current one-entry wait queue and single-issue execute boundary remain the real performance ceiling.
- Next useful work is to connect `dispatch_rs` as the replacement for the one-entry wait queue, first in single-issue mode, then add EX0/EX1 dual issue.

### Next Iteration Plan

1. Feed blocked uops into `dispatch_rs` instead of the single wait slot.
2. Keep issue width at 1 and verify CoreMark / ISA tests.
3. Move wakeup from ad hoc wait-entry logic into RS tag wakeup.
4. Preserve existing EXU bypass bank boundaries.
5. Add resource class bits to RS select, still issuing one uop per cycle.
6. Only after single-issue RS is stable, split issue toward EX0 and EX1.

## 2026-06-28: Iteration 2 - Conservative Branch Wait Capture

### Context

The current EXU already has a second integer ALU sidecar, while LSU/MUL/DIV
remain single-copy resources. CoreMark metrics showed EXU structural conflicts
were not the main limiter:

```text
CoreMark/MHz     : 2.084
Timed cycles     : 398364
TIMED_QSTALL     : raw=15037 bywait=9384 nonqueue=41195 waitfull=3618
TIMED_LOAD_RAW   : q_bjp=13810 cap_mem=8116 lsu_byp_bjp=17123
```

### RTL Changes

- Allowed conditional branches blocked by RAW hazards to enter the existing
  one-entry wait queue.
- Preserved branch prediction metadata in the wait entry:
  `is_pred_branch`, `is_pred_jalr`, and `pred_target`.
- Expanded wait-entry bypass eligibility so queued branches can consume ALU,
  LSU, and MUL wakeup/bypass tags.
- Kept recovery simple and precise for the current core by blocking younger
  instructions from passing a queued barrier/branch.
- Connected real wait-branch signals into the Verilator performance probe.
- Tried a 16-slot commit-id window and a 4-entry RAS; both were not retained
  because they did not improve CoreMark.

### Verification

- Focus tests passed:
  `rv32ui-p-add`, `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-lw`,
  `rv32ui-p-st_ld`, `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed: `50/50`.
- CoreMark CRCs matched the expected one-iteration values. The benchmark still
  reports the official 10-second runtime warning as an error string.

### CoreMark Metrics

```text
CoreMark/MHz     : 2.111
Timed cycles     : 393078
Program cycles   : 473609
Program insts    : 290909
Program IPC      : 0.6142
TIMED_QSTALL     : raw=799 bywait=15326 nonqueue=33032 waitfull=9749
TIMED_LOAD_RAW   : q_bjp=4 cap_bjp=15900 cap_mem=8322 lsu_byp_bjp=17123
```

Conclusion:

- The branch-wait path is correct and gives a small positive CoreMark result.
- It removes nearly all load-to-branch queue stalls, but pressure moves to the
  single wait entry (`waitfull`) and conservative branch ordering (`bywait`).
- The next real performance step is not more EXU units; it is a small
  enqueue-time tagged RS/CQ path so multiple waiting uops can coexist without
  losing producer information.

## 2026-06-28: Iteration 3 - Enqueue-Time Tagged Wait Slot

### Context

The one-entry wait queue still allocated the producer commit-id when the waiting
uop finally issued. That made the current wait slot a special case and blocked a
clean migration to a real reservation station, where producer tags must be known
at enqueue time.

### RTL Changes

- Added `wait_commit_id` so the existing wait slot captures its producer tag at
  enqueue time.
- Split HDU allocation from WBU allocation:
  - HDU now sees a queued producer as soon as it enters the wait slot.
  - WBU still allocates latest-write tracking only when the uop actually issues.
- Added an explicit HDU ALU-bank wake path for preallocated wait ALU uops.
  This prevents a queued ALU producer from being treated as bypass-ready before
  it has really issued.
- Tightened queued-uop WAW safety by requiring no live WAW match before enqueue.
- Preserved flush rollback for a killed queued producer.
- Added commit-id payload support to `dispatch_rs.sv`, preparing the small RS to
  carry enqueue-time tags instead of recreating tags at issue.

### Verification

- Verilator compile passed.
- Focus tests passed:
  `rv32ui-p-add`, `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-lw`,
  `rv32ui-p-st_ld`, `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed: `50/50`.
- CoreMark CRCs matched the expected one-iteration values. The benchmark still
  reports the official 10-second runtime warning as an error string.

### CoreMark Metrics

```text
CoreMark/MHz     : 2.112
Timed cycles     : 393027
Program cycles   : 473528
Program insts    : 290909
Program IPC      : 0.6143
TIMED_QSTALL     : raw=22014 bywait=16355 nonqueue=13613 waitfull=23188
TIMED_LOAD_RAW   : q_bjp=12306 cap_bjp=15900 cap_mem=14039 lsu_byp_bjp=17123
```

Conclusion:

- Functionality is still clean after moving the wait slot to enqueue-time tags.
- CoreMark is essentially flat versus Iteration 2, which is expected because the
  waiting capacity is still one entry.
- The dominant next bottleneck is now explicit: `waitfull` is high enough that a
  multi-entry RS should be the next connected RTL change, not more EXU units.

## 2026-06-28: Iteration 4 - Two-Entry Wait Prototype

### Context

Iteration 3 showed high `waitfull`, so this pass tested whether a second tagged
wait entry could reduce queue pressure before wiring a full reservation station.
The current EXU remains an asymmetric dual-issue structure:

- Two integer ALUs are present (`u_alu` and `u_alu1`).
- LSU, MUL, DIV, BRU, and CSR are still single-copy resources.
- Lane1 MEM/MUL requests borrow the single LSU/MUL only when lane0 is not using
  that resource.

### RTL Changes

- Added a second enqueue-time tagged wait entry (`wait2_*`) with source-ready
  bits, producer ids, destination metadata, instruction payload, and branch
  prediction metadata.
- Added dependency and WAW checks against both waiting entries.
- Added shift logic so `wait2` can become the oldest wait entry when `wait`
  issues.
- Added commit wakeup handling for `wait2`, including same-cycle wake while
  shifting into the primary wait slot.
- Added explicit HDU flush-by-commit-id inputs so killed wait entries can clear
  their scoreboard producer state without relying only on FIFO pop order.
- Relaxed the first conservative version so non-barrier current instructions can
  still issue past a non-barrier `wait2` entry when dependency and WAW checks
  are clean.

### Verification

- Focus tests passed:
  `rv32ui-p-add`, `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-st_ld`, `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed: `50/50`.
- CoreMark CRCs matched the expected one-iteration values. The benchmark still
  reports the official 10-second runtime warning as an error string.

### CoreMark Metrics

```text
CoreMark/MHz     : 2.077
Timed cycles     : 401077
Program cycles   : 481395
Program insts    : 295447
Program IPC      : 0.6137
TIMED_QSTALL     : raw=21274 bywait=16972 nonqueue=37656 waitfull=3763
TIMED_LOAD_RAW   : q_alu=0 q_mem=16686 q_bjp=0 cap_alu=2370 cap_mem=14039
EXU pressure     : LSU input_full=4, MUL req=9756 accept=9756
WBU pressure     : mul_alu_conflict=7171, commit2=45076
```

Conclusion:

- The second wait entry is functionally viable but not yet a performance win.
- `waitfull` drops sharply, but the incomplete two-entry structure converts much
  of the pressure into `nonqueue` stalls because it still lacks a real
  multi-entry oldest-ready select path.
- EXU hard backpressure is not the dominant limiter in this run. The bigger
  issue is conservative dispatch around single LSU/MUL/BRU resources and
  ordered recovery.
- Keep the second ALU. Do not duplicate LSU/MUL yet. The next step should either
  connect the existing `dispatch_rs` skeleton as a real 4-8 entry oldest-ready
  queue, or revert this two-entry prototype if we need to preserve the Iteration
  3 performance baseline while implementing the RS properly.

## 2026-06-28: Iteration 5 - Two-Entry Select and Safer Pairing Relaxation

### Context

The first two-entry wait prototype reduced `waitfull` but still behaved mostly
like a FIFO. If the older wait entry was not ready, a ready younger entry in
`wait2` could not issue. CoreMark also showed many `nonqueue` stalls from
load-use memory consumers and a low effective dual-issue rate.

### RTL Changes

- Added a conservative two-entry select step:
  - `wait` still wins when ready.
  - `wait2` may issue first only when it is ready, non-barrier, and the older
    `wait` entry is also non-barrier/not ready.
  - Branch/store/CSR/SYS entries are not allowed to issue out of order from
    `wait2`.
- Added wait2 operand/bypass muxing for ALU, LSU, MUL, AGU-forward, prediction
  metadata, destination, and commit-id payloads.
- Updated HDU ALU-bank wakeup so a wait2 ALU producer can transition from
  enqueue-time allocated to issue-time executable state.
- Allowed RAW-blocked stores to enter the wait queue as conservative barriers.
  They still block younger instructions and only issue when ready.
- Enabled queued store-data (`rs2`) wakeup from ALU/LSU/MUL bypass sources.
- Relaxed lane1 pairing while an older wait exists, but only when:
  - the older wait entries are non-barriers,
  - the current lane has already passed dependency/order checks,
  - lane1 itself is not a store,
  - lane1 has no scoreboard RAW/WAW and no lane0 dependency.

### Verification

- Verilator compile passed.
- Focus tests passed:
  `rv32ui-p-add`, `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-ld_st`, `rv32ui-p-st_ld`, `rv32ui-p-sw`,
  `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed: `50/50`.
- CoreMark CRCs matched the expected one-iteration values. The benchmark still
  reports the official 10-second runtime warning as an error string.

### CoreMark Metrics

```text
CoreMark/MHz     : 2.090
Timed cycles     : 397985
Program cycles   : 478517
Program insts    : 295500
Program IPC      : 0.6175
TIMED_QSTALL     : raw=18085 bywait=14481 nonqueue=37163 waitfull=1508
TIMED_LOAD_RAW   : q_mem=16602 cap_mem=14102 lsu_byp_alu=4436 lsu_byp_bjp=17123
WBU commit2      : 45201
```

Comparison against the first two-entry prototype:

```text
Timed cycles     : 401077 -> 397985
Program cycles   : 481395 -> 478517
Program IPC      : 0.6137 -> 0.6175
TIMED waitfull   : 3763   -> 1508
WBU commit2      : 45076  -> 45201
```

Conclusion:

- The two-entry wait path now has real select behavior and safe additional
  lane1 pairing opportunities.
- This recovers part of the two-entry regression but still does not beat the
  Iteration 3 single-wait tagged baseline (`393027` timed cycles).
- The remaining blocker is architectural rather than an EXU unit count issue:
  `nonqueue` remains high and the current two-entry structure cannot absorb
  enough independent waiting uops.
- Next step: replace the ad hoc wait/wait2 path with a real 4-8 entry
  resource-classed RS using simple oldest-ready select. Keep the single LSU and
  single MUL for now; focus on issue select and queueability.

## 2026-06-28: Iteration 6 - Load WAW Queue Relaxation and Wait3 Experiment

### Context

Instrumentation showed a CoreMark timed-region load-use bottleneck where
RAW-blocked loads were not queueable because they also had a local wait-slot WAW.
The earlier same-destination load-chain assumption was false: the measured
condition was a broader load RAW plus queued WAW case.

### RTL Changes

- Relaxed dispatch queueability for RAW-blocked loads that have WAW only against
local wait entries and no HDU WAW/structural hazard.
- Kept the LSU bypass wakeup path for wait entries so load results can update
queued consumers without relying only on filtered WBU latest-state commits.
- Completed `dispatch_rs` multi-wakeup bookkeeping for wake2/3/4 on existing
entries, but did not connect it to the main dispatch path.
- Implemented an experimental third wait slot with FIFO down-shift, direct
ready select, fast bypass, AGU-forward support, and HDU flush-id plumbing.
- Defaulted the third wait slot off with `ENABLE_DISPATCH_WAIT3 = 1'b0` after
CoreMark showed a net regression. With the constant off, synthesis can prune the
experimental slot logic from the active path.

### Verification

- Verilator compile passed.
- Focus tests passed:
  `rv32ui-p-lw`, `rv32ui-p-ld_st`, `rv32ui-p-st_ld`, `rv32ui-p-add`,
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed: `50/50`.
- CoreMark CRCs matched the expected one-iteration values. The benchmark still
  reports the official 10-second runtime warning as an error string.

### CoreMark Metrics

Stable default path, wait3 disabled:

```text
CoreMark/MHz     : 2.117
Timed cycles     : 391862
Program cycles   : 472270
Program insts    : 295418
Program IPC      : 0.6255
TIMED_QSTALL     : raw=12095 bywait=14004 nonqueue=14919 waitfull=12116
TIMED_LOAD_RAW   : q_bjp=11068 cap_alu=2370 cap_mem=19636
LOAD_RAW_NONQUEUE: all timed nonqueue buckets = 0
```

Comparison against the prior stable two-entry result:

```text
Timed cycles     : 397396 -> 391862
Program IPC      : 0.6183 -> 0.6255
Load RAW nonqueue: 16602  -> 0
```

Wait3 experiment, enabled during testing:

```text
wait3 FIFO only  : timed=398892, IPC=0.6167
wait3 fast-ready : timed=397460, IPC=0.6188
```

Conclusion:

- The load WAW queue relaxation is a real win and should stay.
- Simply adding more wait slots is not automatically beneficial. It removes
  `waitfull` and load-branch qstall, but converts pressure into branch/order
  `bywait` and `wait_not_ready`, hurting CoreMark.
- `inst_reserve_stack` and `dispatch_rs` are not duplicates:
  `inst_reserve_stack` is a front-end/IDU instruction replay buffer, while
  `dispatch_rs` is a backend tag-wakeup reservation station skeleton.
- Next step should not be another ad hoc wait slot. Either add a real
  resource-classed RS with branch/order-aware select, or improve sidecar pairing
  and writeback conflicts while keeping the stable two-wait default.

## 2026-06-28: Iteration 7 - Sidecar Pairing Probe and MEM/MUL+ALU Pairing

### Context

The stable two-wait design was still well below IPC 1.0. Before widening more
queues, a dispatch-side probe was added to classify why the second issue lane
was not used in the CoreMark timed region.

Baseline sidecar data showed that lane1 had many candidate cycles but the main
gate required the primary instruction to be an ALU op:

```text
TIMED_LANE1_PAIR: opp=92935 accept=24808 opp_alu=54048 opp_mem=18993 opp_mul=4176
TIMED_LANE1_PAIR_REJECT:
  lane0_nonalu=34553 unsupported=10281 raw=10788 dep_lane0=12505
TIMED_CURRENT_SIDE_PAIR:
  opp=15535 accept=3567 unsupported=1556 cant_issue=9523 scoreboard_raw=889
```

### RTL Changes

- Added simulation-only sidecar pairing counters to `dispatch_perf_probe`.
  These counters are in the Verilator testbench bind module, not synthesizable
  core RTL.
- Added `lane1_primary_pair_supported` in dispatch:
  - keep existing current-ALU + lane1 ALU/MEM/MUL pairing;
  - allow older current plain MEM + younger lane1 ALU;
  - allow older current MUL + younger lane1 ALU;
  - still disallow branch + lane1, MEM + MEM, MUL + MUL, and LSU/MUL resource
    sharing combinations.
- Kept all existing same-cycle RAW/WAW checks, FIFO two-free check, sequential
  PC check, and lane0-to-lane1 dependency checks.

### Verification

- `git diff --check` passed.
- Verilator compile passed.
- Focus tests passed:
  `rv32ui-p-lw`, `rv32ui-p-ld_st`, `rv32ui-p-st_ld`, `rv32ui-p-add`,
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed after rebuilding the standard
  `PC_WRITE_TOHOST=1` simulator: `50/50`.
- CoreMark CRCs matched expected one-iteration values. The official 10-second
  runtime warning still appears as `Errors detected`.

### CoreMark Metrics

```text
CoreMark/MHz     : 2.164
Timed cycles     : 381723
Program cycles   : 462095
TIMED_QSTALL     : raw=12291 bywait=14266 nonqueue=16188 waitfull=12312
TIMED_LANE1_PAIR : opp=90583 accept=36562 opp_alu=53443 opp_mem=18952 opp_mul=4176
LANE1_REJECT     : lane0_nonalu=18714 unsupported=9621 raw=12584 dep_lane0=13102
CURRENT_SIDE_PAIR: opp=16351 accept=4046 cant_issue=9538 scoreboard_raw=889
WBU_METRIC       : mul_alu_conflict=6194 commit2=48510
```

Comparison against Iteration 6 stable default:

```text
Timed cycles       : 391862 -> 381723
CoreMark/MHz       : 2.117  -> 2.164
Lane1 accept       : 24808  -> 36562
WBU mul/ALU conflict: 7171  -> 6194
```

### Conclusion

- The MEM/MUL + ALU sidecar subset is a real, low-risk performance win and
  should stay.
- The next visible pairing blockers are remaining primary-lane unsupported
  cases, lane1 RAW, and lane0-to-lane1 dependencies.
- Branch + ALU and ALU + branch pairing still need a proper same-cycle recovery
  story before they are safe.
- Current-side wait+current pairing is still mostly blocked by `current_can_issue`;
  this should be inspected with finer counters before relaxing it.

## 2026-06-28: Iteration 8 - Lane1 RAW Bypass Probe and Architecture Contract Update

### Context

The user requirement was tightened from an ad hoc dual-issue prototype toward a
real small OoO backend.  The architecture document now requires the following
blocks, either as PRF-style OoO or as OoO-lite equivalents:

- RAT/RMT or equivalent dependency map.
- Free list or equivalent producer slot allocator.
- ROB / completion queue with in-order commit.
- Issue queue / reservation station with wakeup-select.
- PRF or operand-holding reservation station.
- Bypass/forwarding network.
- LQ/SQ.
- Branch checkpoint/recovery.

The preferred near-term implementation remains route B: scoreboard plus
operand-holding reservation station plus ROB.  Route A, PRF-style rename, is
documented as a later growth path if FPGA timing and area allow it.

### RTL Experiment

The visible CoreMark timed-region blocker after Iteration 7 was lane1 pairing
rejection:

```text
TIMED_LANE1_PAIR_REJECT: raw=17264 dep_lane0=14624 unsupported=10233
```

An experimental lane1 RAW bypass path was added through HDU -> dispatch -> EXU:

- HDU computed lane1 producer match tags and bypass source/bank controls.
- Dispatch carried lane1 bypass controls with the lane1 sidecar payload.
- `exu_bypass_bank` gained a second read port.
- EXU used the lane1 bypass data for ALU1 and lane1 MUL operands.

The broad version allowed ALU/LSU/MUL producer banks.  It passed the short ISA
smoke tests and full RV32UI/RV32UM regression, but CoreMark failed before the
timed region:

```text
PC stuck at        : 0x80005630
LSU ARADDR         : 0x00000065
Commit history head: 0x80005630 INST=0x0017c903
```

The experiment was then narrowed to ALU-only producer bypass.  CoreMark still
stuck at the same PC with the same invalid LSU address, which indicates the bug
is not just LSU/MUL producer timing.  The lane1 bypass select/data bundle is not
yet fully aligned with lane1 valid/stall/flush behavior.

### Retained RTL State

Lane1 RAW bypass is disabled again in HDU:

- lane1 RAW now waits, matching the previous safe behavior;
- the lane1 bypass ports and EXU read-port skeleton remain wired but dormant;
- future work can re-enable them after the lane1 issue register carries a
  single coherent operand bundle with valid/stall/flush replay semantics.

### Verification

- Verilator compile passed.
- Focus tests passed:
  `rv32ui-p-lw`, `rv32ui-p-ld_st`, `rv32ui-p-st_ld`, `rv32ui-p-add`,
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed: `50/50`.
- CoreMark CRCs matched expected one-iteration values after disabling lane1 RAW
  bypass again.

### CoreMark Metrics

Stable restored path:

```text
CoreMark/MHz     : 2.664
Timed cycles     : 375450
Program cycles   : 453800
Program insts    : 280917
Program IPC      : 0.6190
TIMED_QSTALL     : raw=11770 bywait=13295 nonqueue=16081 waitfull=11791
TIMED_LOAD_RAW   : q_bjp=11068 cap_mem=19743 lsu_byp_bjp=23270
TIMED_BRANCH     : total=55199 pred=25437 rollback=1648
TIMED_LANE1_PAIR : opp=100603 accept=39320
LANE1_REJECT     : raw=17264 dep_lane0=14624 unsupported=10233
```

### Conclusion

- The current design is functionally stable but still below the old single-issue
  CoreMark score.  The main issue is issue efficiency, not lack of a second ALU.
- Lane1 RAW bypass is the right performance direction, but the first
  decode-side implementation is unsafe.  It must be rebuilt at the issue/EX
  boundary so bypass controls and operand data are replayed together whenever
  lane1 stalls or flushes.
- The next productive change is a real small RS/IQ integration with stored
  operands/tags and registered issue packets.  That also gives a cleaner place
  to implement ALU->ALU/branch bypass and avoid the current lane1 control skew.

## 2026-06-28: Iteration 9 - Non-Barrier Third Wait Slot

### Context

The previous generic third wait-slot experiment reduced some queue pressure but
hurt CoreMark because it allowed additional branch/order barriers to accumulate.
That turned `waitfull` pressure into `bywait` and `wait_not_ready`.

This pass kept the goal of opening one more waiting entry, but restricted it to
non-barrier uops.  This is closer to the intended small RS behavior: use extra
capacity for independent ALU/load/MUL/DIV waits, not for extra unresolved
control-flow or store ordering points.

### RTL Changes

- Added config macro `ENABLE_DISPATCH_WAIT3`, default `1`, in `config.svh`.
- Changed dispatch wait-slot availability so the third slot is considered
  available only when the current uop is not a barrier.
- Gated `capture_to_wait3` with the same `!current_is_barrier` condition.
- Preserved the existing two-slot behavior for branch, CSR, SYS, store, and
  illegal uops when the first two slots are full.
- Kept the feature macro-controlled so Vivado timing/area runs can disable it
  without editing dispatch RTL.

### Verification

- Verilator compile passed.
- Focus tests passed:
  `rv32ui-p-lw`, `rv32ui-p-ld_st`, `rv32ui-p-st_ld`, `rv32ui-p-add`,
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32um-p-mul`.
- Full RV32UI/RV32UM regression passed: `50/50`.
- CoreMark CRCs matched expected one-iteration values.

### CoreMark Metrics

```text
CoreMark/MHz     : 2.664
Timed cycles     : 375450 -> 375426
Program cycles   : 453800 -> 453776
Program IPC      : 0.6190
TIMED_QSTALL raw : 11770 -> 11070
TIMED_QSTALL waitfull: 11791 -> 11080
TIMED_QSTALL nonqueue: 16081 -> 16771
TIMED_QSTALL bywait  : 13295 -> 12788
TIMED_LOAD_RAW q_alu : 10 -> 0
TIMED_LANE1_PAIR accept: 39320
TIMED_CURRENT_SIDE_PAIR accept: 2242 -> 2250
```

### Conclusion

- The non-barrier third slot is functionally safe in current tests and gives a
  tiny positive CoreMark movement.
- The gain is too small to call it a real performance fix.  It mainly confirms
  that extra wait capacity must be resource/order aware; blind depth increases
  are not enough.
- Because the active logic grows, this should be rechecked in Vivado.  If it
  shows up on the dispatch select or queue-control critical path, disable it
  with `ENABLE_DISPATCH_WAIT3=0` and move directly to the real 8-entry
  registered RS/IQ.
- The dominant next bottlenecks remain lane1 RAW/dependency rejection and
  load-to-branch ordering.  Both need registered issue packets and precise
  recovery support rather than more decode-side combinational bypass.

## 2026-06-28: Iteration 10 - Explicit First-Milestone Pairing Whitelist

### Context

The immediate user request is to first support the high-value dual-issue pairs:

- ALU + ALU
- ALU + Load
- ALU + Store
- ALU + Branch
- ALU + MUL

The existing RTL already had most of these paths, but the legality checks were
spread across lane1/current-side predicates.  That made it too easy to
accidentally open unsafe combinations while chasing IPC.

### RTL Changes

- Made the dispatch pair whitelist explicit:
  - one side must be ALU;
  - the other side may be ALU, plain load, plain store, conditional branch, or
    MUL;
  - AMO, CSR, SYS, DIV, Load+Load, Store+Store, Branch+Branch, and unresolved
    older branch + younger ALU remain unsupported.
- Used decode-bus load/store/AMO information for pair gating instead of feeding
  pair legality through `dispatch_logic` outputs.  This keeps the pair check
  closer to decode and avoids lengthening the dispatch logic cone.
- Kept lane1 RAW bypass conservative.  Lane1 branch and store-data consumers can
  still use the safe bypass path, while lane1 ALU/MUL RAW bypass remains
  disabled until operand replay is implemented.
- Reverted the no-benefit loop predictor expansion back to the small loop table
  configuration.  The 16-entry / 8-bit-count experiment did not improve
  CoreMark and slightly worsened branch rollback.

### Verification

- Verilator compile passed.
- Focus ISA tests passed:
  `rv32ui-p-lw`, `rv32ui-p-ld_st`, `rv32ui-p-st_ld`, `rv32ui-p-add`,
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-blt`, `rv32ui-p-bge`,
  `rv32ui-p-bltu`, `rv32ui-p-bgeu`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32um-p-mul`.
- CoreMark CRCs matched expected values:
  `crclist=0xe714`, `crcmatrix=0x1fd7`, `crcstate=0x8e3a`,
  `crcfinal=0xe714`.

### CoreMark Metrics

```text
CoreMark/MHz     : 2.870
Total ticks      : 348203
Program cycles   : 421115
Program insts    : 275335
Program IPC      : 0.6538
TIMED_QSTALL     : raw=11077 bywait=12643 nonqueue=16352 waitfull=11077
TIMED_LOAD_RAW   : q_alu=0 q_mem=1 q_bjp=11076 cap_alu=3357 cap_mem=19749
TIMED_BRANCH     : total=46860 cond=40564 pred=21210 rollback=1266
TIMED_LANE1_PAIR : opp=103774 accept=45045
LANE1_REJECT     : raw=21650 dep_lane0=17896 unsupported=0
CURRENT_SIDE_PAIR: opp=46204 accept=2405 unsupported=37470
```

### Conclusion

- The requested first-milestone pair classes are now explicit and compile-clean.
- `lane1 unsupported` is intentionally zero for the whitelist; remaining
  rejection is dominated by real RAW and same-cycle lane0 dependency hazards.
- The score is still below the old single-issue baseline, so no checkpoint is
  saved yet.
- The next performance step should not be another decode-side direct bypass.
  The safe direction is a registered operand-holding RS/IQ or equivalent replay
  slot so RAW-dependent lane1 ALU/MUL and load-to-branch cases can wake and
  issue without corrupting operands on stall/flush.

## 2026-06-28: Iteration 11 - Wait Tail and Branch Tail Experiments

### Context

The stable CoreMark point after Iteration 10 was correct but still below the
old single-issue baseline:

```text
CoreMark/MHz     : 2.870
Program cycles   : 421115
Program IPC      : 0.6538
TIMED_QSTALL     : raw=11077 bywait=12643 nonqueue=16352 waitfull=11077
TIMED_LOAD_RAW   : q_bjp=11076 cap_mem=19749 lsu_byp_bjp=23268
TIMED_LANE1_PAIR : opp=103774 accept=45045
LANE1_REJECT     : raw=21650 dep_lane0=17896 unsupported=0
```

Two narrow queue-capacity experiments were tried to determine whether the main
problem was simply lack of waiting slots.

### Experiment A: Selectable/Fast Wait4

- Made the fourth wait slot selectable, with WAW checks against older wait
  slots.
- Added fast wakeup/bypass plumbing matching wait2/wait3, including ALU,
  ALU1, LSU, MUL wake and AGU hold support.
- Verified compile, focused ISA smoke, and CoreMark CRC.

Result: CoreMark metrics were unchanged.  Total ticks, program cycles, IPC, and
the timed stall buckets all matched the Iteration 10 baseline.  The extra
select/bypass logic therefore had no performance value and was reverted to
avoid adding a longer timing cone.

### Experiment B: Branch Tail Capture

The second experiment allowed RAW-blocked conditional branches to use wait3/4
while still excluding CSR, SYS, store, JAL/JALR, and illegal instructions from
the tail slots.

This removed the visible load-to-branch queue stall:

```text
TIMED_QSTALL raw      : 11077 -> 1
TIMED_QSTALL waitfull : 11077 -> 1
TIMED_LOAD_RAW q_bjp  : 11076 -> 0
```

However total performance dropped:

```text
CoreMark/MHz     : 2.870 -> 2.820
Total ticks      : 348203 -> 353741
Program cycles   : 421115 -> 426635
Program IPC      : 0.6538 -> 0.6453
TIMED wait_not_ready: 17182 -> 22720
TIMED bywait         : 12643 -> 7105
TIMED_PENDING_LOAD_BJP wait: 1230 -> 6768
```

The experiment was functionally correct but negative for performance, so the
RTL was reverted.

### Conclusion

- The load-to-branch bottleneck is not fixed by opening more branch wait slots.
  That only converts `q_bjp/waitfull` into longer resident wait entries and
  keeps younger work behind an order barrier.
- Wait4 depth alone is not the missing mechanism.
- The next real step is still a small registered operand-holding RS/IQ or
  equivalent replay path with explicit wakeup/select and recovery semantics.
  It must be able to hold dependent ALU/branch operands and issue them when the
  producer broadcasts, without letting unsafe younger writes escape branch
  recovery.
- No checkpoint was saved because the score remains below 300.

## 2026-06-28: Iteration 12 - Correlated Predictor Disable Check

### Context

Because branch pressure is visible in CoreMark, the small correlated predictor
inside `sbpu.sv` was briefly disabled to test whether it was adding harmful
aliasing.

### Result

Focused ISA smoke passed and CoreMark CRC remained correct, but performance did
not improve:

```text
CoreMark/MHz       : 2.870 -> 2.870
Total ticks        : 348203 -> 348583
Program cycles     : 421115 -> 421594
Program IPC        : 0.6538 -> 0.6530
TIMED rollback     : 1266 -> 1231
TIMED branch pred  : 21210 -> 21047
```

The rollback count improved slightly, but the total cycle count still worsened.
The change was reverted.

### Conclusion

- The BPU is still worth improving, but the current correlated predictor is not
  the reason CoreMark is below the single-issue baseline.
- The dominant bottleneck remains dispatch/replay efficiency around RAW chains,
  especially load-to-branch and lane1 dependency rejection.

## 2026-06-28: Iteration 13 - Adjacent Pairing Limit Confirmed

### Context

The current dual-issue backend is still mostly an adjacent-pair dispatcher plus
a small ordered wait structure.  It is not yet a real OoO-lite issue window.
That means when decoded lane1 has RAW or same-cycle lane0 dependency, the core
usually cannot skip lane1 and issue a later independent uop.

Stable correct baseline after the explicit first-milestone pair whitelist:

```text
CoreMark/MHz     : 2.870
Total ticks      : 348203
Program cycles   : 421115
Program insts    : 275335
Program IPC      : 0.6538
CRC              : crclist=0xe714 crcmatrix=0x1fd7 crcstate=0x8e3a crcfinal=0xe714
TIMED_LANE1_PAIR : opp=103774 accept=45045
LANE1_REJECT     : raw=21650 dep_lane0=17896 unsupported=0
TIMED_QSTALL     : raw=11077 bywait=12643 nonqueue=16352 waitfull=11077
TIMED_LOAD_RAW   : q_bjp=11076 cap_mem=19749 lsu_byp_bjp=23268
```

Interpretation:

- Pair whitelist coverage is no longer the main issue: `unsupported=0`.
- The largest visible pairing losses are real adjacent hazards:
  `raw=21650` and `dep_lane0=17896`.
- Extra wait-slot depth has already been tried.  It can reduce `waitfull`, but
  without a true oldest-ready select window it mostly converts pressure into
  order/barrier and wait-not-ready stalls.
- The missing structure is therefore not another ALU or a larger FIFO.  It is a
  small IQ/RS that can hold several decoded uops and select later ready work
  when an older dependent uop is waiting.

### Wait-Load Side Probe

A Verilator-only probe was added for wait-load plus current-side ALU pairing.
This does not synthesize into the core.

Stable baseline result:

```text
TIMED_WAIT_LOAD_SIDE_PAIR:
  opp=21778 accept=1371 cur_alu=3418 alu_safe=1371
  rej_unsupported=18360 rej_cant_issue=1535 rej_scoreboard=512
```

This shows there is some recoverable load-side pairing opportunity, but it is
smaller than the lane1 adjacent RAW/dependency loss.  The next major gain should
come from real window select rather than another narrow wait-load relaxation.

### Unsafe Lane1 Capture Experiment

A narrow experiment allowed lane0 ALU plus dependent lane1 ALU to capture lane1
into the wait slot while lane0 issued.  Short ISA smoke tests passed, but
CoreMark CRC failed:

```text
list crc  : 0xcfb8, expected 0xe714
state crc : 0x19a2, expected 0x8e3a
ticks     : 346447
IPC       : 0.6513
```

The experiment was disabled again.  It is not a valid checkpoint.

Likely cause:

- The existing wait-slot path does not provide full ROB/IQ replay semantics for
  a younger lane captured behind a same-cycle producer.
- Branch flush, HDU rollback, WBU latest filtering, and lane valid/stall state
  are not one coherent issue packet boundary.
- Decode-side bypass/capture can superficially reduce ticks while corrupting
  architectural behavior under CoreMark control flow.

### Conclusion

The user's diagnosis is correct: the current dual-issue design does not have
enough out-of-order freedom.  The correct next structure is:

```text
Decode in order -> small operand-holding IQ/RS -> oldest-ready select up to 2
                 -> EX0 ALU/Branch + EX1 ALU/LSU/MUL -> in-order commit
```

Near-term implementation boundary:

- Do not keep adding ad hoc wait slots.
- Keep the current correct baseline as the fallback.
- First integrate a small registered IQ/RS in a feature-gated path.
- Start with ALU-only or ALU+MUL non-memory uops if recovery risk is high.
- Add load/branch/store only after issue packets, wakeup, and flush-younger
  behavior are correct.
- Keep issue select timing small: 8 entries first, registered wakeup/ready
  vector, compact resource classes, no large combinational bypass path.

## 2026-06-28: Iteration 14 - LSU Hot Cache Breaks Load-Branch Stall

### Context

The dominant visible CoreMark stall was still load-dependent branch/compare
waiting.  The user proposed an LSU-local hot data cache as a practical load data
forwarding aid for repeated pointer and small-object accesses.

The implemented structure is intentionally conservative:

- 32-entry direct-mapped LSU hot cache.
- DTCM-only exact address/beat cacheability check.
- Byte-valid bits per line so partial stores can update precise bytes.
- Cache fill on normal load response.
- Cache update on committed store address/data handshake.
- No hit for split/misaligned-crossing accesses, AMO/MMIO-like regions, pending
  read responses, or while older stores/write responses are not fully clear.
- A cache hit directly produces LSU writeback and suppresses the AXI AR request.

This is not a general DCache and does not speculate around memory ordering.

### Results

Correctness remained intact:

```text
crclist   = 0xe714
crcmatrix = 0x1fd7
crcstate  = 0x8e3a
crcfinal  = 0xe714
```

Performance reached the first checkpoint target:

```text
CoreMark/MHz       : 2.870 -> 3.040
Total ticks        : 348203 -> 328783
Program cycles     : 421115 -> 399700
Program IPC        : 0.6538 -> 0.6748
TIMED hot hits     : 40140
TIMED load q_bjp   : 11076 -> 1712
TIMED qstall raw   : 11077 -> 1712
TIMED bywait       : 12643 -> 6306
LSU AR requests    : 45985/36553 intermediate -> 17828 with 32 entries
```

The 8-entry version was correct and improved to about `2.94 CoreMark/MHz`.
The 16-entry version improved to about `2.97 CoreMark/MHz`.  The 32-entry
version crossed `3.0 CoreMark/MHz`, so it is the current checkpoint.

### Interpretation

- The LSU cache directly removed a large fraction of load-to-branch wait cycles
  in CoreMark timed code.
- Pointer-chase first misses still serialize; the gain comes from repeated hot
  loads and recently stored data being returned through the LSU writeback path.
- Remaining dominant losses are no longer primarily LSU latency.  They are
  adjacent lane hazards and lack of a real oldest-ready IQ:
  `TIMED_LANE1_PAIR_REJECT raw=21290 dep_lane0=19987`.

### Next Step

The next large performance step should integrate the small IQ/RS scaffold into
dispatch so lane1/later independent uops can issue around older waiting RAW
chains.  More LSU cache depth alone will have diminishing returns and a larger
timing mux.

## 2026-06-28: Iteration 15 - Increase LSU Hot Cache Depth

### Context

After the 32-entry LSU hot cache checkpoint, the remaining timed load-to-branch
queue stalls were much smaller but still visible.  Since the user explicitly
wanted the LSU-local cache to break the CoreMark list/pointer bottleneck, this
iteration swept hot-cache depth before moving back to issue-queue work.

### Rejected Side Experiment

A conservative `wait branch + current ALU` side-pair experiment was tried first.
It only allowed a ready predicted conditional branch in the wait slot and a
younger current ALU with no RAW/WAW/structural block.

Result:

```text
CoreMark CRC failed:
crclist   = 0xa988, expected 0xe714
crcmatrix = 0xffcf, expected 0x1fd7
crcstate  = 0xb298, expected 0x8e3a
```

The patch was reverted.  This confirms that branch plus younger sidecar issue
needs a real branch checkpoint/kill mask boundary rather than another ad hoc
dispatch pairing rule.

### Hot Cache Sweep

Correct CoreMark CRCs were maintained for all hot-cache depth tests.

```text
Depth  CoreMark/MHz  Total ticks  Program cycles  IPC     LSU AR  TIMED hot_hit  TIMED load q_bjp
32     3.04          328783       399700          0.6748  17828   40140          1712
64     3.11          320905       391718          0.6852   4315   51926          11
128    3.12          320498       391253          0.6858   2677   53467          5
256    3.12          320378       391106          0.6859   2115   53959          0
```

The 256-entry configuration is now the performance-first checkpoint:

- CoreMark timed `load q_bjp` is eliminated in the measured run.
- LSU read address traffic falls from `17828` at 32 entries to `2115`.
- IPC improves from `0.6748` to `0.6859`.
- CoreMark/MHz improves from about `3.04` to about `3.12`.

### Timing Note

The 256-entry direct-mapped hot cache uses a wider combinational tag/data read
than the 32-entry checkpoint.  If Vivado shows this path as critical, the first
fallback should be 128 entries, because its measured performance is almost the
same as 256 entries.  A timing-clean FPGA checkpoint can also register the
hot-cache hit/result and accept a one-cycle hot-hit latency.

### Remaining Bottleneck

The LSU load-branch bottleneck is no longer the dominant timed issue:

```text
TIMED_LANE1_PAIR_REJECT: raw=21320 dep_lane0=20240
TIMED_CURRENT_SIDE_PAIR: opp=18163 accept=2146 unsupported=15088
TIMED_WAIT_BJP_SIDE_PAIR: accept=0, intentionally not enabled because the safe
branch recovery boundary is missing
```

The next meaningful performance step is still the real small IQ/RS integration:
dispatch must be able to choose a later independent ready uop instead of being
limited by adjacent lane RAW and wait-slot order.

## 2026-06-28: BPU Reference Correction

The branch predictor reference branch is `bpu_dev`, not `dbpu_dev`.

Checked `bpu_dev` at commit:

```text
a04e1344 bpu: Optimize dynamic branch predictor
```

Relevant design points from that branch:

- `sbpu.sv` uses a PC-only predictor interface with a 2-way BTB, GShare BHT,
  small GHR snapshot, BTFN fallback for weak BHT states, and RAS.
- Predictor update metadata is registered before writing BTB/BHT state.
- EXU/BRU carries prediction GHR and classifies branch kind for predictor
  update.

Porting conclusion:

- Do not replace the current dual-issue `sbpu.sv` wholesale.  The `bpu_dev`
  frontend is interface-incompatible with the current 2-wide fetch/decode path
  and removes current compressed/two-slot plumbing.
- The portable pieces are the timing-aware update staging, small GHR snapshot,
  and compact BTB/GShare structure.
- For the immediate CoreMark bottleneck, BPU work is secondary: the latest
  correct 3.12 checkpoint already eliminates timed LSU `load q_bjp`; the largest
  remaining visible losses are lane1 adjacent RAW / lane0 dependency rejection.

## 2026-06-28: LSU Hot Cache Pending-Store Forwarding

### RTL Change

The LSU hot cache was tightened into a more explicit hot-data forwarding
structure:

- External AXI read requests still wait for `read_after_write_clear`.
- A local LSU hot-cache hit may now return while a store response or write-data
  FIFO entry is still pending.
- This is allowed only when the DTCM hot-cache line/tag matches and every
  requested byte is valid.
- Stores already update the hot cache on `write_addr_fire` using the store byte
  mask, so this behaves like a tiny exact store-to-load forwarding buffer for
  recently written hot pointer/data words.

### Verification

- `git diff --check`: pass.
- CoreMark RV32IM/Zbs/misaligned-data run: CRCs matched expected values.
- Focused memory ISA tests passed:
  `rv32ui-p-lw`, `rv32ui-p-sw`, `rv32ui-p-st_ld`, `rv32ui-p-ld_st`,
  `rv32ui-p-ma_data`.

CoreMark result remained identical to the 256-entry hot-cache checkpoint:

```text
CoreMark/MHz       : about 3.12
Total ticks        : 320378
Program cycles     : 391106
Program IPC        : 0.6859
TIMED load q_bjp   : 0
TIMED hot_hit      : 53959
TIMED block_store  : 0
CRC                : e714 / 1fd7 / 8e3a / e714
```

### Conclusion

- The change is functionally safe in the tested scope and matches the desired
  "LSU-local hot pointer cache / store-forward" behavior.
- It does not move CoreMark because the latest timed region already has no
  LSU store-block or load-to-branch queue stalls.
- The current dominant performance bottleneck remains issue efficiency:
  adjacent lane RAW, lane0-to-lane1 dependency, and lack of a real small IQ/RS
  that can choose a later independent ready uop.

## 2026-06-28: PC-Only BTB/BHT Checkpoint

### RTL Change

The current `sbpu.sv` was replaced with a PC-only predictor derived from the
`bpu_dev` direction:

- Prediction uses only PC-indexed state, not instruction decode in the IF path.
- BTB is 64-set, 2-way, with PC tag, branch kind, target, and one-bit LRU.
- BHT is 256-entry 2-bit saturating counters.
- Weak BHT states fall back to BTFN using the BTB target direction.
- BRU now updates predictor PC, target, and kind for conditional branches,
  JAL, and JALR.
- Direct branch/JAL target mismatch is checked in BRU so stale BTB targets are
  recovered even when the direction prediction is correct.

This is intentionally smaller than the full `bpu_dev` predictor: no GHR
checkpoint, no large predictor history, and no decode-time frontend kind logic.
It keeps the IF timing path to BTB tag compare, BHT counter read, and a small
target/kind mux.

### Verification

- `git diff --check`: pass.
- CoreMark RV32IM/Zbs/misaligned-data run: CRCs matched expected values
  `e714 / 1fd7 / 8e3a / e714`.
- Note: CoreMark still prints `Errors detected` because the single-iteration
  harness adds an error when runtime is below 10 seconds; the algorithm CRCs
  are correct.
- Focused ISA smoke tests passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.

### CoreMark Result

```text
CoreMark/MHz       : about 3.19
Total ticks        : 313249
Program cycles     : 378578
Program IPC        : 0.7087
TIMED branch pred  : 24289
TIMED rollback     : 1533
TIMED load q_bjp   : 0
TIMED hot_hit      : 53959
```

Compared with the previous correct checkpoint:

```text
Total ticks        : 320378 -> 313249
Program cycles     : 391106 -> 378578
Program IPC        : 0.6859 -> 0.7087
CoreMark/MHz       : about 3.12 -> about 3.19
```

### Remaining Bottleneck

The PC-only BTB/BHT helps frontend redirection and clears the requested 300+
checkpoint, but it does not solve the main dual-issue loss:

```text
TIMED_LANE1_PAIR_REJECT:
  lane0_nonalu = 26701
  raw          = 21320
  dep_lane0    = 20240

TIMED_CURRENT_SIDE_PAIR:
  opp          = 18170
  accept       = 2146
  unsupported  = 15095
```

The next performance step must therefore be issue-side: either a real small
oldest-ready IQ/RS that can pick a later independent uop, or a safer lane1 wait
capture path with branch/flush recovery fixed.  Pure BPU tuning is unlikely to
move IPC beyond 1 by itself.

## 2026-06-28: Conservative Lane1 RAW Wait Capture

### RTL Change

Enabled the lane1 wait-capture path in `dispatch.sv`, but only for the narrow
case that is currently safe:

- lane0 is issued from the current pair and writes an ALU result.
- lane1 is an ALU instruction that depends on lane0's destination.
- there is no long-instruction atom lock and no control barrier in flight.
- lane1 is sequential to lane0 and has no WAW conflict.
- the completion FIFO has room for both the issued lane0 and captured lane1.

This lets the younger adjacent ALU consumer enter the existing wait machinery
instead of being thrown away by the same-cycle lane RAW pairing rule.  The
change intentionally does not generalize to arbitrary older producers, because
the current dispatch path still lacks a fully integrated issue queue / recovery
boundary.

### Verification

- `git diff --check`: pass.
- CoreMark RV32IM/Zbs/misaligned-data run: CRCs matched expected values
  `e714 / 1fd7 / 8e3a / e714`.
- Focused ISA smoke tests passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.

### CoreMark Result

```text
CoreMark/MHz       : about 3.20
Total ticks        : 312335
Program cycles     : 377609
Program IPC        : 0.7079
TIMED current pair : accept 4357 / opp 21723
TIMED lane1 reject : raw 21292, dep_lane0 19744
TIMED waitfull     : 0
CRC                : e714 / 1fd7 / 8e3a / e714
```

Compared with the PC-only BPU checkpoint:

```text
Total ticks        : 313249 -> 312335
Program cycles     : 378578 -> 377609
TIMED current pair : accept 2146 -> 4357
dep_lane0 reject   : 20240 -> 19744
```

### Failed Broader Capture Experiments

Two broader lane1 capture attempts were tried and rejected:

- capture while older non-lane0 producers may exist;
- capture with extra HDU lane1 producer-valid checks.

Both improved apparent pairing counters, but CoreMark CRC failed
(`cfb8 / 1fd7 / 19a2 / cfb8`).  The failure points to recovery/latest-state
and stale-source hazards rather than a simple wait-slot capacity problem.

### Conclusion

This is a correct but small issue-efficiency win.  The current wait slots are
not the limiting capacity (`TIMED_QSTALL waitfull=0`).  The remaining large
stall source is architectural: `dispatch_rs.sv` is still only a scaffold and is
not instantiated, so the core cannot reliably skip over a blocked adjacent
lane and issue a later independent uop.  The next substantial step should be a
real small IQ/RS boundary with wakeup/select and precise flush handling, rather
than more ad hoc lane1 capture.

## 2026-06-28: PC-Only BHT Direction Simplification

### RTL Change

The PC-only predictor now uses the 2-bit BHT counter MSB directly for
conditional branch direction:

- removed the weak-state BTFN fallback from the prediction path;
- kept the predictor PC-only, with no GHR/RAS added;
- kept the existing BTB target/kind update path unchanged.

This both improves CoreMark branch behavior and shortens the IF prediction
logic by removing weak-state compare plus `target < pc` direction selection.

### Verification

- `git diff --check`: pass.
- CoreMark RV32IM/Zbs/misaligned-data run: CRCs matched expected values
  `e714 / 1fd7 / 8e3a / e714`.
- Focused ISA smoke tests passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.

### CoreMark Result

```text
CoreMark/MHz       : about 3.22
Total ticks        : 310388
Program cycles     : 375594
Program IPC        : 0.7117
TIMED branch pred  : 24545
TIMED rollback     : 1480
CRC                : e714 / 1fd7 / 8e3a / e714
```

Compared with the conservative lane1 wait-capture checkpoint:

```text
Total ticks        : 312335 -> 310388
Program cycles     : 377609 -> 375594
Program IPC        : 0.7079 -> 0.7117
TIMED rollback     : 1561 -> 1480
Branch false pos   : 1721 -> 1686
Branch false neg   : 2391 -> 2049
```

### Conclusion

For this CoreMark mix, BTFN weak fallback was over-biasing forward taken
branches and backward not-taken branches.  Direct 2-bit BHT direction is both
faster and simpler.  Remaining performance is still dominated by issue-side
underutilization, not by the frontend alone.

## 2026-06-28: PC-Only BHT Capacity Sweep

### RTL Change

The PC-only BHT was increased from 256 to 1024 entries:

- BTB remains 64-set, 2-way.
- Direction predictor remains a simple PC-indexed 2-bit counter table.
- No GHR, RAS, or instruction-decode information was added to prediction.

The added state is small: 1024 x 2-bit counters, about 2 Kbit.  This is still a
small predictor and keeps the prediction path to BTB tag/kind/target read plus
one BHT counter bit.

### Verification

- `git diff --check`: pass.
- CoreMark RV32IM/Zbs/misaligned-data run: CRCs matched expected values
  `e714 / 1fd7 / 8e3a / e714`.
- Focused ISA smoke tests passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.

### CoreMark Result

```text
CoreMark/MHz       : about 3.23
Total ticks        : 309184
Program cycles     : 374228
Program IPC        : 0.7143
TIMED branch pred  : 24561
TIMED rollback     : 1451
CRC                : e714 / 1fd7 / 8e3a / e714
```

Capacity sweep:

```text
256-entry BHT      : ticks 310388, cycles 375594, IPC 0.7117, rollback 1480
512-entry BHT      : ticks 309281, cycles 374460, IPC 0.7139, rollback 1462
1024-entry BHT     : ticks 309184, cycles 374228, IPC 0.7143, rollback 1451
```

### Conclusion

BHT aliasing is present but not the dominant bottleneck.  The 1024-entry table
is a small, correct win and is cheap enough to keep for now.  If Vivado later
shows IF timing pressure, 512 entries is the first rollback candidate because
it preserves most of the gain.

## 2026-06-28: PC-Only BTB Capacity and BHT Reset Bias

Checkpoint: this performance log is amended into the BPU tuning checkpoint.

### RTL Change

The PC-only predictor was tuned without adding global history or decode-time
frontend branch classification:

- BTB increased from 64-set to 256-set, still 2-way set-associative.
- BHT remains 1024 entries with PC hash index:
  `pc[2+:10] ^ pc[11+:10]`.
- BHT reset state changed from weak-taken to weak-not-taken.
- Direct PC-only BHT direction is preserved; no BTFN fallback, GHR, or RAS was
  added.

The final kept configuration is a timing-conscious compromise.  A 512-set BTB
was slightly faster in simulation, but only by about 53 timed cycles versus
256-set, while doubling BTB storage and increasing frontend table footprint.

### Verification

- `git diff --check`: pass.
- CoreMark RV32IM/Zbs/misaligned-data run: CRCs matched expected values
  `e714 / 1fd7 / 8e3a / e714`.
- Focused ISA smoke tests passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.

### CoreMark Result

Final kept checkpoint:

```text
CoreMark/MHz       : about 3.24
Total ticks        : 308443
Program cycles     : 373159
Program insts      : 267320
Program IPC        : 0.7164
TIMED branch pred  : 24686
TIMED rollback     : 1438
TIMED load q_bjp   : 0
TIMED hot_hit      : 53959
CRC                : e714 / 1fd7 / 8e3a / e714
```

Comparison against the previous BHT-1024 checkpoint:

```text
Total ticks        : 309184 -> 308443
Program cycles     : 374228 -> 373159
Program IPC        : 0.7143 -> 0.7164
TIMED rollback     : 1451   -> 1438
```

Capacity and reset-bias sweep:

```text
64-set BTB,  weak-T  : ticks 309184, cycles 374228, IPC 0.7143, rollback 1451
128-set BTB, weak-T  : ticks 308894, cycles 373717, IPC 0.7153, rollback 1458
256-set BTB, weak-T  : ticks 308694, cycles 373366, IPC 0.7160, rollback 1461
512-set BTB, weak-T  : ticks 308641, cycles 373220, IPC 0.7162, rollback 1461
512-set BTB, weak-NT : ticks 308390, cycles 373016, IPC 0.7166, rollback 1438
256-set BTB, weak-NT : ticks 308443, cycles 373159, IPC 0.7164, rollback 1438
```

Rejected BHT direct-index test:

```text
PC direct index     : ticks 309553, cycles 374287, IPC 0.7142, rollback 1782
```

### Conclusion

- Weak-not-taken reset bias is a real CoreMark win for this PC-only BHT.
- BTB conflict reduction helps, but the gain flattens quickly after 256 sets.
- The PC hash index must stay; direct PC index causes severe aliasing in this
  workload.
- The remaining bottleneck is still issue-side, not frontend-only:
  `TIMED_LANE1_PAIR_REJECT raw=21292 dep_lane0=19744` and current-side pairing
  acceptance remains low.  The next performance work should focus on letting a
  ready later uop pair with a ready wait entry without breaking HDU/WBU recovery.

## 2026-06-29: DP Front-Door Scaffold and Branch Checkpoint Skeleton

### Context

The current performance point is above the first `300+` checkpoint but still far
from the `4.2 CoreMark/MHz` target.  The measured timed-region IPC remains about
`0.72`.  LSU load-to-branch pressure is no longer the dominant wall
(`TIMED_LOAD_RAW q_bjp=0`, hot-cache hits about `53959`), and EXU already has a
second ALU sidecar.  The main blocker is structural: the legacy backend still
uses architectural-register scoreboard state plus wait slots, so it must keep
conservative WAW, RAW, and branch-order barriers because WBU writes back before
there is a ROB kill/commit boundary.

### RTL Changes

- Added `OOO_BRANCH_CKPT_DEPTH`, default `4`.
- Extended `ooo_dispatch_dp.sv` from a basic RAT/free-list/ROB/IQ/LSQ enqueue
  scaffold into a more complete DP front door:
  - enqueue allocation metadata outputs for both uops:
    ROB id, destination physical register, and destination write enable;
  - branch recovery input by ROB id;
  - small branch checkpoint table;
  - checkpoint snapshots for RAT, free-list, PRF-ready bits, ROB tail/count,
    IQ valid/count, LQ valid/tail/count, and SQ valid/committed/tail/count;
  - branch checkpoint allocation backpressure;
  - checkpoint release at in-order branch commit;
  - recovery restore of RAT/free/ready and younger-work invalidation.
- Kept the instance in `dispatch.sv` as an inactive shadow instance.  This is
  deliberate: the next step needs a commit-id to ROB/phys mapping and result
  completion bridge before the DP path can safely drive execution.
- Reverted the weak-state BTFN experiment in `sbpu.sv`.  It was correct but
  regressed CoreMark by increasing rollback count.

### Verification

- `git diff --check`: pass.
- `make alkaid_test XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=1 ENABLE_MISALIGNED_DATA=1`: pass.
- Focused ISA smoke tests passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.
- CoreMark RV32IM/Zbs/misaligned-data run completed with expected CRCs:
  `e714 / 1fd7 / 8e3a / e714`.

### CoreMark Result

The score is unchanged because the DP path is still shadow-only:

```text
Total ticks        : 308349
Program cycles     : 371880
Program insts      : 268075
Program IPC        : 0.7209
TIMED cycles       : 308349
TIMED branch pred  : 24686
TIMED rollback     : 1438
TIMED load q_bjp   : 0
TIMED hot_hit      : 53959
CRC                : e714 / 1fd7 / 8e3a / e714
```

Remaining timed bottlenecks:

```text
TIMED_LANE1_PAIR_REJECT raw=21292 dep_lane0=19744
TIMED_CURRENT_SIDE_PAIR accept=9965 / opp=27822
TIMED_CURRENT_SIDE_CANT_DETAIL wait_order=5942 raw=1333 dep_wait=1333
TIMED_WAIT_BJP_SIDE_PAIR accept=0 / opp=1751
TIMED_WAIT_LOAD_SIDE_PAIR accept=1273 / opp=15566
```

### Conclusion

This is not a performance checkpoint.  It is the structural step needed before
removing the conservative wait-order barriers.  The old WBU writes results as
soon as they complete, so issuing younger ALU work past an unresolved branch is
unsafe until ROB recovery can kill or suppress those writes.  The next useful
iteration is to connect the DP allocation outputs to a legacy commit-id mapping
table, feed WBU completions back into ROB/PRF-ready state, and then enable a
small active IQ path for ALU-only uops before extending it to LSU/MUL.

## 2026-06-29: DP Mirror Completion Bridge

### Context

This iteration moved the DP scaffold from an inactive instance to a real
non-driving mirror.  The purpose was not to improve IPC yet; it was to make the
planned `DP : rename map update + ROB/IQ/LSQ enqueue` boundary consume actual
legacy accepted uops and actual WBU completion events before the IQ starts
driving EXU.

### RTL Changes

- Connected `ooo_dispatch_dp` to real accepted dispatch traffic:
  - current lane issue;
  - current lane wait capture;
  - current-side sidecar issue behind an older wait entry;
  - lane1 sidecar issue;
  - lane1 wait capture.
- Added a temporary legacy commit-id to DP ROB/physical destination mapping in
  `dispatch.sv`.
- Fed WBU `commit_valid_i` / `commit2_valid_i` completions back into DP ROB
  ready and PRF-ready state through that mapping.
- Kept DP `dispatch_stall_o` disconnected from legacy `hazard_stall_o`, so the
  mirror cannot perturb functional behavior or performance.
- Allowed same-cycle RAW pairs to enqueue into DP ROB/IQ.  Rename now tags the
  younger source with the producer's freshly allocated physical register and
  lets wakeup/select delay issue.
- Folded IQ wakeup into the main DP state block to remove Verilator's
  multi-driver warning on `iq_src*_ready_q`.
- Added same-cycle completion visibility when computing source-ready bits for a
  newly enqueued uop.

### Verification

- `git diff --check`: pass.
- `make alkaid_test XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=1 ENABLE_MISALIGNED_DATA=1`: pass, with no DP multi-driver warnings.
- Focused ISA smoke tests passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.
- CoreMark RV32IM/Zbs/misaligned-data run completed with expected CRCs:
  `e714 / 1fd7 / 8e3a / e714`.

### CoreMark Result

The result is unchanged, as expected for a non-driving mirror:

```text
Total ticks        : 308349
Program cycles     : 371880
Program insts      : 268075
Program IPC        : 0.7209
TIMED cycles       : 308349
TIMED branch pred  : 24686
TIMED rollback     : 1438
TIMED load q_bjp   : 0
TIMED hot_hit      : 53959
CRC                : e714 / 1fd7 / 8e3a / e714
CoreMark estimate  : 268.9039 iterations/sec @ 100 MHz
```

### Next Step

The mirror now has the minimum state flow needed for active backend migration.
Before driving EXU, add small DP health counters for enqueue drops and occupancy,
then enable an ALU-only active IQ path.  Keep LSU/MUL and speculative younger
issue behind unresolved branches disabled until ROB kill/suppress behavior is
explicitly wired to WBU.

## 2026-06-29: DP Operand-Holding RS Shadow

### Context

The previous DP mirror proved that `ROB=24 / IQ=12 / LQ=6 / SQ=6` is not the
current CoreMark bottleneck: the mirror followed real legacy traffic with zero
drops and low occupancy.  The remaining active-migration blocker is data-path
semantic, not capacity.  Legacy execution consumes operand values from
`dispatch_logic`/`dispatch_pipe`, while DP only held physical tags and ready
bits.

### RTL Changes

- Extended `ooo_dispatch_dp.sv` into an operand-holding RS shadow:
  - added source operand data inputs for both uops;
  - added completion data inputs from WBU;
  - added `prf_data_q` shadow storage;
  - stored `iq_src*_data_q` and `iq_legacy_commit_id_q` per IQ entry;
  - wakeup now marks sources ready and captures the broadcast writeback data;
  - issue outputs now expose source data, legacy commit-id, and destination
    architectural register.
- Connected `dispatch.sv` DP inputs to the real legacy issue/capture operand
  values and to WBU writeback data.
- Kept DP non-driving.  `issue*_ready_i` remains tied high and the DP issue
  outputs are observed only as migration scaffolding.

### Verification

- `git diff --check`: pass.
- `make alkaid_test XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=1 ENABLE_MISALIGNED_DATA=1`: pass.
- Focused ISA smoke tests passed before the negative experiment:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`.
- CoreMark RV32IM/Zbs/misaligned-data run completed with expected CRCs:
  `e714 / 1fd7 / 8e3a / e714`.

### CoreMark Result

The result is unchanged because DP still does not drive EXU:

```text
Total ticks        : 308349
Program cycles     : 371880
Program insts      : 268075
Program IPC        : 0.7209
CoreMark estimate  : 268.9039 iterations/sec @ 100 MHz
CRC                : e714 / 1fd7 / 8e3a / e714
DP_MIRROR_METRIC   : drop0=0 drop1=0 stall=0 pair_block=0
DP max occupancy   : ROB=9 IQ=4 LQ=4 SQ=4 BR=2
```

### Negative Experiment

Tried removing `!long_inst_atom_lock_o` from `lane1_wait_capture_pre` to let
more lane1 RAW-on-lane0 uops enter wait slots while other scoreboard entries
were busy.  This failed ISA smoke (`rv32ui-p-beq`, `rv32ui-p-bne`, and
`rv32ui-p-sw`) and was reverted.

Conclusion: that guard is not merely a capacity throttle.  In the current
legacy immediate-writeback backend it also protects control/store ordering and
WBU latest-slot behavior.  Breaking this stall class safely requires ROB
recovery plus commit-gated or flush-aware WBU allocation, not another local
wait-slot relaxation.

### Next Step

The active path should move in this order:

1. Add explicit ROB/WBU allocation semantics for DP enqueue or add a ROB-owned
   result buffer so captured uops can complete without relying on legacy
   issue-time WBU allocation.
2. Drive only ALU-only, non-branch, non-store uops from DP IQ first.
3. Keep younger issue past unresolved branch disabled until branch recovery can
   suppress wrong-path writeback.
4. Extend to LSU/MUL after ALU active issue is ISA-clean and CoreMark-positive.

## 2026-06-29: Checkpoint - WBU Early Allocation Bridge and 4-Slot Wait Select

### Context

The DP shadow already shows enough queue capacity, but legacy dispatch still
depends on wait slots and immediate WBU allocation.  Captured uops could
allocate WBU late when issued, which blocks safe migration toward DP enqueue
semantics.  The fourth wait slot also had payload/wakeup state but was not
selectable for issue.

### RTL Changes

- Added WBU flush-id inputs and connected dispatch wait-slot flush clears
  through `core_top.sv` into `wbu.sv`.
- Allocated WBU entries when a uop is captured into wait slots or accepted as
  a sidecar uop, and tracked `wait*_wb_allocated` so later issue does not
  allocate the same commit id again.
- Extended the wait-slot local issue window from three selectable slots to
  four selectable slots:
  - added wait4 ALU/LSU/MUL bypass-ready checks;
  - allowed wait4 to bypass older not-ready non-barrier slots;
  - wired wait4 payload, bypass, commit id, WBU state, and HDU wakeup into the
    issue mux.
- Kept this as a legacy-backend local change.  DP still mirrors traffic and
  does not drive EXU.

### Verification

- `git diff --check`: pass.
- `make alkaid_test XLEN=32 ENABLE_C=0 ENABLE_A=0 ENABLE_ZBA=0 ENABLE_ZBB=0 ENABLE_ZBS=1 ENABLE_MISALIGNED_DATA=1`: pass.
- Focused ISA smoke passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`, `rv32um-p-mul`.
- CoreMark RV32IM/Zbs/misaligned-data run completed with expected CRCs:
  `e714 / 1fd7 / 8e3a / e714`.

### CoreMark Result

This checkpoint is functionally clean but not performance-positive yet:

```text
Total ticks        : 308349
Program cycles     : 371880
Program insts      : 268075
Program IPC        : 0.7209
CoreMark estimate  : 268.9039 iterations/sec @ 100 MHz
CRC                : e714 / 1fd7 / 8e3a / e714
DP_MIRROR_METRIC   : drop0=0 drop1=0 stall=0 pair_block=0
DP max occupancy   : ROB=9 IQ=4 LQ=4 SQ=4 BR=2
```

### Bottleneck Readout

The unchanged score confirms that queue capacity and the fourth wait-slot
selectability are not the timed-region limiter.  The dominant blockers remain:

- `TIMED_LANE1_PAIR_REJECT`: lane0 non-ALU, lane1 RAW, and lane1 dependency on
  lane0 dominate second-lane loss.
- `TIMED_CURRENT_SIDE_PAIR`: `wait_order` and unsupported wait-BJP/load cases
  still reject many side-pair opportunities.
- `TIMED_WAIT_BJP_SIDE_PAIR`: branch-primary plus younger ALU remains disabled
  because the legacy backend cannot yet suppress wrong-path sidecar writeback.

### Next Step

Before opening more `ALU + Branch` pairing, add a kill/commit guard for
same-cycle younger ALU1 writeback when EX0 redirects.  After that, enable only
older predicted/conditional branch plus younger ALU first; keep branch+LSU/MUL
disabled until ROB-backed recovery owns all side effects.

## 2026-06-29: Checkpoint - Lane1 RAW Wait-Capture WIP

### Context

The previous checkpoint still lost many second-lane opportunities to lane1 RAW
and lane0-to-lane1 dependencies.  Direct same-cycle lane1 ALU/MUL RAW bypass had
already proven unsafe, so this checkpoint keeps the timing-friendly approach:
accept selected lane1 consumers into existing wait slots and let the normal
wait-slot wakeup/select path issue them later.

### RTL Changes

- Exported lane1 source dependency blocked/id information from `hdu.sv`.
- Let lane1 RAW or lane0-dependent uops allocate a wait slot when the lane0
  instruction issues safely.
- Reused the existing wait-slot wakeup path instead of adding a new wide CAM.
- Kept direct lane1 issue conservative: no broad lane1 ALU/MUL same-cycle RAW
  bypass was enabled.

### Verification

- `git diff --check`: pass.
- Focused ISA smoke passed:
  `rv32ui-p-beq`, `rv32ui-p-bne`, `rv32ui-p-jal`, `rv32ui-p-jalr`,
  `rv32ui-p-lw`, `rv32ui-p-sw`, `rv32um-p-mul`.
- CoreMark RV32IM/Zbs/misaligned-data completed with expected CRCs:
  `e714 / 1fd7 / 8e3a / e714`.

### CoreMark Result

This is a valid 300+ CoreMark checkpoint by the benchmark tick counter, but it
is not yet a major dual-issue efficiency win.  The program-cycle estimate is
recorded separately because the current testbench also prints that stricter
full-program-cycle-derived number.

```text
CoreMark Iterations/Sec @100 MHz : 328.000000
Total ticks                      : 304839
Program cycles                   : 368073
Program insts                    : 264205
Program IPC                      : 0.7178
Program-cycle estimate @100 MHz  : 271.6852
CRC                              : e714 / 1fd7 / 8e3a / e714
```

### Bottleneck Readout

The lane1 wait-capture path is functionally safe, but the measured timed-region
issue loss is still dominated by direct pairing and wait/select limits:

```text
TIMED_REGION_METRIC: cycles=304839 issue_cur=190630 issue_wait=34168 capture=25111 qstall=43612 raw=25213 bywait=6052 wait_not_ready=6767
TIMED_LANE1_PAIR: opp=106559 accept=41739 opp_alu=55617 opp_mem=25692 opp_mul=4860
TIMED_LANE1_PAIR_REJECT: lane0_nonalu=23536 raw=21228 dep_lane0=19826
TIMED_CURRENT_SIDE_PAIR: opp=27855 accept=11757 unsupported=8823 cant_issue=7275
TIMED_CURRENT_SIDE_CANT_DETAIL: raw=1333 dep_wait=1333 wait_order=5942
```

### Negative Experiment

Opening predicted `lane0 branch + lane1 ALU` by removing the
`!is_pred_branch_i` gate hung `rv32ui-p-beq`; the experiment was immediately
reverted.  Current branch recovery is still not strong enough to freely issue
younger same-cycle ALU work beside every predicted branch.
