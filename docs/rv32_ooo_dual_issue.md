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
| Physical integer registers | 48 |
| ROB entries | 16, generation tagged |
| Unified integer issue queue entries | 16, age prioritized |
| Nonblocking load queue entries | 8, ordered responses and precise flush discard |
| Store queue entries | 16, generation tagged, ROB-head write commit |
| Instruction cache | 1024-entry direct mapped, 8 outstanding reads |
| Fetch queue | 4-entry fall-through, dual input/output |
| Branch prediction | 1024-entry 2-bit BHT, cold backward-taken fallback, direct JAL target |

`core_top.sv` now instantiates the integrated out-of-order pipeline.
The former core is retained as `core_top_inorder.sv` for reference.

The out-of-order path handles integer ALU operations, NOPs, multiply
operations, aligned direct JALs, aligned conditional branches, loads, and
stores. Two ready independent operations can issue and complete in one cycle.
The nonblocking load queue allows younger independent work to execute while
older loads wait, supports multiple same-target AXI reads in flight, handles
split cross-word accesses, and drains flushed responses without exposing
their results.

Stores allocate queue entries at dispatch and calculate their address and
data out of order. A store may initiate its AXI write only when it reaches
the ROB head. The ROB may retire it after the full write request is accepted,
while the store unit drains the write response in the background. Younger
resolved non-alias loads may bypass older stores; unresolved or aliasing
stores block them. Store-head writes have priority over speculative loads,
and split cross-word misaligned stores are supported. A generation-tag check
prevents an old write response from clearing a newly allocated store entry
after a flush.

Division, JALR, CSR, fence, and system operations use a serialized executor
after all older out-of-order and memory work has completed.

## Front End

The nonblocking IFU can emit two sequential instructions each cycle and
keeps a 64-byte prefetch window. The fall-through fetch queue forms its
outputs from queued entries followed by same-cycle IFU inputs, so an empty
queue does not impose a fill bubble.

Conditional branches use a 1024-entry two-bit saturating-counter BHT. Cold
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
8. Store side effects begin only at the ROB head; write responses are drained
   before younger memory or serialized work may proceed.
9. Serialized side effects begin only after all older work is retired.
10. Traps, interrupts, branch events, and `minstret` updates observe
   retirement order.

The CLINT flushes the pipeline as soon as an exception or interrupt event is
accepted and holds it until the final registered CSR write has been
consumed. The CSR retirement counter accepts a two-bit retirement count and
handles low-word overflow into `minstret[h]`.

## Verification

- 13/13 directed out-of-order unit and integration tests pass.
- The issue-queue test demonstrates a younger ready operation bypassing an
  older blocked operation and verifies age priority across counter wrap.
- The IFU test verifies independent BHT entries and same-entry dual updates.
- The backend tests cover same-bundle RAW/WAW, dual issue, out-of-order
  completion, ordered retirement, and flush recovery.
- The load-queue test covers multiple outstanding loads, cross-word loads,
  and repeated-cycle flush response discard.
- The store-queue test covers unresolved and alias load blocking, non-alias
  bypass, cross-word writes, pre-commit flush discard, AXI backpressure, and
  old-response protection after same-index reallocation.
- ISA test completion is detected from retirement PCs rather than a
  front-end PC sample, so out-of-order stores cannot outrun the monitor.
- Verilator lint passes for both `ooo_hybrid_pipeline` and `core_top`; no
  combinational-loop (`UNOPTFLAT`) warning remains.
- RISC-V ISA regression passes 66/66 tests:
  - `rv32ui`: 42/42
  - `rv32um`: 8/8
  - `rv32mi`: 16/16
- Representative pure-integer tests exceed the previous approximately
  0.9-IPC single-issue result:
  - `rv32ui-p-add`: 515 instructions / 534 cycles, IPC 0.9644
  - `rv32um-p-mul`: 509 instructions / 528 cycles, IPC 0.9640
- RT-Thread Nano CoreMark one-iteration RTL smoke run:
  - correct CRC and `Correct operation validated`
  - 271,779 total ticks and 3.679460 CoreMark/MHz
  - 271,755 measured benchmark-window cycles
  - 0.90933 IPC in the measured workload window
- The one-iteration result is useful for cycle-accurate comparison, but is
  not an official CoreMark submission because its simulated duration is less
  than the required ten seconds.

CSR-, division-, branch-recovery-, and memory-alias-heavy workloads remain
constrained. The memory path has one write transaction in flight, gives a
ROB-head store priority over speculative loads, and does not yet forward data
from older stores to younger loads.

## CoreMark IPC Analysis

The BHT first reduced the one-iteration RT-Thread CoreMark workload from
318,244 to 308,817 measured window cycles. Moving loads into the nonblocking
out-of-order path then reduced it to 294,997 cycles. Retired instructions
remained 247,127, so IPC improved from 0.776533 before the BHT, to 0.800238
with the BHT, and to 0.837728 with out-of-order loads. Moving stores into the
out-of-order path and committing their writes at the ROB head reduced the
window again to 288,481 cycles and raised IPC to 0.856649. Expanding the BHT
from 256 to 1024 entries then reduced redirects from 4,514 to 3,889 and the
window to 287,459 cycles, raising IPC to approximately 0.85965. Expanding the
instruction cache from 256 to 1024 entries reduced the window to 284,566
cycles. Expanding the ROB and issue queue from 8 to 16 entries, with 48
physical registers, reduced it again to 271,755 cycles and raised IPC to
0.90933.

Verilator performance counters identified the original eight-entry ROB as the
largest dispatch bottleneck: it blocked dispatch in 129,491 of 284,566
measured cycles. The 16-entry configuration reduced ROB-blocked cycles to
106,699. A 32-entry experiment reached 270,332 measured cycles, only 0.52%
better than 16 entries, so the final design keeps the smaller configuration.

The CoreMark window includes 3,889 redirects and remains constrained by one
in-flight write transaction, store-head memory priority, and the lack of
store-to-load forwarding. Stores are no longer serialized
instructions: the measured serialized count fell from 14,304 to 234, with no
stores remaining in that class. The backend issued two instructions in
97,702 cycles and retired two instructions in 88,623 cycles, demonstrating
that dual issue and out-of-order memory overlap are active. Representative
pure-integer ISA tests still reach approximately 0.96 IPC.

## Verilator 5 Host Compatibility

On older x86-64 hosts where the prebuilt Verilator 5 binary requires a newer
glibc than the system provides, use the independent compatibility entry
point:

```sh
HOST_GLIBC_ROOT=/path/to/host-glibc-2.35 \
  scripts/verilator5-host-compat.sh alkaid_no_timeout DUMPWAVE=0
```

The script creates a private runtime under `build/verilator5-host-compat`,
invokes the existing build through command-line overrides, and leaves the
root and hardware-level Makefiles unchanged.
