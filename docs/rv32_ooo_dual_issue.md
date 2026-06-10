# RV32 Out-of-Order Dual-Issue Design

## Goal

Replace the RV32 single-issue pipeline on `main` with a two-wide
out-of-order integer core while preserving the existing SoC interfaces,
precise architectural state, and static branch prediction policy.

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
| Instruction cache | 256-entry direct mapped, 8 outstanding reads |
| Fetch queue | 4-entry fall-through, dual input/output |
| Branch prediction | Static backward-taken plus direct JAL target |

`core_top.sv` now instantiates the integrated out-of-order pipeline.
The former core is retained as `core_top_inorder.sv` for reference.

The out-of-order path handles integer ALU operations, NOPs, multiply
operations, aligned direct JALs, and aligned conditional branches.
Two ready independent operations can issue and complete in one cycle.

Loads, stores, division, JALR, CSR, fence, and system operations use a
serialized executor after all older out-of-order work has retired. The
serialized executor has independent AXI-Lite load/store state machines and
supports split cross-word misaligned accesses. It may start in the cycle
that the final older ROB entries retire, avoiding an unnecessary empty
cycle.

## Front End

The nonblocking IFU can emit two sequential instructions each cycle and
keeps a 64-byte prefetch window. The fall-through fetch queue forms its
outputs from queued entries followed by same-cycle IFU inputs, so an empty
queue does not impose a fill bubble.

Static prediction redirects fetch for backward conditional branches and
direct JALs. Conditional branches execute out of order. At retirement, the
ROB compares the actual next PC with the predicted next PC. A mismatch
flushes the speculative backend and fetch queue, restores the committed
rename map, and redirects the IFU. `fence.i` invalidates the instruction
cache and discards stale outstanding fetch responses.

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
7. Serialized side effects begin only after all older work is retired.
8. Traps, interrupts, branch events, and `minstret` updates observe
   retirement order.

The CLINT flushes the pipeline as soon as an exception or interrupt event is
accepted and holds it until the final registered CSR write has been
consumed. The CSR retirement counter accepts a two-bit retirement count and
handles low-word overflow into `minstret[h]`.

## Verification

- 11/11 directed out-of-order unit and integration tests pass.
- The issue-queue test demonstrates a younger ready operation bypassing an
  older blocked operation.
- The backend tests cover same-bundle RAW/WAW, dual issue, out-of-order
  completion, ordered retirement, and flush recovery.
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
- The official 10,000-iteration CoreMark run and a generated 100-iteration
  smoke image both entered the benchmark without functional errors, but did
  not finish within the available Icarus simulation time. No CoreMark score
  is claimed.

Memory-, CSR-, division-, and recovery-heavy workloads remain constrained
by the serialized execution path. Moving those classes into speculative
queues is the next major performance step; doing so requires retirement-time
store visibility and equivalent precise recovery guarantees.
