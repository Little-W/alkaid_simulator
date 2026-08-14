# Alkaid CPU Limited Out-of-Order Issue Design

Last updated: 2026-06-17

This document records the CPU architecture changes that moved the core from a mostly in-order issue policy to a limited out-of-order issue policy.  The design target was to reduce avoidable CoreMark bubbles while preserving the existing single-issue execution fabric, interrupt path, and simple commit interface.

The implementation described here corresponds mainly to commit `c61b250` (`cpu: improve out-of-order issue and coremark`).  Later RT-Thread Nano printf work is not part of the CPU microarchitecture, but its RTOS smoke-test result is listed in the validation section because it exercises the interrupt path after the CPU changes.

## Goals

- Raise CoreMark performance above the original score of about `304`, with a requirement of at least `320`.
- Allow younger independent instructions to issue while an older instruction is waiting on a resolvable RAW dependency.
- Remove WAW as an issue-side global stall; solve WAW visibility at writeback.
- Keep branch/CSR/sys/store/interrupt behavior conservative enough for existing tests and RT-Thread Nano.
- Fix IPC CSR instruction-valid accounting so bubbles and explicit NOPs are not counted as retired work.

## High-Level Shape

This is not a full reorder-buffer CPU.  It is a limited out-of-order issue design built from:

- An 8-slot commit-id scoreboard in `hdu.sv`.
- A one-entry waiting instruction queue in `dispatch.sv`.
- A writeback-side per-register order tracker and result cache in `wbu.sv`.
- Existing functional units and one architectural register-file writeback port.

The core remains single-issue at the dispatch-to-execute boundary.  The "out-of-order" behavior is that an older blocked instruction may be captured into the wait queue, then an independent younger instruction may issue first if ordering rules allow it.

Pipeline-level flow:

```text
IFU -> IDU -> Dispatch / wait queue / HDU scoreboard
                |
                +-> dispatch_logic -> ALU / MUL / DIV / LSU / CSR / BRU
                                             |
                                             +-> WBU arbitration / WAW cache
                                                     |
                                                     +-> GPR / CSR commit
```

## Main Modified Files

| File | Role in this design |
| --- | --- |
| `deps/hardware-level/src/alkaid/rtl/core/dispatch.sv` | Issue selection, one-entry wait queue, operand capture, bypass integration, performance counters. |
| `deps/hardware-level/src/alkaid/rtl/core/hdu.sv` | 8-slot scoreboard, RAW dependency query, commit-id allocation, WAW no-stall policy. |
| `deps/hardware-level/src/alkaid/rtl/core/wbu.sv` | Writeback arbitration, per-register WAW order queues, writeback-side cached result release. |
| `deps/hardware-level/src/alkaid/rtl/core/core_top.sv` | Wires dispatch/HDU/WBU allocation and fixes CSR IPC valid condition. |
| `deps/hardware-level/src/alkaid/rtl/core/dispatch_logic.sv` | Consumes issued instruction data and RAW-relayed operands from dispatch. |
| `deps/hardware-level/src/alkaid/rtl/core/div.sv` | Shortens DIV/REM latency through combinational result functions. |
| `deps/hardware-level/src/alkaid/rtl/core/sbpu.sv` | Adds TAGE direction predictor alongside BTB/GHR/RAS infrastructure. |
| `deps/hardware-level/src/alkaid/rtl/utils/gnrl_ram_pseudo_dual.sv` | Uses synchronous TCM read data for FPGA timing and BRAM inference. |
| `deps/hardware-level/src/alkaid/rtl/utils/pdram_axi_controller.sv` | Returns AXI read data only after the synchronous RAM read latency. |
| `deps/hardware-level/src/alkaid/rtl/subsys/axi_interconnect.sv` | Interconnect routing tuned for IF/LSU memory access latency. |
| `deps/hardware-level/src/alkaid/tb_verilator/tb_top.sv` | Prints performance metrics and commit history for regression/debug. |

## Commit IDs and In-Flight State

`COMMIT_ID_WIDTH` is 3 bits, so the design tracks up to 8 in-flight register-producing instructions.  The HDU chooses a free commit slot when an issued instruction writes a non-zero register.  That commit ID is carried through ALU/MUL/DIV/LSU/CSR paths and returned to WBU on completion.

Important invariants:

- A valid scoreboard entry means a future architectural value is pending.
- `x0` is never tracked as a real destination.
- Same-cycle commit is treated as no longer busy for RAW purposes.
- WAW does not block issue; WBU decides when each write may become architecturally visible.

## Dispatch and Wait Queue

`dispatch.sv` introduces a one-entry wait queue.  The queue stores:

- Decoded control buses and immediate.
- PC, predicted target, GHR snapshot, raw instruction bits.
- Captured `rs1`/`rs2` values.
- Destination register and source register numbers.
- CSR info, execution class, predicted-branch flag, illegal-inst flag.
- Per-source readiness and dependency commit IDs.

### Issue Sources

Dispatch selects between two possible issue sources:

- `issue_from_wait`: the older queued instruction is now ready.
- `issue_from_current`: the current decoded instruction can issue immediately.

The wait entry has priority when ready.  A younger current instruction can bypass only when the wait entry is not ready and ordering/dependency rules allow it.

### Queue Capture

The current instruction is captured into the wait queue when:

- It is valid.
- It is not a barrier.
- The wait slot is free, or the old wait entry is being issued in the same cycle.
- It is blocked by a RAW dependency, or it depends on the just-issued wait entry.
- It is not structurally blocked by a full HDU scoreboard.

This lets a blocked producer/consumer sit in the queue while the front end may continue toward younger independent work.

### Younger Current Instruction Bypass

A current instruction may issue ahead of the wait entry only if:

- The current instruction is not a barrier.
- The wait entry does not impose ordering on the current instruction.
- The current instruction does not RAW-depend on the wait entry's destination.
- The current instruction does not WAW-conflict with the wait entry's destination.
- The current instruction is not blocked by HDU RAW, barrier, or scoreboard-full conditions.

This is intentionally conservative.  It avoids needing a full memory disambiguator or reorder buffer.

### Barrier Policy

Dispatch treats the following as barriers:

- Branch/jump group.
- CSR group.
- SYS group.
- Store operations.
- Illegal instructions.

Barriers are not captured into the wait queue.  They either issue safely or stall.  This prevents younger instructions from passing operations that may redirect control flow, mutate global state, or interact with memory ordering.

Branch barriers are slightly less restrictive than CSR/sys/store: a branch may wait only for older ordered non-ALU work, while non-branch barriers wait for any older non-ALU work.  This keeps common ALU-to-branch cases fast while preserving correctness around non-ALU side effects.

Current store barriers are narrower than full barriers.  A store waits for older store/CSR/BJP/other ordered work, but it does not wait merely because an older LOAD or DIV is still waiting for register writeback.  LSU request ordering still preserves memory order; ordinary RAW dependencies are handled by the relay paths and wait queue.

### Operand Capture and Forwarding

Dispatch captures operands from several sources, in priority order:

- Same-cycle WBU commit data.
- Current ALU forward data.
- `forward_hold` data indexed by commit ID.
- LSU load forward data.
- Register-file read data.

Address operands for MEM and BJP are a special dispatch-side forwarding use case.  `dispatch.sv` uses the shared `issue_shared_addr_sum` pre-adder for MEM addresses and BJP targets; JAL/branch use `PC+imm`, while JALR/MEM use `rs1+imm`.  EXU-local bypass cannot repair these addresses after issue.

The wait queue is also updated after capture.  If the dependency result arrives from ALU forward, LSU forward, or WBU commit, the corresponding `wait_rs*_ready` bit is set and the captured data is replaced with the forwarded result.

### Forward Hold

Single-cycle ALU/MUL forward data can otherwise be missed by a waiting consumer if issue selection moves across cycles.  `dispatch.sv` keeps a 3-entry `forward_hold` structure indexed by commit ID:

- ALU/MUL result arrival sets `forward_hold_valid[commit_id]`, `forward_hold_rd`, `forward_hold_data`, and type metadata.
- WBU commit of that commit ID clears the held entry.
- RAW checks may consider current direct forward, `forward_hold`, LSU direct forward, and WBU commit.
- LSU/CSR results do not currently write `forward_hold`; LSU load data uses direct/wait forward or WBU commit.

This structure is not architectural state.  It is a dispatch forwarding hold structure, not EXU-local bypass.

## HDU Scoreboard

`hdu.sv` is now an out-of-order issue scoreboard.

### Tracked State

The HDU keeps:

- `fifo_valid[0:7]`: in-flight commit slots.
- `fifo_rd_addr[0:7]`: destination register for each commit slot.
- `fifo_exu_type[0:7]`: execution class for each slot.
- `reg_latest_valid[0:31]`: whether a register has a pending latest writer.
- `reg_latest_id[0:31]`: commit ID of the latest writer.
- `alu_raw_mask` / `alu_raw_mask_id`: tracks the most recent ALU writer for bypass eligibility.

### Commit-ID Allocation

For a real issued register writer, HDU picks the first free slot.  A slot is free if:

- It is invalid.
- It is completing in the same cycle.
- It was the last pushed slot and an interrupt/flush rollback is popping it.

Allocation updates `fifo_valid`, destination register, execution class, and the latest-writer table.

### RAW Handling

RAW is detected by checking whether either source register has a latest pending writer.  The following cases do not stall:

- The writer commits in the same cycle.
- The writer is an ALU result covered by EXU-local bypass, ALU direct forwarding, or `forward_hold`.
- The writer is an LSU load result arriving through LSU direct forwarding or a proven EXU-local relay such as load-to-conditional-BRU compare.

When RAW cannot be resolved immediately, HDU exposes:

- Whether `rs1`/`rs2` has a dependency.
- The dependency commit ID.
- Whether the dependency is an ALU result.
- Whether there are older same-destination entries that make branch bypass unsafe.

Dispatch uses this detail to decide whether to issue, queue, or stall.

### WAW Handling

HDU explicitly does not stall on WAW:

```text
waw_hazard_o = 0
```

The reason is that issue-side WAW stalling kills useful overlap.  The architectural requirement is not "complete in issue order"; it is "make the final architectural register value visible in the correct per-register order."  That responsibility is moved to WBU.

### Ordered/Non-ALU Busy Signals

HDU also reports:

- `non_alu_busy_o`: any in-flight entry whose execution class is not ALU.
- `ordered_busy_o`: any in-flight entry that is not ALU/MUL/DIV.

Dispatch uses these as conservative ordering barriers for branch/CSR/sys/store/illegal handling.

## WBU WAW Cache

`wbu.sv` is the key piece that makes issue-side WAW removal safe.

### Writeback Arbitration

WBU receives completions from LSU, MUL, DIV, ALU, and CSR.  Because the architectural register file has one write port, WBU arbitrates and buffers:

- LSU has highest priority.
- MUL/DIV/CSR/ALU can be accepted through small per-source FIFOs.
- Ready signals indicate whether the corresponding FIFO can accept more results.

### Per-Register Write Order

On dispatch allocation, WBU receives:

- `alloc_valid_i`
- `alloc_waddr_i`
- `alloc_commit_id_i`

For every non-zero destination register, WBU appends the commit ID to that register's circular order queue:

```text
wb_order_id[rd][head + count] = commit_id
wb_order_count[rd]++
wb_id_pending[commit_id] = 1
```

Each architectural register therefore has its own expected write order.

### Out-of-Order Result Arrival

When a result arrives:

- If the destination register's order queue is empty, or the arriving commit ID is at the queue head, WBU may commit it immediately.
- If a newer write arrives before an older same-register write, WBU stores the value in `wb_cache_*[commit_id]` instead of writing it to the register file.

Cached result state:

- `wb_cache_valid[commit_id]`
- `wb_cache_wdata[commit_id]`
- `wb_cache_waddr[commit_id]`

### Cached Result Release

Each cycle, WBU scans per-register order queues.  If the head pending commit ID already has a cached value, WBU releases it as a normal commit.  It also advances queue heads past IDs that are no longer pending.

This gives the design these properties:

- Younger independent instructions may complete before older writers.
- A same-register younger writer cannot become visible before the older writer.
- WAW no longer has to create dispatch bubbles.
- RAW still observes the latest pending writer through HDU and bypass/commit paths.

## CSR IPC Valid Fix

`core_top.sv` fixes instruction-valid accounting for the CSR performance counters:

```systemverilog
wire inst_exu_valid = dispatch_inst_valid_o && (dispatch_inst_o != `INST_NOP);
```

This prevents explicit NOPs and invalid dispatch cycles from being counted as executed instructions.  CLINT-facing instruction-valid remains separate so predicted branch paths and interrupt behavior can be controlled independently.

## Branch Prediction Support

The branch predictor remains a BTB-target predictor with RAS support, but direction prediction was strengthened with TAGE tables:

- 2-way BTB with 128 sets.
- GHR-based BHT fallback.
- 4 TAGE tables, 256 entries each.
- 8-bit tags, 2-bit counters, 2-bit useful counters.
- Geometric history lengths: 4, 6, 8, and full `GHR_WIDTH`.
- RAS depth remains 16.

TAGE only replaces conditional-branch direction prediction.  BTB still provides target addresses, and RAS still handles return targets.

This matters for the out-of-order work because fewer branch bubbles make the extra issue flexibility visible in CoreMark.

## DIV/REM Latency Change

`div.sv` now computes RV32/RV64 DIV/REM results through combinational helper functions and returns valid from `STATE_START` rather than iterating for the old long-latency path.

Handled edge cases include:

- Divide by zero.
- Signed overflow: minimum integer divided by -1.
- RV64 word operations with sign extension.

This is a performance-oriented RTL change for simulation/performance targets.  If this core is later synthesized for timing closure, the combinational divider should be revisited or replaced with a pipelined/multi-cycle implementation.

## Memory and TCM Read Path

The current timing-oriented memory path keeps the RAM read latency explicit:

- `gnrl_ram_pseudo_dual.sv` registers TCM read data.
- `pdram_axi_controller.sv` asserts AXI read valid only after the registered RAM data is available.
- `axi_interconnect.sv` keeps separate IMEM/DMEM AXI-Lite ports and uses outstanding routing/counter state to send responses back to IFU/LSU.

This costs fetch/load latency compared with old simulation fast paths, but it matches the FPGA timing target and avoids relying on asynchronous RAM behavior.

## Interrupt and Flush Handling

Out-of-order issue adds speculative bookkeeping that must be cleaned on redirects/interrupts.

The implemented policy is conservative:

- Dispatch wait queue clears on control flush or interrupt assertion.
- HDU receives `flush_pop_i` and rolls back the last pushed commit slot.
- Barriers are not queued, so CSR/sys/control/store state does not sit behind younger issued instructions.
- CLINT sees dispatch instruction address/data from the issued dispatch pipe, and instruction-valid is kept separate from CSR IPC valid.

RT-Thread Nano was used as the main interrupt-path smoke test.  The shell boots, timer/interrupt code is compiled in, `core_mark` runs from `msh`, and the system returns to `msh >` after the command.

## Correctness Rules by Hazard Type

### RAW

RAW is handled by a combination of:

- HDU latest-writer tracking.
- Same-cycle commit suppression.
- ALU direct forward and `forward_hold`.
- EXU-local ALU result bypass for ALU and MEM store-data consumers.
- LSU load forward.
- Wait-queue dependency IDs and ready bits.
- WBU commit forwarding into dispatch capture.

If no valid forward/commit path is available, the current instruction is either queued or stalled.

### WAW

WAW is handled only by WBU:

- Dispatch and HDU do not stall on WAW.
- WBU tracks per-register allocation order.
- Results that arrive before their per-register turn are cached by commit ID.
- Cached results are released once older same-register writes retire.

### WAR

WAR is naturally avoided because the design reads operands at dispatch/capture time before younger writes can alter the architectural register file.  Queued instructions store operand data or dependency IDs; they do not re-read a source register after younger writes commit.

### Control Hazards

Control hazards remain conservative:

- Branches are barriers with respect to older ordered work.
- CSR/sys/illegal instructions are barriers.
- Flush clears the wait queue and rolls back last HDU allocation.
- Branch predictor updates use predicted PC/GHR snapshots carried through dispatch.

### Memory Hazards

Memory handling is intentionally conservative:

- Stores are barriers and are not queued.
- A queued store blocks younger memory or barrier work.
- Loads are not treated as barriers by themselves; they rely on LSU ordering and existing TCM/AXI path behavior.

This is sufficient for the tested CoreMark/ISA/RTOS smoke paths.  More aggressive load-store reordering would require a store queue and memory disambiguation, which this design intentionally avoids.

## Performance Counters and Debug

`dispatch.sv` exposes performance counters that are printed by the Verilator testbench:

- `perf_issue_current`
- `perf_issue_wait`
- `perf_capture_current`
- `perf_queue_stall`
- `perf_raw_blocked`
- `perf_barrier_blocked`
- `perf_struct_blocked`
- `perf_blocked_by_wait`
- `perf_wait_not_ready`
- `perf_hdu_busy`
- `perf_hdu_non_alu_busy`

The testbench also prints:

- Total cycles.
- Total instructions.
- IPC.
- Branch predictor metrics.
- Dispatch metrics.
- Recent commit PC/instruction history when stuck detection fires.

These counters are useful for separating real hazards from artificial bubbles.

## Validation Summary

### Bare-Metal CoreMark

Original score before this work: about `304`.

After the out-of-order and memory/predictor changes:

```text
Iterations/Sec = 344.162995
PERF_METRIC: CYCLES=345249 INSTS=321383 IPC=0.9309
DISPATCH_METRIC:
  issue_cur=320276
  issue_wait=1108
  capture=1108
  qstall=5549
  raw=1106
  barrier=3337
```

CRC values were correct:

```text
crclist   = e714
crcmatrix = 1fd7
crcstate  = 8e3a
crcfinal  = e714
```

The score is above the required `320` and above the original `304`.  The short simulation configuration used `ITERATIONS=1`, so the official CoreMark runtime warning is expected; correctness is checked through CRC and the cycle-derived performance metric.

### ISA Regression Smoke Tests

The following short tests passed after the changes:

```text
rv32ui-p-add   TEST_PASS  641 cycles
rv32ui-p-lw    TEST_PASS  426 cycles
rv32ui-p-sw    TEST_PASS  722 cycles
rv32ui-p-beq   TEST_PASS  491 cycles
rv32ui-p-jalr  TEST_PASS  237 cycles
rv32um-p-mul   TEST_PASS  629 cycles
rv32um-p-div   TEST_PASS  200 cycles
```

### RT-Thread Nano Interrupt/Shell Smoke Test

RT-Thread Nano was rebuilt and run with UART simulation enabled.  From the `msh >` prompt, `core_mark` was entered through the simulated terminal.

Observed result after restoring the common CoreMark float formatter:

```text
Total ticks      : 260440
Total time (secs): 0.002604
Iterations/Sec   : 383.965596
Correct operation validated.
CoreMark 1.0 : 383.965596 ... / STATIC
msh >
```

No `PC stuck`, trap stack, panic, assert, or `TEST_FAIL` was found in the log, and the system stayed alive at the shell prompt before manual termination.

The full `rt_thread` target did not reach simulation because of a BSP/SCons path issue:

```text
missing SConscript file 'build/kernel/libcpu/risc-v/alkaid/SConscript'
```

That issue is outside the CPU RTL path; RT-Thread Nano is the validated RTOS smoke target for this change set.

## Known Limits

- The design supports limited out-of-order issue, not full dynamic scheduling.
- Only one waiting instruction is stored in dispatch.
- In-flight register writers are limited by the 3-bit commit ID, so depth is 8.
- WBU per-register order tracking also uses depth 8.
- Stores are conservative barriers; there is no load/store queue.
- DIV/REM is currently fast through combinational helper logic and may need a different implementation for timing-sensitive synthesis.
- Exception precision is protected by conservative barriers for tested paths, but this is not a full ROB-style precise exception mechanism.

## Future Work

- Add directed tests for WAW chains such as `x5 <- long`, `x5 <- short`, `x5 <- long` with interleaved consumers.
- Add directed tests for queued RAW dependencies resolved by `forward_hold`, LSU forward, and WBU commit.
- Add interrupt tests that fire while the dispatch wait queue is occupied.
- Add memory ordering tests around store barriers and younger loads/stores.
- Consider making wait-queue depth configurable once the current single-entry design is stable.
- Consider replacing the combinational divider with a pipelined divider if synthesis/timing becomes a goal.
