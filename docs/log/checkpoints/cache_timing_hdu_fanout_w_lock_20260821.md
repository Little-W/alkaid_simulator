# Cache timing checkpoint: safe M1 write lock and local ID fanout

## Scope

- Base revision: `aca875301d4183643918253400895466be61b465`.
- Device: `xc7a200t-fbg484-3`; core clock: 150 MHz (6.667 ns).
- Configuration: P5 enhanced performance configuration, M0/M1 ping-pong one
  stage, ICache `2048 x 1`, DCache `1024 x 2`, two outstanding misses, and
  synchronous BRAM tag RAMs.  The tag RAMs remain BRAM implementations; no
  LUTRAM timing shortcut is used.
- Synthesis: `Flow_AreaOptimized_high` and `AreaOptimized_high`.
- Implementation: `ExploreArea`, `ExtraNetDelay_high`, `AggressiveExplore`,
  `Explore` routing, and post-route `Explore` physopt.

## Functional changes

- Keep the existing same-cycle M1 write-target arbitration.  A prior direct
  target-selection experiment corrupted CoreMark CRC and is explicitly not in
  this checkpoint.  The retained change only reloads the M1 read-response,
  write-response, and write-selection state from their already-defined next
  states for registered ping-pong paths; the W data path retains its AW/W
  same-cycle fallback.
- Separate outstanding FIFO request availability from issued occupancy, and
  make cache invalidation pending state explicit.  This avoids mixing the
  request-side ready cone with memory-side issue progress.
- Isolate non-fall-through ping-pong empty payloads and full-stage input
  ready, preserving the protocol while cutting unnecessary invalid-data
  propagation.
- Bound the local ID-payload-advance control fanout and fix the testbench
  completion detector so a startup fetch cannot be mistaken for program
  completion.

## Vivado results

| Stage | WNS (ns) | TNS (ns) | Failing endpoints | Report |
|---|---:|---:|---:|---|
| Full-design synthesis | -0.500 | -7.065 | 43 | `build/vivado_cache_lutram_tag_150/synth_reports_hdu_fanout_w_lock_impl/timing_summary.rpt` |
| Post-route physopt | -0.001 | -0.002 | 2 | `build/vivado_cache_lutram_tag_150/impl_reports_hdu_fanout_w_lock/timing_summary.rpt` |

The post-route result satisfies the requested `WNS > -0.1 ns` margin by
0.099 ns.  The independent full-design synthesis screening report does *not*
meet that stricter interpretation yet; it is recorded above rather than being
presented as a synthesis pass.  The routed result is within 1 ps of zero, so a
subsequent candidate must retain both the functional checks and the routed
margin.

Post-route utilization is 11,254 LUTs (10,211 logic LUTs, 1,038 LUTRAMs),
7,969 FFs, 50 RAMB36, 7 RAMB18, and 5 DSPs.  The DCache tag instances are
reported as RAMB18 true dual-port RAMs.

## Verification

| Test | Result |
|---|---|
| Cache/AXI directed regression | PASS, 4/4 (`build/verif/cache_hdu_fanout_w_lock/`) |
| Cache-on 2K CoreMark | finishes, CRC `e714/1fd7/8e3a/e714`, 384.473425 Iterations/Sec (`build/coremark_p5_perf_cache_hdu_fanout_w_lock/coremark.log`) |
| Standard p5_perf 2K CoreMark | PASS, 411.184210 Iterations/Sec, IPC 0.8630, CRC `e714/1fd7/8e3a/e714` (`build/coremark_matrix/hdu_fanout_w_lock_checkpoint/summary.md`) |

The cache-on score is a separate cache-enabled stress configuration and is
reported for regression detection.  The requested standard p5_perf profile
exceeds 385 and completes with the expected CRC.
