# RV32 Out-of-Order Dual-Issue Design

## Goal

Replace the RV32 single-issue back end on `main` with a two-wide
out-of-order engine while retaining the existing static backward-taken
branch predictor and the SoC interfaces.

## References Studied

- [RSD](https://github.com/rsd-devel/RSD), commit `7b65f6b`: a SystemVerilog
  RV32 out-of-order superscalar core. The implementation informed the split
  between rename, active-list/ROB, issue queue, wakeup/select, and recovery.
- [BOOM rename documentation](https://docs.boom-core.org/en/latest/sections/rename-stage.html),
  source commit `af3023c`: physical-register map table, committed map table,
  busy table, free list, stale destination handling, and same-bundle rename
  bypass.
- [BOOM ROB documentation](https://docs.boom-core.org/en/latest/sections/reorder-buffer.html):
  in-order retirement, completion bits, and precise recovery.
- [BOOM issue-unit documentation](https://docs.boom-core.org/en/latest/sections/issue-units.html):
  operand wakeup and age-prioritized issue selection.

The repository's historical `chaobiaoliang-new_waw-dev` branch was also
reviewed. It contains useful two-lane fetch/decode and completion-ID ideas,
but it does not implement physical register renaming or a precise ROB and
therefore is not used as the OoO base.

## Initial Microarchitecture

| Property | Value |
| --- | --- |
| Decode / rename / dispatch width | 2 |
| Integer issue width | 2 |
| Commit width | 2 |
| Physical integer registers | 40 |
| ROB entries | 8 |
| Unified issue queue entries | 8 |
| Branch prediction | Existing static backward-taken predictor |

The first integration stage serializes memory, CSR, system, and control-flow
operations. Integer ALU and multiply/divide operations may execute out of
order and issue two per cycle when operands and functional units are ready.
This preserves precise side effects while the LSU and branch recovery paths
are converted.

## Required Invariants

1. Physical register zero is never allocated and always reads as zero.
2. Lane 1 observes lane 0's rename-map update for same-cycle RAW and WAW
   dependencies.
3. A stale physical destination is freed only when its replacing instruction
   retires.
4. Issue requires every used source operand to be ready.
5. Completion may occur out of order, but retirement is consecutive from the
   ROB head.
6. A flush restores the speculative map from the committed map and rebuilds
   the free list from committed mappings.
7. Stores, CSR writes, traps, and interrupts become architecturally visible
   only at retirement.

## Implementation Sequence

1. Land and unit-test rename, PRF, issue queue, and ROB. **Complete.**
2. Add two-instruction fetch buffering and dual decode.
3. Replace the current HDU/dispatch path with rename, ROB allocation, and
   issue-queue dispatch.
4. Add two integer execution lanes and physical-register wakeup/writeback.
5. Route retirement to the architectural/debug/CLINT-visible state.
6. Integrate serialized LSU/CSR/control flow, then relax serialization where
   precise recovery has been verified.
7. Run ISA regression, directed OoO tests, CoreMark, and compare committed
   instruction traces against the baseline.

## Implemented Foundation

The first implementation milestone includes:

- Two-wide physical-register rename with committed-map recovery.
- Four-read/two-write physical register file with writeback bypass.
- Eight-entry age-prioritized issue queue with two wakeup and issue ports.
- Eight-entry generation-tagged ROB with out-of-order completion, result
  storage, and two-wide in-order retirement.
- Two pipelined integer ALUs connected through an integrated OoO back end.
- Directed tests that demonstrate same-bundle RAW/WAW handling, dual issue,
  younger-independent completion ahead of an older blocked instruction,
  ordered retirement, and flush recovery.

The integrated integer back end is intentionally a staging boundary. It is
not yet the processor top: fetch/decode, branch recovery, LSU, CSR, traps, and
the SoC-visible retirement path still need to be connected before the core is
complete.
