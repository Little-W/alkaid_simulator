# OoO-lite Dual-Issue RV32IM Core Architecture

Last updated: 2026-06-28

Branch: `ooo_lite_dual_issue_4p2`

This document defines a small, RTL-friendly dual-issue out-of-order architecture for the Alkaid core.  The target is not a large out-of-order machine.  The target is a practical RV32IM core that can plausibly reach about `4.2 CoreMark/MHz` with 1-cycle local SRAM / DCache hits, WNS margin around `+0.1 ns`, and a clear migration path from the current scoreboard-based prototype.

## 0. Design Positioning

Primary ISA target:

- `RV32IM`.
- Keep optional extensions out of the first milestone.
- Do not optimize first for RV64, C, A, Zb, or privileged features beyond what the existing system needs.

Main principles:

- The core must expose a real OoO backend structure: rename or equivalent dependency mapping, free-list or equivalent producer allocation, ROB, issue queue, wakeup/select, bypass, LSQ, branch recovery, and in-order commit.
- Keep architectural state precise through in-order ROB commit.
- Allow limited out-of-order issue only where it removes common CoreMark bubbles.
- Avoid a large ROB, large IQ, oversized PRF, multiple LSU, multi-ported DCache, aggressive memory disambiguation, and deep speculative machinery.
- Prefer short timing paths and clear recovery over maximal pairing rate.
- For the current FPGA softcore target, route B (`scoreboard + operand-holding RS + ROB`) is the preferred near-term implementation.  Route A (`PRF-style OoO`) remains the clean growth path if timing and area allow it.

## 0.1 Required OoO Blocks

The implementation must contain these architectural blocks.  The storage choice may differ between route A and route B, but the behavioral responsibility must exist.

- Rename Table / RAT / RMT, or an equivalent dependency map in the scoreboard route.
- Free List, or an equivalent producer/slot allocator for operand-holding RS entries.
- ROB for in-order commit, precise exception, and recovery age tracking.
- Unified or split Issue Queue.
- Wakeup / Select.
- Physical Register File, or an equivalent operand-holding reservation station.
- Bypass / Forwarding network.
- Load Queue / Store Queue.
- Branch checkpoint / recovery.
- In-order commit.

Two implementation routes are allowed:

Route A: PRF-style OoO

- Rename allocates a new physical register for each writing uop.
- Issue queue stores physical source tags and ready bits.
- Writeback updates PRF and broadcasts physical wakeup tags.
- ROB commits in order and releases old physical registers.
- This is structurally clean and easier to extend, but PRF ports, rename/free-list, and wakeup/select add area and timing pressure.

Route B: OoO-lite / Scoreboard + Reservation Station

- Scoreboard tracks architectural-register producer readiness.
- Reservation station stores operands or producer tags.
- ROB still handles in-order commit, precise exception, branch recovery, and store commit.
- Wakeup/select issues ready uops out of order within a small window.
- This has less rename/PRF pressure and is the preferred FPGA-first path, but it gives less WAW/WAR freedom than route A.

Recommended starting parameters:

| Item | MVP | Growth Limit |
| --- | ---: | ---: |
| Fetch width | 2 instr/cycle | 2 |
| Decode width | 2 instr/cycle | 2 |
| Rename width | 2 uops/cycle | 2 |
| Dispatch width | up to 2 uops/cycle | 2 |
| Issue width | up to 2 uops/cycle | 2 |
| Commit width | up to 2 uops/cycle | 2 |
| Unified issue queue | 12 entries | 16 entries |
| ROB | 24 entries | 32 entries |
| Integer PRF / operand RS storage | A: 48 PRF, B: 12 operand entries | A: 56 PRF, B: 16 operand entries |
| Load queue | 6 entries | 8 entries |
| Store queue | 6 entries | 8 entries |
| MUL | 2-3 cycle pipelined | 2-cycle pipelined |
| DIV | iterative | iterative |
| BHT | 128-256 entries | 256 |
| BTB | 32 entries | 64 |
| RAS | 4 entries | 8 |

## 1. Overall Architecture

```text
                         +-----------------------------+
                         |       Redirect / Flush      |
                         |  branch resolve, exception  |
                         +--------------^--------------+
                                        |
+---------+    2 instr    +-------------+-------------+
|  IF1    | ------------> | IF2 / Fetch Buffer         |
| PC+BPU  |               | 2-slot aligned fetch packet|
+----+----+               +-------------+-------------+
     |                                  |
     | pred pc                          | up to 2 instr
     v                                  v
+----+----------------------------------+----+
| Decode / Rename / Pair Check / Dispatch   |
| - RV32IM decode                            |
| - intra-packet dependency check            |
| - RAT lookup and PRF destination allocate  |
| - ROB allocation in program order          |
| - IQ / LQ / SQ allocation                  |
+---------------------+----------------------+
                      | up to 2 uops
                      v
        +-------------+-------------+
        |  Unified Issue Queue      |
        | 12-16 entries             |
        | - PRF source tags/ready   |
        | - wakeup                  |
        | - oldest-ready select     |
        +------+------+-------------+
               |      |
       issue 0 |      | issue 1
               v      v
       +-------+--+  +-+----------------+
       |  EX0     |  |       EX1        |
       | ALU      |  | ALU              |
       | Branch   |  | LSU addr/data    |
       | CSR-lite |  | MUL pipe / DIV   |
       +----+-----+  +----+-------------+
            |             |
            | result / wakeup / exception
            v             v
       +----+-------------+----+
       | Writeback / Complete  |
       | - PRF writeback       |
       | - wakeup broadcast    |
       | - ROB ready bits      |
       +-----------+-----------+
                   |
                   | in order, up to 2
                   v
          +--------+---------+
          | ROB Commit       |
          | free old PRF     |
          | CSR, stores      |
          +------------------+
```

The macro view is dual-issue and limited out-of-order.  The physical implementation should be split into more stages than the macro view when it helps timing.

## 2. Four Macro Pipeline Stages

Stage 1: Fetch / Branch Prediction

- Generate current fetch PC.
- Query small BHT and optional BTB/RAS.
- Fetch up to 2 aligned RV32 instructions.
- Attach prediction metadata: predicted taken, predicted target, BHT index/counter snapshot, BTB hit, RAS action, fetch PC.

Stage 2: Decode / Rename / Dispatch

- Decode up to 2 RV32IM instructions into uops.
- Run simple pair rules for the two decoded uops.
- Read rename map table and allocate ROB entries in program order.
- Allocate destination physical registers for writing uops.
- Capture old physical destination for later free at commit.
- Allocate unified IQ entries for executable uops.
- Allocate LQ/SQ entries for memory uops.
- Dispatch only the older uop if the pair is unsafe.

Stage 3: Issue / Execute / Memory

- Unified IQ selects up to 2 ready uops.
- Selected uops read PRF operands, use captured RS operands, or select local bypass sources.
- EX0 handles ALU and branch resolve.
- EX1 handles ALU, LSU address generation, load/store data path, MUL pipe input, and DIV start.
- LSU is single-issue: at most one memory uop issues per cycle.
- Results write PRF, wake dependent IQ entries, and mark ROB entries ready.

Stage 4: Writeback / Commit

- Write completed integer results to PRF.
- Broadcast wakeup tags to the IQ.
- Commit up to 2 oldest ready entries in order.
- Retire architectural rename map at commit and free old physical registers.
- Stores write memory only after commit permission.
- Exceptions and branch redirects flush younger work precisely.

## 3. Recommended Physical Pipeline

The RTL should not force the design into four physical cycles.  Recommended split:

```text
IF1: PC select + BPU lookup request
IF2: instruction fetch + prediction finalize + fetch buffer enqueue
ID : decode + pair legality + RAT lookup + allocation request
DP : rename map update + ROB/IQ/LSQ enqueue
IS : ready select + PRF read + bypass select + issue register
EX : ALU / branch / LSU / MUL stage 0 / DIV start
MEM: 1-cycle SRAM data return or LSU response register
WB : PRF writeback + wakeup + ROB ready
CM : in-order ROB commit + old PRF free
```

Implementation notes:

- `ID` and `DP` may be one stage at first, but separating rename allocation from decode is the main timing escape hatch.
- `IS` should register selected uops before heavy EX muxing.
- PRF read may be in `IS` or split into `IS1/IS2` if WNS requires it.
- `WB` should broadcast only compact tags, not full decode bundles.
- `CM` should retire ROB state and free old physical registers without feeding long combinational paths back into same-cycle rename.

## 4. Frontend Design

### 4.1 Fetch Width and Alignment

- Fetch 64 bits per cycle from local SRAM / ICache when aligned.
- Decode two 32-bit instructions per cycle.
- First milestone does not include compressed instruction unpacking in the 2-wide critical path.
- If C is added later, use a predecode/fetch-buffer boundary so C expansion does not lengthen IF1 PC selection.

### 4.2 Fetch Buffer

Use a small 4 to 6 packet fetch buffer.  Each packet contains:

- `valid[1:0]`.
- `pc0`, `pc1`.
- raw instruction words.
- prediction metadata per slot.
- packet sequence id or fetch age.

The fetch buffer decouples SRAM access from decode stalls caused by ROB/IQ/LSQ backpressure.

### 4.3 Branch Prediction

MVP frontend:

- 128 or 256-entry 2-bit BHT.
- Static fallback: backward taken, forward not taken.
- Optional 32-entry direct-mapped or 2-way BTB.

Recommended frontend after MVP:

- 64-entry BTB.
- 256-entry 2-bit BHT.
- 4 or 8-entry RAS.

Avoid TAGE, perceptron, large global predictors, and multi-cycle direction predictor dependencies in IF1.

### 4.4 Decode Pair Policy

For two decoded instructions `uop0` and `uop1` in the same packet:

- `uop0` is always older.
- First milestone only accepts pairs where at least one side is ALU:
  `ALU+ALU`, `ALU+Load`, `ALU+Store`, `ALU+conditional-Branch`, and `ALU+MUL`.
- If `uop0` produces a source of `uop1`, dispatch `uop0` only.
- If both are memory operations, dispatch `uop0` only.
- If both require the same exclusive execution resource, dispatch `uop0` only.
- If both write the same non-zero `rd`, dispatch `uop0` only in MVP.
- If `uop0` may redirect control flow, dispatch `uop0` only.
- If `uop1` is branch and `uop0` writes a branch source, dispatch `uop0` only.
- `Load+Load`, `Store+Store`, `Load+Store`, `Branch+Branch`, `MUL+LSU`,
  `DIV`, `CSR`, `SYS`, and `AMO` pairs are out of the first milestone.
- Otherwise dispatch both if ROB/IQ/LQ/SQ space is available.

This keeps dual decode local and predictable.  More aggressive same-cycle dependency forwarding can wait until profiling proves it is needed.

## 5. Dependency Tracking, ROB, Operand Storage, and IQ

The backend may be implemented as route A or route B.

- Route A uses RAT/RRAT, free list, integer PRF, and physical-register wakeup tags.
- Route B uses an architectural-register scoreboard plus operand-holding RS entries, while still keeping ROB, IQ/wakeup/select, LSQ, recovery, and in-order commit.

The two routes should share the same external backend contract: decoded uops enter a small OoO window, ready uops issue out of order, results wake dependents, ROB commits in order, and recovery kills younger work precisely.

### 5.1 Rename Map

Route A uses integer register renaming.  The map table holds the current speculative physical producer for each architectural register.

```systemverilog
typedef struct packed {
    logic        valid;
    logic [5:0]  preg;
} rat_entry_t;
```

Rules:

- `x0` maps to a hardwired zero source and never allocates a physical register.
- Each writing uop allocates one new physical destination.
- Source tags are read from the current speculative RAT before destination updates.
- For two-wide rename, `uop1` source lookup must see `uop0` destination if `uop0.rd == uop1.rs*`.
- The ROB stores the old physical destination so it can be freed at commit.
- On branch mispredict or exception, restore the RAT from the committed RRAT, or rebuild from surviving ROB entries if that closes timing more easily.

Recommended sizes:

- 32 architectural integer entries in RAT and RRAT.
- 48 physical integer registers for MVP.
- 56 physical integer registers after CoreMark profiling if free-list pressure appears.

### 5.2 Free List

The free list provides up to two physical registers per cycle.

MVP implementation:

- Bit-vector free list with priority encoders for `alloc0` and `alloc1`.
- Commit frees up to two old physical registers.
- Flush restores free state from RRAT plus surviving ROB, or uses checkpointed free-list state if already available.
- Keep allocation and free-list update in the dispatch/rename stage, not in issue select.

Timing notes:

- PRF count is small, so a bit-vector free list is acceptable.
- If WNS degrades, register `alloc0/alloc1` grants and split decode from rename.
- Do not put full free-list rebuild on the IF redirect critical path.

### 5.3 ROB Entry

Use a 24-entry ROB first, with growth to 32 entries after timing and profiling.

```systemverilog
typedef struct packed {
    logic        valid;
    logic        ready;
    logic [31:0] pc;
    logic [31:0] inst;
    uop_kind_e   kind;

    logic [4:0]  rd_arch;
    logic        rd_we;
    logic [5:0]  rd_phys;
    logic [5:0]  old_rd_phys;

    logic        exception;
    logic [3:0]  exception_cause;

    logic        is_branch;
    logic        branch_mispredict;
    logic [31:0] redirect_pc;

    logic        is_store;
    logic [2:0]  lq_id;
    logic [2:0]  sq_id;
} rob_entry_t;
```

The ROB provides:

- in-order commit;
- precise exception;
- branch recovery age boundary;
- store commit permission;
- old physical register free at commit;
- a compact age/tag for flush and LSQ ordering.

It is intentionally small.  It should not become a large speculative window.

### 5.4 Integer Physical Register File

Recommended PRF:

- 48 entries first, 56 max for this target.
- 32-bit data for RV32.
- Four read ports are ideal for true 2-wide issue, but may be expensive on FPGA.
- Two write ports are preferred for ALU/LSU/MUL result bandwidth, with WBU buffering if needed.

Timing-friendly options:

- Read PRF in `IS` and register operands before `EX`.
- Use local EX bypass banks for fixed-latency ALU results.
- Allow lane1 to use bypassed operands when the producer has already written a local result bank.
- If 4R2W PRF is too costly, use replicated LUTRAM/register-file banks or a 2R1W PRF plus operand capture in IQ for the second issue slot.

Do not route PRF read data through decode, branch redirect, or frontend control in the same cycle.

### 5.5 Unified Issue Queue / Reservation Station Entry

Use a unified 12-entry IQ/RS in MVP, growing to 16 only after timing proof.  Route A stores physical source tags and reads PRF operands at issue.  Route B stores source tags plus captured operands when available.

```systemverilog
typedef struct packed {
    logic        valid;
    logic [4:0]  age;
    uop_kind_e   kind;
    exec_pipe_e  pipe_mask;

    logic [5:0]  src1_preg;
    logic [5:0]  src2_preg;
    logic        src1_ready;
    logic        src2_ready;
    logic [31:0] src1_value;  // route B or optional operand capture
    logic [31:0] src2_value;  // route B or optional operand capture

    logic [5:0]  dst_preg;
    logic        dst_we;
    logic [4:0]  rob_id;
    logic [31:0] pc;
    logic [31:0] imm;

    logic        pred_taken;
    logic [31:0] pred_target;
    logic [7:0]  bpu_meta;

    logic [2:0]  lq_id;
    logic [2:0]  sq_id;
    logic [1:0]  mem_size;
    logic        mem_unsigned;
} iq_entry_t;
```

Ready tracking:

- Route A: a source is ready if the producer physical register is already ready in the PRF ready table.
- Route A: a source becomes ready when a wakeup tag matches its physical source tag.
- Route B: a source is ready if the scoreboard producer is complete or an operand has already been captured into the RS entry.
- Route B: wakeup either captures the result value into the RS entry or marks the entry to use a local bypass bank.
- IQ/RS stores source tags and readiness; it stores full source values only for route B or when route A uses operand capture to reduce PRF read ports.

### 5.6 Wakeup

Completion broadcasts:

- `valid`.
- `dst_preg`.
- `rob_id`.
- `result_class`.

Wakeup rules:

- Route A IQ compares `src*_preg` against up to two completion physical tags per cycle.
- Route B RS compares producer tags, or architectural producer ids, against up to two completion tags per cycle.
- If matched, set `src*_ready=1` and optionally capture result data.
- Route A PRF ready table sets `ready[dst_preg]=1` at completion.
- Route B scoreboard marks the producer ready only if the completing producer is still the latest producer for that architectural register.
- Load data wakeup is one cycle later than address issue for 1-cycle hit memory.
- MUL wakeup occurs at pipeline output.

Timing simplification:

- 12 IQ entries x 2 sources x 2 wakeup tags is acceptable but should be treated as a likely critical path.
- Do not broadcast full uop bundles.
- Route A should not search by architectural register after rename.  Route B may compare architectural producer ids, but the window must stay small and registered if timing degrades.
- Register wakeup before select if WNS degrades; keep a separate fast EX-local ALU bypass for the most common next-cycle dependency.

### 5.7 Route B Scoreboard Contract

Route B still needs a real OoO contract; it must not degrade into a simple in-order wait FIFO.

Scoreboard entry:

```systemverilog
typedef struct packed {
    logic        busy;
    logic        ready;
    logic [4:0]  producer_id;
    logic        pending_wb;
    logic        is_load;
    logic        is_mul;
} sb_entry_t;
```

Route B rules:

- `x0` is never busy.
- Dispatch of a writing uop sets `busy=1`, `ready=0`, and `producer_id=rob_id`.
- RS entries store source ready bits, source tags, and either source values or bypass-bank selectors.
- Completion broadcasts producer tags and data to wake RS entries.
- ROB commit remains in program order.
- Branch recovery kills younger RS/LQ/SQ/ROB entries and restores the scoreboard from surviving ROB entries or a compact checkpoint.

## 6. Issue and Select Rules

Each cycle, select up to two ready uops:

1. Candidate ready condition:
   - entry valid;
   - all required operands ready;
   - target resource available;
   - memory ordering permits issue;
   - ROB entry not killed;
   - DIV unit available for DIV/REM.
2. First issue slot:
   - choose oldest ready uop;
   - prefer ready branch among the oldest few if it is close in age, so redirect resolves early;
   - never starve older memory or DIV operations.
3. Second issue slot:
   - choose oldest ready uop younger than or different from slot 0;
   - no resource conflict with slot 0;
   - at most one memory operation;
   - at most one branch;
   - do not issue MUL and LSU together in MVP if they share EX1 input mux or result port;
   - do not issue two operations that need the same single writeback slot unless completion latency differs or there is buffering.

Recommended pipe mapping:

| Uop class | EX0 | EX1 |
| --- | --- | --- |
| ALU | yes | yes |
| Branch/JAL/JALR | yes | no in MVP |
| Load | no | yes |
| Store | no | yes |
| MUL | no | yes |
| DIV/REM | no | start on EX1 |
| CSR/system | EX0 or serialized | no |

High-value pairings:

- ALU + ALU.
- ALU + Load.
- ALU + Store.
- ALU + Branch.
- ALU + MUL.

Restricted pairings:

- Load + Load: not supported.
- Store + Store: not supported.
- Load + Store: not supported in MVP.
- Branch + Branch: not supported.
- MUL + LSU: avoid in MVP if EX1 is shared.
- Same destination pair: not supported in same-cycle dispatch MVP.

### 6.1 Required Window Behavior

The dual-issue target must not remain an adjacent-pair machine.  Decode may use
conservative pair checks, but once uops are in the backend, issue/select must be
able to skip over a waiting dependent uop and issue a younger ready uop when all
of the following are true:

- the younger uop has no RAW/WAW dependency on older unready producers;
- the younger uop is not behind an unresolved ordering barrier;
- branch, CSR, SYS, fence, illegal, and store-commit ordering rules are
  preserved;
- the target execution resource is free;
- the ROB can still commit in program order.

This is the key difference between the intended OoO-lite core and the current
prototype wait-slot behavior.  If decoded lane1 depends on lane0, the frontend
should eventually be able to dispatch both into the IQ/RS, let lane1 wait on
the producer tag, and still allow later independent ALU/load/MUL work to issue
from the window.

Timing-friendly first implementation:

- 8-entry operand-holding IQ/RS before growing to 12 entries.
- Register wakeup results into source-ready bits before select if WNS is tight.
- Use compact resource class bits: `can_ex0`, `can_ex1`, `is_mem`, `is_branch`,
  `is_mul`, `is_barrier`.
- Select slot 0 as oldest ready.
- Select slot 1 as oldest ready excluding slot 0 and resource conflicts.
- Do not include full operand data in the select comparator path.
- Do not perform branch recovery, scoreboard rebuild, and frontend redirect in
  one long combinational chain.

## 7. Execution Units

### 7.1 EX0

EX0 contains:

- integer ALU;
- branch compare;
- branch target calculation;
- branch resolve and redirect generation;
- optional simple CSR path;
- simple exception generation for illegal/system cases.

EX0 should be optimized for:

- ALU-to-branch bypass;
- fast branch resolution;
- short redirect path back to IF1;
- low fanout prediction update metadata.

### 7.2 EX1

EX1 contains:

- integer ALU;
- LSU address generation;
- load/store data formatting;
- store data capture;
- MUL pipeline input;
- iterative DIV start/control.

EX1 should be optimized for:

- ALU + Load pair throughput;
- 1-cycle load hit return path;
- store address/data readiness tracking;
- clean arbitration among LSU, MUL, DIV result sources.

### 7.3 MUL

MVP:

- 3-cycle pipelined multiplier if timing is tight.
- Accept one MUL every cycle if area/timing allow; otherwise one every 2 cycles is acceptable for MVP but likely costs CoreMark.

Performance target version:

- 2-cycle pipelined multiplier.
- Result writes PRF, wakes IQ, and marks the ROB entry ready at pipe output.
- MUL can pair with an independent ALU on EX0.

Avoid bit-serial multiplier as the default because CoreMark matrix code is multiply-sensitive.

### 7.4 DIV

- Iterative divider.
- One outstanding DIV in MVP.
- DIV issue keeps its ROB entry pending until done.
- Younger independent ALU/load work may continue as long as ROB/IQ space is available and commit head is not blocked too long.

CoreMark does not make DIV the primary target.

## 8. Bypass and Forwarding

Required bypasses:

- EX0 ALU result to next-cycle EX0/EX1 operands.
- EX1 ALU result to next-cycle EX0/EX1 operands.
- WB/PRF/RS completed result to IQ wakeup and optional operand capture.
- Load data to dependent issue after 1-cycle hit latency.
- MUL output to IQ wakeup and next eligible issue.
- Commit writeback to decode operand read.

Recommended timing model:

```text
cycle N   : ALU produces result at EX end
cycle N+1 : dependent ALU/branch can issue with EX bypass

cycle N   : load address issued
cycle N+1 : SRAM hit data returns, wakeup/write complete
cycle N+2 : dependent consumer issues
```

Goal:

- ALU-to-ALU dependency has no extra bubble beyond normal pipeline forwarding.
- ALU-to-branch has no extra bubble when branch is waiting in IQ.
- Load-use penalty is usually 1 cycle with 1-cycle SRAM hit.
- Load-to-branch should avoid additional dispatch-side stalls by waiting in IQ and waking from load completion.

Do not build a full crossbar from every future pipeline latch to every source mux.  The first implementation should have compact registered result buses:

- `ex0_fwd`.
- `ex1_fwd`.
- `mem_fwd`.
- `mul_fwd`.
- `commit_fwd`.

## 9. LSQ and Memory

### 9.1 Load Queue

MVP LQ: 6 entries.

Each entry:

- valid;
- ROB id;
- address valid;
- address;
- size;
- unsigned flag;
- completed;
- exception;
- age.

Load issue rule:

- A load may issue when its operands are ready and no older store has unknown address.
- If older store addresses are all known and none match, issue to memory.
- If an older committed or ready store has exact address match and data ready, optional store-to-load forwarding may supply data.
- If an older store has same word but incompatible byte mask, wait or conservatively replay in later optimization.

### 9.2 Store Queue

MVP SQ: 6 entries.

Each entry:

- valid;
- ROB id;
- address ready;
- address;
- data ready;
- data;
- byte mask;
- committed;
- completed.

Store rules:

- Store address/data may be generated out of order.
- Store must not write memory until its ROB entry commits.
- Commit marks store as allowed to drain.
- Store drain uses the single LSU port.
- If store drain conflicts with a demand load, choose a fixed policy.  For CoreMark, prefer demand load unless SQ is close to full.

### 9.3 Memory Ordering Policy

Conservative policy:

- No aggressive speculative loads.
- Load waits behind older unknown-address stores.
- Load can pass older known-address non-conflicting stores.
- Store writes memory in commit order.
- Fences, CSR, exceptions, and MMIO-like regions serialize.

This avoids a memory dependence predictor while still helping common CoreMark load/ALU overlap.

### 9.4 LSU Hot Data Cache

To reduce CoreMark load-to-branch bubbles without adding a full DCache or a
second LSU, the MVP may include a tiny LSU-local hot cache.

Recommended performance checkpoint configuration:

- 256 direct-mapped entries.
- One SRAM beat per entry.
- Valid bit plus byte-valid mask per entry.
- Tag derived from DTCM beat address.
- Fill on normal load response.
- Update on store address/data handshake using the store byte mask.
- Hit returns through the normal LSU writeback/bypass path and suppresses the
  external read request.

Observed sizing behavior on CoreMark:

- 32 entries crossed the first `3.0 CoreMark/MHz` checkpoint.
- 64 entries reduced timed load-to-branch queue stalls to almost zero and
  improved to about `3.11 CoreMark/MHz`.
- 128 entries kept improving real LSU AR traffic with almost the same score.
- 256 entries removed timed `load q_bjp` stalls in the measured run and is the
  current performance-first checkpoint.

Timing fallback:

- If Vivado reports the hot-cache read/tag path as critical, reduce to 128
  entries first.  The measured performance loss versus 256 entries is tiny.
- If 128 entries is still critical, register the tag/data read and accept a
  one-cycle hot-hit latency, or use a small 64-entry version for the first
  timing-clean FPGA checkpoint.

Strict hit constraints:

- DTCM/local SRAM range only.
- Exact beat/tag match only.
- Required bytes must all be valid.
- No hit for split or cross-beat misaligned accesses.
- External read requests still wait while older store/write response state is
  pending.
- A hot-cache hit may return while an older store response is pending, but only
  if the store has already updated the local hot-cache line by exact byte mask
  and the requested bytes are all valid.
- No hit while an older read response is pending.
- No AMO, MMIO, fence, CSR, or exception bypassing.

Design intent:

- This is a precise hot-data forwarding cache, not a general speculative DCache.
- It helps repeated pointer/object loads and recent store/load reuse in
  CoreMark list/state code.
- Recent stores use the same hot-cache storage as a tiny store-to-load
  forwarding buffer; no separate multi-entry speculative LSQ is implied.
- It does not create multiple outstanding misses or memory dependence
  prediction.
- The hit path must stay small enough for timing; if Vivado reports it as
  critical, register the hit/result and accept a one-cycle hot-hit latency.

## 10. Branch Predictor

MVP:

- 128-entry 2-bit BHT.
- Backward-taken/forward-not-taken fallback.
- Branch resolve in EX0.
- Update on resolved conditional branches.

Performance target:

- 256-entry 2-bit BHT.
- 32 to 64-entry BTB.
- 4 to 8-entry RAS.
- Optional simple loop-exit assist only if existing BPU code already closes timing.

BTB entry:

```systemverilog
typedef struct packed {
    logic        valid;
    logic [TAGW-1:0] tag;
    btb_kind_e   kind;
    logic [31:0] target;
    logic        lru;
} btb_entry_t;
```

BHT:

- 2-bit saturating counters.
- Index by `pc[IDX]` or simple `pc ^ ghr` if timing allows.
- Keep GHR small, for example 6 to 8 bits, if used at all.

`bpu_dev` reference:

- Reference branch: `bpu_dev` (`a04e1344 bpu: Optimize dynamic branch predictor`).
- Useful ideas to borrow:
  - 2-way set-associative BTB for target/kind caching.
  - Small GShare BHT with prediction-time GHR snapshot.
  - BTFN fallback when the BHT counter is weak.
  - Registered predictor update side to keep EX/IF feedback off the critical
    path.
- Do not directly replace the current predictor with the `bpu_dev` files.  That
  branch uses a PC-only predictor interface and an older frontend contract; the
  current dual-issue frontend carries two-slot fetch/decode metadata and must
  preserve that boundary.

RAS:

- Push on call.
- Pop on return.
- Flush or repair conservatively on mispredict.

Recovery:

- EX0 branch resolve compares actual direction/target against prediction.
- On mismatch, generate redirect PC and younger flush boundary using ROB id.
- Flush IF/ID/fetch buffer packets younger than branch.
- Kill IQ, LQ, SQ, and ROB entries younger than branch.
- Restore RAT from a branch checkpoint or rebuild RAT/free-list state from RRAT plus surviving ROB entries.  For 24-32 entries, rebuilding is acceptable if it stays off the IF redirect critical path.

Avoid:

- TAGE as default.
- perceptron predictor.
- large global history predictor.
- multi-cycle predictor lookup in the IF1 critical path.

## 11. Commit and Recovery

### 11.1 Commit Rules

Each cycle:

- Inspect ROB head and next entry.
- Commit head if valid and ready, with no exception or unresolved redirect.
- Commit second entry only if head committed and second is also ready.
- Commit remains strictly in program order.
- RRAT updates and old physical-register frees occur at commit.
- Store commit grants SQ drain permission.
- CSR/system/fence operations serialize as needed.
- Exceptions stop at the faulting entry and flush younger work.

Two-entry commit restrictions:

- If both committing entries free old physical registers, free-list must accept two frees or buffer one free.
- If both committing entries are stores, SQ drain may still serialize through the single LSU.
- CSR/system/fence entries may restrict second commit when ordering rules require it.

### 11.2 Rename Recovery

On branch mispredict or exception:

1. Mark all younger ROB entries invalid.
2. Kill IQ entries whose ROB id is younger than the flush point.
3. Kill LQ/SQ entries whose ROB id is younger than the flush point.
4. Restore RAT and free-list state:
   - use a branch checkpoint if implemented; or
   - start from RRAT and scan surviving ROB entries from oldest to youngest, applying each valid `rd_we && rd != 0` rename.
5. Redirect fetch to recovery PC.

Because ROB is only 24 to 32 entries, rebuild is still small.  The redirect can happen immediately while rename/free-list repair completes in the backend.

### 11.3 Precise Exception

- Exceptions are recorded in the ROB entry.
- Younger work can be killed when exception reaches commit head.
- Stores younger than exception never become committed.
- Architectural state before the exception is precise because GPR/CSR/store effects happen only at commit.

## 12. CoreMark 4.2 Performance Reasoning

The target is not IPC near 2.0.  The target is a clear uplift over the current simple/single-issue pipeline by removing common bubbles and pairing common independent operations.

### 12.1 List Processing

CoreMark list code often has pointer chasing and load-dependent branches/comparisons.

Expected benefit:

- IQ lets independent address arithmetic or loop counter ALU issue while a load-dependent consumer waits.
- Load-to-branch waits in IQ instead of freezing the whole dispatch path.
- 1-cycle memory hit plus wakeup keeps load-use penalty near 1 cycle.
- LSU hot cache can turn repeated DTCM loads into LSU writeback hits and greatly
  reduce repeated load-to-branch stalls.
- Small BHT/BTB reduces repeated loop/control redirection bubbles.

Limitation:

- True pointer-chasing load-use dependencies still serialize.  OoO-lite cannot create memory-level parallelism without multiple outstanding misses, which is intentionally out of scope.

### 12.2 Matrix Benchmark

Matrix code has a useful mix of loads, ALU address/index operations, stores, and multiply.

Expected benefit:

- ALU + Load pairing raises loop body throughput.
- ALU + MUL pairing hides part of multiply latency.
- Pipelined 2-3 cycle MUL avoids long stalls in matrix inner loops.
- IQ can keep independent address updates ready while MUL/load operations are pending.
- Store address/data can be prepared before in-order store commit.

This is likely the largest CoreMark gain area.

### 12.3 State Machine

State machine code is branch-heavy and benefits from predictable small-loop/control behavior.

Expected benefit:

- BHT catches stable conditional branches.
- Optional BTB avoids target bubbles for taken branches.
- ALU + Branch pairing lets compare/control-flow sit beside independent ALU work.
- EX0 branch resolve keeps redirect penalty bounded.

### 12.4 CRC

CRC hot loops are bit-operation and small-loop heavy.

Expected benefit:

- ALU + ALU pairing improves shift/xor/add loop throughput when dependencies allow.
- Branch predictor handles tight loop branch.
- Bypass avoids extra bubbles in dependent ALU chains.

Limitation:

- Long true dependency chains remain near single-issue speed.  The design wins when loop maintenance, loads, and independent bit ops can pair.

### 12.5 Width and Pairing Estimate

2-wide fetch/decode is enough for this target because:

- CoreMark hot loops are small and usually instruction-fetch friendly.
- The target does not require IPC near 2.
- A 12-entry IQ can absorb short dependency stalls without a large frontend.

Plausible issue behavior:

- ALU + Load and ALU + Branch pair frequently in loops.
- ALU + MUL pair in matrix code.
- Load + Load and Store + Store are intentionally not paired.
- True dependency chains, memory ordering, and single LSU keep IPC below 2.

A practical target is to move from roughly `0.8-1.0 IPC` single-issue behavior toward an effective `1.15-1.35 IPC` on CoreMark timed regions, while also reducing branch and load-use bubbles.  Combined with 1-cycle memory hits and better multiply latency, this can plausibly support about `4.2 CoreMark/MHz` if the current memory system remains low-latency.

## 13. Area and Timing Risks

| Risk | Why It Hurts | Simplification |
| --- | --- | --- |
| Large issue CAM | Wakeup/select becomes timing critical | Keep IQ 12 entries first; 16 only after timing proof |
| Oldest-ready select path | Priority across many entries is long | Use 2-level select: ready vector register, then priority select |
| Dual decode dependency logic | Many same-cycle cases grow quickly | Conservative pair rules; older-only dispatch on ambiguity |
| Bypass crossbar | Wide muxes on EX operands hurt WNS | Use few registered forward buses; no all-to-all bypass |
| PRF multi-porting | Area/timing explode | Keep PRF at 48 entries first; split PRF read from select if needed |
| PRF write ports | Multiple completions can require 2 writes | Use two PRF write ports or WBU result buffering |
| Free-list commit bandwidth | 2-wide commit can free 2 old physical registers | Support two frees or buffer one free |
| LSQ address compare | Store/load CAM can lengthen LSU issue | 6-entry SQ/LQ first; exact address match only |
| Branch recovery state | Many checkpoints are bug-prone | Use small branch checkpoints or rebuild RAT from RRAT + surviving ROB |
| BPU lookup | BTB/BHT target path can hit IF timing | BHT first; add 32-entry BTB/RAS after frontend is stable |
| C extension unpack | Variable-length fetch complicates IF | Exclude C first; later add predecode buffer |
| Commit-to-rename feedback | Same-cycle RAT/free-list repair may be long | Register commit frees; keep recovery repair off IF redirect path |
| MUL/LSU sharing | EX1 mux and result arbitration grow | Do not pair MUL+LSU in MVP |

WNS `+0.1 ns` strategy:

- Put registers between decode allocation and issue select.
- Register wakeup before select if needed.
- Keep BPU small and single-cycle.
- Keep IQ and LSQ small.
- Avoid same-cycle recovery rebuild in frontend PC critical path; redirect first, rebuild in parallel or next cycle.
- Do not recover performance with long combinational forwarding paths that cross stage or module boundaries.
- Treat high-fanout `flush`, `stall`, `valid`, `ready`, and redirect controls as local registered controls, not global late combinational enables.
- Keep payload storage and valid/control reset separate: reset valid bits, pointers, counters, and FSM state; do not reset invalid IQ/ROB/LQ/SQ payload arrays.

## 14. MVP Implementation Plan

MVP configuration:

- 2-wide fetch.
- 2-wide decode.
- 2-wide rename or equivalent scoreboard producer allocation.
- In-order dispatch into ROB/IQ/RS with conservative pair rules.
- 12-entry unified issue queue / operand-holding RS.
- 24-entry ROB.
- Route A: 48-entry integer PRF.
- Route B: operand-holding RS with scoreboard ready tracking.
- RAT/RRAT plus free list for route A; compact producer allocator/checkpointed scoreboard for route B.
- Up to 2 issue per cycle.
- EX0 = ALU + Branch.
- EX1 = ALU + LSU.
- 3-cycle pipelined MUL first; optimize to 2-cycle after timing.
- Iterative DIV.
- Single LSU.
- 6-entry LQ.
- 6-entry SQ.
- 128-entry BHT.
- 32-entry BTB after the BHT-only core is stable.
- 4-entry RAS.
- Basic bypass.
- Conservative memory ordering.
- In-order ROB commit up to 2 entries per cycle.

Functional bring-up sequence:

1. Build ROB plus route-B scoreboard/operand-RS around a single-issue execution path.
2. Keep issue single-wide until wakeup, ROB commit, and precise flush are correct.
3. Add 12-entry unified IQ/RS with producer tags and wakeup.
4. Add 2-wide fetch/decode with conservative older-only fallback.
5. Enable 2-wide rename/dispatch when pair-safe and resources are available.
6. Enable EX0/EX1 dual issue for ALU + ALU and ALU + Load.
7. Add ALU + Branch and ALU + Store pairing.
8. Add MUL pipeline and ALU + MUL pairing.
9. Add LQ/SQ ordering and store commit drain.
10. Add 2-wide ROB commit and two-free free-list update.
11. Add BHT, then BTB/RAS.
12. Run CoreMark profile and adjust IQ/ROB/LSQ/PRF-or-RS sizes only with evidence.

## 15. RTL Timing Contract

The code should be written as if timing closure is a first-class architectural constraint, even while performance is the first milestone.  The rules below are mandatory defaults for the dual-issue implementation.

### 15.1 Forwarding, Bypass, and Writeback Boundaries

Keep three paths separate:

- Forwarding: producer completion releases IQ/RS operands through compact physical or producer tags.
- Bypass: EX-local registered result banks feed next-cycle EX operands.
- Writeback/commit: PRF writeback happens at completion; RRAT/CSR/store architectural state updates happen in ROB commit order.

Do not build paths like:

```text
LSU data -> dispatch wide operand mux -> branch compare -> redirect -> IFU CE
WBU arbitration -> GPR read -> decode/branch control in the same cycle
```

Use this shape instead:

```text
complete tag/data -> bypass bank / PRF writeback
IQ wakeup -> compact physical source or bank id
issue register -> EX-local operand mux
EX0 branch resolve -> registered redirect
```

ALU producers may pre-register a bypass bank because their latency is fixed.
LSU/load producers must release dependents only when the real data write to the
result/bypass bank is valid.  LSU hot-cache hits may use the same writeback bus,
but the hit check must not feed a long dispatch-to-branch redirect path in the
same cycle.

### 15.2 Wakeup and Select Timing

MVP select timing target:

- Cycle `N`: completion writes result bank/PRF and generates wakeup bits.
- Cycle `N+1`: IQ ready vector is stable; oldest-ready select chooses issue slots.
- Cycle `N+2`: selected uop executes if the registered wakeup path is needed for WNS.

Fast ALU-to-ALU and ALU-to-branch bypass may use a local next-cycle EX bypass, but it must not fan out into frontend redirect or decode allocation logic.

Select implementation rules:

- Use a 12-entry IQ first.
- Build ready vectors per resource class.
- Use simple priority select, preferably two-level if timing requires.
- Use `unique case` / clearly decoded mux controls instead of deep `if/else` chains where priority is not required.
- Add simulation assertions for one-hot or mutually exclusive resource assumptions.

### 15.3 Payload, Reset, and Flush

For IQ/ROB/LQ/SQ/fetch-buffer style storage:

- Reset `valid`, head/tail pointers, counts, FSM state, and architecturally required state.
- Do not reset payload arrays that are ignored when `valid=0`.
- On flush, clear or kill valid bits by age; do not zero every payload field.
- Keep large payload update enables local to the owning queue.
- Restore RAT/free-list from compact checkpoints or rebuild from RRAT plus surviving ROB entries after recovery.

This reduces reset muxes, control sets, fanout, and unnecessary LUT usage.

### 15.4 Datapath and Control Coding Rules

When writing RTL:

- Make constants visible as `localparam`/parameters.
- Use explicit widths and signed/unsigned casts.
- Avoid variable division in combinational paths; DIV stays iterative.
- Avoid variable shifters outside ALU unless profile requires them.
- Do not put complex late control before adders/comparators; predecode controls or move muxes near outputs.
- Do not register pure debug/probe counters into synthesizable RTL.  Keep performance metrics in TB/bind-style probes unless they are architectural CSRs.
- Do not use stale IP/generated sources as PPA evidence.

### 15.5 Performance-First, Then Vivado Timing

Milestone order:

1. Reach functional correctness and CoreMark performance target in RTL simulation/profile.
2. Keep the timing contract above while implementing the performance structures.
3. Once performance is close to target, run the real Vivado project flow.
4. Use timing reports to cluster the worst 100-500 paths by structure.
5. Optimize WNS/TNS with local pipeline splits, registered controls, mux restructuring, and queue sizing.
6. Only reduce or remove performance paths when metrics show low ROI.

Vivado checkpoint data must use the real final top and hierarchy, not stale OOC runs:

```tcl
report_utilization -hierarchical -hierarchical_depth 8
report_utilization -cells [get_cells -hierarchical *u_core*]
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths 100 -input_pins -routable_nets
report_timing -delay_type max -max_paths 500 -nworst 20 \
    -sort_by slack -path_type full -input_pins -routable_nets
```

The expected workflow is: first get the microarchitecture to produce the desired CoreMark/MHz, then use real Vivado reports to close WNS to `+0.1 ns` while protecting the measured hot paths.

## 15.6 Current RTL Migration Status

As of the latest iteration, the runnable performance path is still the legacy
scoreboard/wait-slot backend.  The new `ooo_dispatch_dp` module is compile-clean
and instantiated as a non-driving shadow front door that mirrors real accepted
legacy dispatch and WBU completion traffic, with:

- RAT/RRAT and physical-register free-list state.
- ROB allocation and in-order commit metadata.
- Unified IQ enqueue and oldest-ready select outputs.
- LQ/SQ enqueue state.
- Enqueue allocation metadata outputs and a legacy commit-id to ROB/physical-tag
  bridge for mirror-mode completions.
- A small branch checkpoint/recovery skeleton.
- Same-cycle RAW pair dispatch into ROB/IQ by tagging lane1 sources with lane0's
  freshly allocated physical register; select/wakeup, not rename, delays issue.
- Single-driver IQ ready-bit update with same-cycle completion visibility at
  enqueue.
- Operand-holding RS shadow state: source operand data, legacy commit-id, and
  PRF data shadow are captured at enqueue/wakeup so a later active IQ path can
  drive EXU without re-reading architectural registers.
- CoreMark mirror health is clean in shadow mode: zero enqueue drops/full
  events, with observed max occupancy `ROB=9`, `IQ=4`, `LQ=4`, `SQ=4`,
  `branch checkpoints=2`.

This shadow mode is intentional.  It lets the RTL converge toward the documented
`DP : rename map update + ROB/IQ/LSQ enqueue` boundary without perturbing the
known-good CoreMark checkpoint.  The next migration step is to make WBU
allocation/recovery match ROB semantics, then enable a small active IQ path for
ALU-only uops before allowing speculative younger issue past unresolved branches
or before extending active issue to LSU/MUL.

## 16. Optimization Roadmap

Priority order:

1. Single-issue ROB + scoreboard/operand-RS core, functionally clean.
2. 12-entry unified IQ/RS with producer-tag wakeup/select.
3. 2-wide fetch/decode.
4. 2-wide rename-or-scoreboard dispatch with conservative pair rules.
5. EX0/EX1 dual issue for ALU + ALU and ALU + Load.
6. 2-wide ROB commit.
7. ALU/branch bypass optimization.
8. Load-use penalty optimization.
9. Small BHT/BTB/RAS.
10. 2-cycle or 3-cycle pipelined MUL.
11. CoreMark-profile-driven IQ/ROB/LSQ/PRF-or-RS sizing.

Do not expand into a large OoO core unless measurement shows this small rename/ROB/PRF design is fundamentally blocked.  For this target, the likely wins are frontend prediction, low-latency memory, ALU/load/branch/MUL pairing, and removing short dependency bubbles with a small unified IQ.
