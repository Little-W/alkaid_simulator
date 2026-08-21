# Cache timing checkpoint: AW route token with fall-through B response

## Scope

- Parent: `5722ef8d` (`timing(cache): use registered pingpong skid state`).
- FPGA/tool: `xc7a200t-fbg484-3`, Vivado `2024.2.1`; core clock 150 MHz (6.667 ns).
- P5 performance profile: RV32/P5, Zba/Zbb/Zbs/Zbc, no C/A, misaligned data, `64 x 1` LSU hot cache, CSR-read predecode, enhanced BPU/TAGE, one M0/M1 ping-pong stage, ICache `2048 x 1`, DCache `1024 x 2`, two outstanding misses.
- Synthesis: `Flow_AreaOptimized_high` with `AreaOptimized_high`. Tag RAM remains synchronous BRAM; no cache placement constraint, implementation attribute, cache-only switch, or timing exception was added.

The task acceptance gate is synthesis cache-path WNS strictly greater than `-0.100 ns`. Routed timing is recorded separately and never substituted for that gate.

## RTL change

The fall-through form of `alkaid_axi_pingpong_stage` now uses the output-slot plus skid-slot state structure. It preserves two entries, empty-stage direct visibility, and full-stage local-ready back-pressure.

`axi_lite_pingpong` gains generic `AW_ROUTE_WIDTH` metadata packed into the AW payload. M1 carries a six-bit decoded target with its AW through the elastic boundary and uses it only for the zero-selector same-cycle AW/B fallback. Normal responses still use the captured transaction selector; the zero-stage branch retains the original fully combinational B selection. This removes pipelined-AW address decode from the B response cone without sacrificing the needed first-response behavior.

## 150 MHz synthesis acceptance

Reports: `build/vivado_cache_lutram_tag_150/synth_reports_b_fallthrough_route_token/`.

| Measurement | Result |
| --- | ---: |
| Full-design WNS / TNS / failing endpoints | `-0.500 ns` / `-6.536 ns` / `39` |
| Full-design hold WNS / failing endpoints | `+0.029 ns` / `0` |
| Lowest reported cache or ping-pong path | **`+0.083 ns`** |
| AW ping-pong route token to DCache write-commit enable | `+0.121 ns` |
| Cache/ping-pong sequential source/destination scoped worst path | `+0.121 ns` |
| `u_core` LUT / FF | `7,829` / `3,873` |

The globally sorted maximum-2,000-path report finds the `+0.083 ns` minimum on an LSU input-FIFO address to DCache RAM/tag-address path. The sequential scope reports the retained critical AW path as `u_m1_axi_pingpong/u_aw_pingpong/.../out_data_q_reg[39]/C -> u_m1_axi_dcache/.../write_commit_data_q_reg[0]/CE`, `+0.121 ns`, `6.172 ns` data-path delay. Both results are strictly above `-0.100 ns`, so the requested synthesis cache timing gate passes. Full-design `-0.500 ns` WNS is an unrelated P5 dispatch/IFU family.

## Routed implementation record

The completed route-only run uses project-wide `ExploreArea`, `ExtraTimingOpt`, `AggressiveExplore`, and `Explore`. Post-route physopt is disabled because the prior candidate hit a Vivado hook crash after generating its routed DCP.

- DCP: `build/vivado_cache_lutram_tag_150/alkaid_soc/rv_test.runs/impl_1/alkaid_soc_t1_wrapper_routed.dcp`
- Reports: `build/vivado_cache_lutram_tag_150/impl_reports_b_fallthrough_route_token_routed/`

| Measurement | Routed result |
| --- | ---: |
| Full-design WNS / TNS / failing endpoints | `-0.429 ns` / `-14.580 ns` / `141` |
| Hold WNS / hold failing endpoints | `+0.074 ns` / `0` |
| Cache/ping-pong source-scoped WNS | `-0.242 ns` |
| Cache/ping-pong destination-scoped WNS | `-0.025 ns` |
| `u_core` LUT / FF | `7,871` / `3,917` |

This is a complete reproducible implementation record, not an implementation-timing pass. The source-scoped cache result is `DCache read_probe_pending_q` to the core LSU bypass bank; it is distinct from the synthesis acceptance AW/write-commit path. No claim of post-route cache WNS above `-0.1 ns` is made.

## Functional verification

The cache-on P5 CoreMark run uses the same profile at simulated 100 MHz and logs to `build/coremark_p5_perf_cache_b_fallthrough_route_token/coremark_route_token.log`.

| Check | Result |
| --- | --- |
| Total ticks | `256,518` |
| CoreMark Iterations/Sec | **`389.845309`** |
| IPC | `0.8162` |
| CRCs (`list/matrix/state/final`) | `e714 / 1fd7 / 8e3a / e714` |

The program prints `Program finished` after the CRCs. With `PC_WRITE_TOHOST=0`, the Makefile testbench does not exit by itself, so the outer 55-second watchdog terminates only the idle harness afterward. This does not indicate a benchmark hang or failure. The run proves `p5_perf + cache > 385` with correct CRCs and does not reproduce the suspected cache deadlock.

## Decision

Keep this generic transaction-aligned routing change. It passes the stated synthesis cache margin and the cache-on P5 CoreMark threshold. Closing the routed `-0.242 ns` read-probe-to-LSU path is a separate implementation-timing task and must rerun this CoreMark check.
