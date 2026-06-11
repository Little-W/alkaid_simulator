# RV32 Out-of-Order Dual-Issue Design

## Goal

Replace the RV32 single-issue pipeline on `main` with a two-wide
out-of-order integer core while preserving the existing SoC interfaces,
precise architectural state, and serialized side-effect ordering.

## References Studied

- [RSD](https://github.com/rsd-devel/RSD), commit `7b65f6b`: the separation
  between rename, active list/ROB, issue queue, wakeup/select, and recovery.
- [BOOM rename documentation](https://docs.boom-core.org/en/latest/sections/rename-stage.html),
  source commit `af3023c`: physical-register maps, committed maps, busy
  tracking, stale destinations, and same-bundle rename bypass.
- [BOOM ROB documentation](https://docs.boom-core.org/en/latest/sections/reorder-buffer.html):
  in-order retirement, completion tracking, and precise recovery.
- [BOOM issue-unit documentation](https://docs.boom-core.org/en/latest/sections/issue-units.html):
  operand wakeup and age-prioritized selection.

The repository's historical `chaobiaoliang-new_waw-dev` branch was also
reviewed. It has useful two-lane fetch/decode and completion-ID ideas, but
does not provide physical register renaming or a precise ROB.

## Integrated Microarchitecture

| Property | Value |
| --- | --- |
| Fetch / decode / rename / dispatch width | 2 |
| Integer issue / completion / retirement width | 2 |
| Physical integer registers | 40 |
| ROB entries | 8, generation tagged |
| Unified integer issue queue entries | 8, age prioritized |
| Nonblocking load queue entries | 8, ordered responses and precise flush discard |
| Instruction cache | 256-entry direct mapped, 8 outstanding reads |
| Fetch queue | 4-entry fall-through, dual input/output |
| Branch prediction | 256-entry 2-bit BHT, cold backward-taken fallback, direct JAL target |

`core_top.sv` now instantiates the integrated out-of-order pipeline.
The former core is retained as `core_top_inorder.sv` for reference.

The out-of-order path handles integer ALU operations, NOPs, multiply
operations, aligned direct JALs, aligned conditional branches, and loads.
Two ready independent operations can issue and complete in one cycle.
The nonblocking load queue allows younger independent work to execute while
older loads wait, supports multiple same-target AXI reads in flight, handles
split cross-word accesses, and drains flushed responses without exposing
their results.

Stores, division, JALR, CSR, fence, and system operations use a serialized
executor after all older out-of-order work has retired. Stores remain a
front-end ordering barrier, so no younger load can pass an older store. The
serialized executor supports split cross-word misaligned stores and may start
in the cycle that the final older ROB entries retire, avoiding an unnecessary
empty cycle.

## Front End

The nonblocking IFU can emit two sequential instructions each cycle and
keeps a 64-byte prefetch window. The fall-through fetch queue forms its
outputs from queued entries followed by same-cycle IFU inputs, so an empty
queue does not impose a fill bubble.

Conditional branches use a 256-entry two-bit saturating-counter BHT. Cold
entries use backward-taken/forward-not-taken prediction, and precise branch
retirement trains up to two counters per cycle. Direct JAL targets are
predicted statically. Conditional branches execute out of order. At
retirement, the ROB compares the actual next PC with the predicted next PC.
A mismatch flushes the speculative backend and fetch queue, restores the
committed rename map, and redirects the IFU. `fence.i` invalidates the
instruction cache and discards stale outstanding fetch responses.

## Precise State And Recovery

1. Physical register zero is never allocated and always reads as zero.
2. Lane 1 observes lane 0's same-cycle map update for RAW and WAW
   dependencies.
3. A stale physical destination is freed only when its replacement retires.
4. Issue requires every used source operand to be ready.
5. Completion may occur out of order, but retirement is consecutive from
   the ROB head.
6. A flush restores the speculative map from the committed map and rebuilds
   the free list from committed mappings.
7. Flushed load responses are drained and discarded before serialized work
   may use the shared data-read channel.
8. Serialized side effects begin only after all older work is retired.
9. Traps, interrupts, branch events, and `minstret` updates observe
   retirement order.

The CLINT flushes the pipeline as soon as an exception or interrupt event is
accepted and holds it until the final registered CSR write has been
consumed. The CSR retirement counter accepts a two-bit retirement count and
handles low-word overflow into `minstret[h]`.

## Verification

- 12/12 directed out-of-order unit and integration tests pass.
- The issue-queue test demonstrates a younger ready operation bypassing an
  older blocked operation.
- The backend tests cover same-bundle RAW/WAW, dual issue, out-of-order
  completion, ordered retirement, and flush recovery.
- The load-queue test covers multiple outstanding loads, cross-word loads,
  and repeated-cycle flush response discard.
- Verilator lint passes for both `ooo_hybrid_pipeline` and `core_top`; no
  combinational-loop (`UNOPTFLAT`) warning remains.
- RISC-V ISA regression passes 66/66 tests:
  - `rv32ui`: 42/42
  - `rv32um`: 8/8
  - `rv32mi`: 16/16
- Representative pure-integer tests exceed the previous approximately
  0.9-IPC single-issue result:
  - `rv32ui-p-add`: 513 instructions / 536 cycles, IPC 0.9571
  - `rv32um-p-mul`: 507 instructions / 530 cycles, IPC 0.9566
- RT-Thread Nano CoreMark one-iteration RTL smoke run:
  - correct CRC and `Correct operation validated`
  - 294,997 measured benchmark cycles at 100 MHz
  - 3.389864 CoreMark/MHz
  - 0.837728 IPC in the measured workload window
- The one-iteration result is useful for cycle-accurate comparison, but is
  not an official CoreMark submission because its simulated duration is less
  than the required ten seconds.

Store-, CSR-, division-, and recovery-heavy workloads remain constrained by
the serialized execution path. Retirement-time store buffering is the next
major performance step and is required before this can be described as a
fully out-of-order memory core.

## CoreMark IPC Analysis

The BHT first reduced the one-iteration RT-Thread CoreMark workload from
318,244 to 308,817 measured window cycles. Moving loads into the nonblocking
out-of-order path then reduced it to 294,997 cycles. Retired instructions
remained 247,127, so IPC improved from 0.776533 before the BHT, to 0.800238
with the BHT, and to 0.837728 with out-of-order loads.

The result is below the previous approximately 0.9 IPC single-issue number
because this remains a hybrid core, not a fully out-of-order memory core.
The measured workload retired 14,304 serialized instructions, of which
14,066, or 98.34%, were stores. Every store still drains older out-of-order
work and blocks younger dispatch. The integer backend issued two instructions
in 76,740 cycles, and 63.61% of its issued instructions were issued during
dual-issue cycles, demonstrating that dual issue and out-of-order load overlap
are active. Removing the remaining store barrier requires a retirement-time
store queue with load/store ordering and precise recovery.
