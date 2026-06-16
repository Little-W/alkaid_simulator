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
| Store queue entries | 16, generation tagged, byte-level forwarding |
| Outstanding write beats | 4, restricted to one AXI-Lite target at a time |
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
while a four-entry response metadata FIFO drains `B` responses in the
background. The entry remains available for forwarding until its final
response has returned and the ROB has advanced past it.

Younger regular-memory loads query every older store byte. An unresolved
older store blocks the load; otherwise each load byte selects the youngest
matching older store. Fully covered loads skip AXI, while partially covered
loads merge forwarded bytes with the memory response. Regular reads can
proceed while writes or `B` responses drain. MMIO remains conservatively
ordered, and the AXI-Lite interconnect locks outstanding writes to one target
to avoid response ambiguity without transaction IDs.

The dispatch-bypass path uses the same store-query interface as issue-queue
loads. A lane-0 load that is ready at dispatch computes its candidate address,
queries older stores with its newly allocated ROB tag, and directly enters
the load queue only when the query is safe. If the query finds a full or
partial forwarding match, the forwarding mask/data are passed into the load
queue in the same cycle. If an unresolved older store or MMIO ordering rule
blocks the query, the load is inserted into the issue queue and retried later.
The PRF read mux is driven by the bypass candidate rather than final issue
acceptance so the query can be formed without a combinational loop.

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
8. Store side effects begin only at the ROB head; regular-memory loads may
   overlap safe stores, but serialized work waits for all responses to drain.
9. Every forwarded load byte selects the youngest matching older store;
   unresolved stores and MMIO retain conservative ordering.
10. A store entry is reusable only after its final `B` response and after the
    ROB has advanced past the issued store.
11. Serialized side effects begin only after all older work is retired.
12. Traps, interrupts, branch events, and `minstret` updates observe
   retirement order.

The CLINT flushes the pipeline as soon as an exception or interrupt event is
accepted and holds it until the final registered CSR write has been
consumed. The CSR retirement counter accepts a two-bit retirement count and
handles low-word overflow into `minstret[h]`.

## Verification

- 14/14 directed out-of-order unit and integration tests pass.
- The issue-queue test demonstrates a younger ready operation bypassing an
  older blocked operation and verifies age priority across counter wrap.
- The IFU test verifies independent BHT entries and same-entry dual updates.
- The backend tests cover same-bundle RAW/WAW, dual issue, out-of-order
  completion, ordered retirement, flush recovery, and a dispatch-bypass load
  that fully forwards from an older store while the store's `B` response is
  still pending.
- The load-queue test covers full and partial forwarding, multiple
  outstanding loads, cross-word loads, and repeated-cycle flush response
  discard.
- The store-queue test covers byte-level youngest-store-wins forwarding,
  multi-store merge, unresolved and MMIO blocking, cross-word writes,
  multiple writes before old `B` responses, AXI backpressure, flush, and
  old-response protection after same-index reallocation.
- The interconnect write-order test covers same-target outstanding writes,
  cross-target locking, independent AW/W backpressure, and response drain.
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
  - 251,721 total ticks and 3.972652 CoreMark/MHz
  - 251,739 measured benchmark-window cycles
  - 247,133 retired instructions and 0.981703 IPC
  - 222 fully forwarded loads, 10,572 load/write-drain overlap cycles
  - maximum observed outstanding write beats: 1 in this workload
- The one-iteration result is useful for cycle-accurate comparison, but is
  not an official CoreMark submission because its simulated duration is less
  than the required ten seconds.

CSR-, division-, branch-recovery-, and memory-alias-heavy workloads remain
constrained. The memory path still has a single memory issue lane, and
AXI-Lite writes may be outstanding only to one target at a time.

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
0.90933. Byte-level forwarding, a four-entry write-response FIFO, and safe
regular read/write overlap then reduced the window to 251,855 cycles. Letting
dispatch-bypass loads use the same forwarding query path removed another
small conservative bubble, reducing the window to 251,739 cycles and raising
IPC to 0.981703, a 20,016-cycle or 7.37% improvement over `a1961ea`.

Verilator performance counters identified the original eight-entry ROB as the
largest dispatch bottleneck: it blocked dispatch in 129,491 of 284,566
measured cycles. The 16-entry configuration reduced ROB-blocked cycles to
106,699. A 32-entry experiment reached 270,332 measured cycles, only 0.52%
better than 16 entries, so the final design keeps the smaller configuration.

The current CoreMark window includes 3,894 redirects. Stores remain
non-serialized instructions, and regular loads overlap store write/response
drain in 10,572 cycles. The backend issued two instructions in 99,486 cycles
and retired two instructions in 89,340 cycles. CoreMark observed 222 fully
forwarded loads and no partially forwarded loads; directed tests cover the
partial case. The workload reached only one outstanding write beat, although
directed tests verify the implemented depth of four. Remaining IPC loss is
dominated by ROB-head waits, front-end/control-flow recovery, the single
memory issue lane, and serialized JALR/system execution.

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

The build copies testbench sources into `build/alkaid_tb` only when that
directory does not exist. Remove generated simulator copies before measuring
new RTL or testbench changes:

```sh
rm -rf build/alkaid_tb build/verilator_build build/alkaid_exec_verilator \
  build/compile.flg
```

For the current one-iteration RT-Thread image, run CoreMark and then collect
the exact benchmark window with:

```sh
HOST_GLIBC_ROOT=/path/to/host-glibc-2.35 \
  scripts/verilator5-host-compat.sh rt_thread_nano_coremark \
  COREMARK_ITERATIONS=1 DUMPWAVE=0

build/alkaid_exec_verilator/Vtb_top +dumpwave=0 \
  +itcm_init="$PWD/build/rt_thread_nano_coremark_1_tmp/main" \
  +perf_start_pc=80004748 +perf_stop_pc=800047a0 +perf_finish
```

The two performance-window PCs are the calls around the measured CoreMark
loop; derive them again from `main.dump` if the software image changes.
