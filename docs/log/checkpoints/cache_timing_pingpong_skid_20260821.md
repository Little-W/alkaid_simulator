# Cache timing checkpoint: registered ping-pong skid occupancy

## Scope

- Base revision: `2d9cac93fa15510d8d9d3997175d01103de68fc2`.
- Device: `xc7a200t-fbg484-3`; core clock: 150 MHz (6.667 ns).
- Configuration: P5 enhanced performance configuration, M0/M1 ping-pong one
  stage, ICache `2048 x 1`, DCache `1024 x 2`, two outstanding misses, and
  synchronous BRAM tag RAMs.  The tag RAMs are still BRAMs; this is not a
  LUTRAM substitution.
- Synthesis: `Flow_AreaOptimized_high` plus `AreaOptimized_high`.
- Routed implementation attempt: `ExploreArea`, `ExtraTimingOpt`,
  `AggressiveExplore`, `Explore` routing, and `AggressiveExplore` post-route
  physopt.  These are project-wide implementation directives, not cache
  placement constraints or cache-specific switches.

## Retained RTL change

The non-fall-through flavour of `alkaid_axi_pingpong_stage` is changed from a
generic circular two-entry storage (`wr_ptr_q`, `rd_ptr_q`, and `count_q`) to
an output slot plus a skid slot.  Its two valid bits describe the only three
reachable occupancies.  The data state remains two entries and its external
contract is unchanged:

- empty registered stages do not fall through;
- a full stage remains back-pressured for the whole cycle, including a pop;
- `in_ready` remains independent of `out_ready`; and
- a pop plus push in a one-entry stage replaces the output payload in place.

Payload registers are deliberately outside the asynchronous-reset process:
their associated valid bit defines their validity.  This removes the
newly-introduced reset/set-priority warning on the registered payload state.
The fall-through branch retains the original pointer/count form, since its
empty-cycle input visibility is architectural.  In particular, the retained
same-cycle M1 AW/W arbitration fallback from the parent checkpoint is not
changed; removing it previously produced a bad CoreMark CRC and apparent
software hang.

## 150 MHz synthesis result

| Metric | Parent checkpoint | This checkpoint | Delta |
|---|---:|---:|---:|
| Full-design WNS | -0.500 ns | -0.500 ns | 0.000 ns |
| Full-design TNS | -7.065 ns | -6.536 ns | +0.529 ns |
| Failing endpoints | 43 | 39 | -4 |
| `u_core` LUTs | 7,829 | 7,829 | 0 |
| `u_core` FFs | 3,873 | 3,873 | 0 |

Reports are
`build/vivado_cache_lutram_tag_150/synth_reports_hdu_fanout_w_lock_impl/`
for the parent and
`build/vivado_cache_lutram_tag_150/synth_reports_pingpong_skid_reset_split/`
for this checkpoint.

The parent report had a cache/M1 critical path of -0.156 ns from the AW
registered payload to the B ping-pong `count_q` clock enable, with related W
paths down to -0.109 ns.  The candidate's `timing_paths_max_2000_dedup.rpt`
has no `u_m1_axi_pingpong`, `axi_pingpong`, or `memory-address-fifo` entry.
The 2,000th sorted max path is +0.190 ns.  Thus the targeted cache/ping-pong
paths are no longer in the reportable worst 2,000 and are strictly better
than +0.190 ns in this same constrained full-design synthesis report.  This
passes the requested synthesis cache-path margin of `WNS > -0.1 ns`.

The candidate's registered skid branch has no `Synth 8-7137` warning.  The
log still contains pre-existing 8-7137 warnings from cache FIFOs and the
fall-through ping-pong branch.  Wrapper synthesis itself completed with zero
warnings, critical warnings, and errors; the OOC IP run completed with zero
critical warnings and errors.

## Implementation result and limitation

The full `impl_1` run completed routing and wrote
`alkaid_soc_t1_wrapper_routed.dcp`.  Its independently reopened routed-DCP
report is:

| Stage | WNS (ns) | TNS (ns) | Failing endpoints | Report |
|---|---:|---:|---:|---|
| Routed DCP | -0.146 | -2.676 | 57 | `build/vivado_cache_lutram_tag_150/impl_reports_pingpong_skid_reset_split_routed/timing_summary.rpt` |

The routed top-2,000 report again contains no cache/ping-pong path (its tail
cutoff is +0.073 ns); the routed violation is in IFU/TAGE and branch-control
logic.  This global routed WNS does not meet -0.1 ns and is not presented as
a pass.

Post-route physopt did not finish: Vivado 2024.2.1 terminated with signal 11
while executing the managed `AggressiveFanoutOpt` hook after routing.  The
error is recorded in
`build/vivado_cache_lutram_tag_150/logs/pingpong_skid_reset_split_impl.log`.
There is consequently no post-route-physopt DCP for this candidate.  The
routed-DCP report above is retained so the implementation outcome is
reproducible rather than hidden by the tool failure.

## Functional verification

| Check | Result |
|---|---|
| Directed cache/AXI regression | PASS, six P5 cases: `axi_buffer_cache`, `axi_buffer_cache_overlap`, `axi_interconnect`, `axi_interconnect_m1_p1_order`, `axi_interconnect_m1_p2_order`, and `pdram_axi` (`build/verif/pingpong_skid_stage_reset_split/`) |
| Standard p5_perf 2K CoreMark | PASS, 411.184210 Iterations/Sec, IPC 0.8630, CRC `e714/1fd7/8e3a/e714` (`build/coremark_matrix/pingpong_skid_reset_split_checkpoint/summary.md`) |
| Cache-on 2K CoreMark stress | finishes with the same CRC, 384.473425 Iterations/Sec (`build/coremark_p5_perf_cache_pingpong_skid_reset_split/coremark.log`) |

The acceptance P5-performance matrix result is 411.184210, above the 385
Iterations/Sec floor.  The cache-on run is a separately configured stress
run, retained for regression comparison; it is 0.526575 below 385 and is not
substituted for the standard p5_perf acceptance profile.

## Decision

Keep this generic RTL restructuring: it removes the targeted negative
cache-path family without an area increase and preserves the verified
same-cycle M1 behavior.  A follow-up implementation-only investigation is
needed for the unrelated IFU/TAGE routed paths and for the Vivado post-route
hook crash; it must not alter this functional checkpoint without rerunning
the directed and CoreMark regressions.
