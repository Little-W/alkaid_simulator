# Architecture Optimization Handoff Prompt

Date: 2026-06-22

Workspace: `/media/proj_tmp/alkaid_simulator`

This document is for another AI/EDA assistant. It records the current true
alioth_soc validation state, the remaining PPA gap, and the next architecture
experiments that should be tried with checkpoint discipline.

## Copy-Paste Prompt

You are assisting with a RISC-V soft-core optimization problem in
`/media/proj_tmp/alkaid_simulator`.

Hard constraints:

- Area target: real alioth_soc custom-IP hierarchy `inst/u_core <= 4950 Slice LUT`.
- Performance target: CoreMark `Iterations/Sec >= 290`, CRC must remain `0xe714`.
- Timing target: while iterating, alioth_soc OOC synth WNS must stay above `-1ns`; final acceptance must pass alioth_soc implementation timing.
- Validation must use alioth_soc flow. Old `core_top`, `soc_top`, and `syn/*` reports are not acceptance data.
- Large performance-affecting changes must be checkpointed with CoreMark, area, timing, and notes. Revert probes with no measured benefit.

Current validated working-tree baseline:

- Base commit before these edits: `11c4af49 checkpoint: decouple IFU fetch buffer ready path`.
- Current CoreMark: `278.619828`, total ticks `359153`, program cycles `424230`, IPC `0.7577`, CRC `0xe714`.
- ISA smoke passed: `rv32ui-p-lw/sw/st_ld/ld_st/beq/bne/jalr`, `rv32um-p-mul/div`, `rv32mi-p-csr`.
- alioth_soc OOC synth `u_core`: `4867 Slice LUT`, `3746 FF`, `4 DSP`.
- alioth_soc OOC synth timing at 10ns: WNS `-0.189ns`, TNS `-26.043ns`, setup failing endpoints `142`; hold clean with WHS `+0.153ns`.
- Current status: area and synth timing are inside iterative limits, but CoreMark is still below 290.

Report artifacts:

- `build/coremark_bjp_over_wait_probe.log`
- `build/isa_smoke_jalr_waw_bywait.log`
- `build/vivado_alioth_soc_synth_jalr_waw_bywait.log`
- `build/alioth_ooc_reports/jalr_waw_bywait/u_core_util_ooc_synth_10ns.rpt`
- `build/alioth_ooc_reports/jalr_waw_bywait/timing_summary_ooc_synth_10ns.rpt`
- `build/alioth_ooc_reports/jalr_waw_bywait/timing_paths_max_500_ooc_synth_10ns.rpt`
- Helper: `deps/tools/vivado_alioth_soc_ooc_report_constrained.tcl`

Current implemented performance recovery:

- Restored 8-entry JALR target cache plus 4-entry RAS candidate.
- Restored WAW slot-latest behavior so stale older ALU/MUL/LOAD writers no longer block same-rd issue and stale writers do not update GPR.
- Added BJP-over-wait issue for safe conditional branches over older non-control, non-store wait entries.
- Kept forwarding removed from EXU consumers; LSU/ALU/MUL operands use EXU-local bypass banks selected by HDU.
- CSR and DIV bypass remain disabled.
- Dispatch AGU/MEM `shared_addr_sum` can use registered AGU hold data, but BJP compare does not consume LSU same-cycle forward data.

Current performance bottleneck:

```text
TIMED_REGION_METRIC: cycles=359152 issue_cur=256877 issue_wait=19529 capture=19529 qstall=41386 raw=33148 waw=0 barrier=234 bywait=8388 wait_not_ready=10406
TIMED_QSTALL_METRIC: raw=14409 waw=0 barrier=234 bywait=8034 nonqueue=35997 waitfull=873
TIMED_LOAD_RAW: q_alu=0 q_mem=42 q_bjp=13806 cap_alu=1134 cap_mem=8116 lsu_byp_alu=3352 lsu_byp_bjp=17123 lsu_byp_store=44
TIMED_BRANCH_METRIC: total=55152 cond=48855 pred=25358 rollback=2152
```

Interpretation:

- The main missing performance is load-dependent conditional branch blocking dispatch while waiting for load data.
- BHT expansion probes help only modestly: 64-entry BHT reached about `280.42`, 128-entry about `280.62`; both were reverted.
- Simple LSU prewake/load-next release failed functionally because the consumer reached EXU before the bypass bank was written.
- Store-over-wait had no CoreMark benefit and was reverted.
- WBU single-port pressure is not the main bottleneck; timed `waitfull` is only `873`.

Current timing bottleneck:

- Worst 500 OOC max paths all share source `inst/u_core/u_dispatch/u_dispatch_pipe/pass_ctrl_ff/qout_r_reg[8]`.
- Destination cluster is `inst/u_core/u_ifu/u_ifu_axi_master/*addr_fifo* CE`.
- Representative path:
  - Slack `-0.189ns`
  - Data path delay `9.971ns`
  - Logic levels `20`
  - High fanout net: `dispatch_lsu_bypass_op1` with fanout around `96`
  - Path shape: dispatch pipe LSU bypass control -> EXU/BRU compare/update/control -> ctrl jump/flush -> IFU AXI/fetch CE logic.

Important design rules:

- Do not restore LSU same-cycle data into BRU/control. LSU result must be consumed through bypass bank or registered hold.
- If MEM `shared_addr_sum` depends on an LSU/load result, bypass cannot release it unless the registered AGU hold data is actually available.
- ALU RAW should remain zero-bubble through EXU-local ALU bypass banks.
- LSU load-use can have bubbles, but should use LSU bypass banks rather than dispatch forward paths.
- MUL bypass stays enabled; do not put `MUL/MULW` into ALU as a 32x32 combinational fast path.
- CSR and DIV do not need bypass.
- IFU/LSU outstanding depth must remain 4.
- Default BHT is 32-entry with the tiny 2-entry loop predictor. Only expand BHT with area/timing proof.

Recommended next architecture experiment:

1. Add a small speculative pending-branch mechanism only for conditional branches blocked by load RAW.
2. Capture the blocked branch in a pending/wait slot, continue along the already predicted path, and initially allow only single-cycle ALU instructions behind it.
3. Mark younger ALU writes speculative in HDU/WBU; do not commit their GPR writes until the branch resolves.
4. On branch correct, release speculative slots/results; on mispredict/flush, kill speculative slots/results.
5. Keep this restricted: no speculative stores, loads, CSR, SYS, DIV, MUL, or nested branches until correctness is proven.
6. Block speculative WAW against any older same-rd pending writer unless latest restoration is explicitly implemented.

Why this is the best next cut:

- It attacks the measured `TIMED_LOAD_RAW q_bjp=13806` bottleneck without reintroducing the LSU-to-BRU data path that hurt timing.
- It should be checkpointed and reverted if CoreMark gain is small or correctness becomes fragile.
- It may add area, but current `u_core=4867` leaves about `83 LUT` to the 4950 target before other cleanup.

Secondary timing cleanup:

- Break the `dispatch_lsu_bypass_op1` high-fanout path into IFU CE/control. A local registered branch/flush token or one-cycle isolated IFU fetch control may be enough.
- Re-check after any speculative change because this same path is already near the synth timing boundary.

Suggested checkpoint message format:

```text
checkpoint: <short architecture change>

- CoreMark: <score>, cycles <N>, IPC <N>, CRC 0xe714
- ISA: <smoke/test_all status>
- alioth_soc OOC synth: u_core <N> LUT, WNS <N>ns, TNS <N>ns
- worst path: <source> -> <destination>
- notes: <keep/revert rationale and remaining bottleneck>
```
