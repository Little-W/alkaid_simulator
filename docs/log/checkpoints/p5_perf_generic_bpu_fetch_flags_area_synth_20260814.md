# P5 performance timing checkpoint: generic BPU and fetch-flag restructuring

## Source checkpoint

- Branch: `dev`
- Parent: `3a01a1f7`
- FPGA and tool: `xc7a200t-fbg484-3`, Vivado `2024.2.1`

## RTL scope

This checkpoint combines three function-preserving changes:

1. The enhanced-BPU BRU jump decision selects the conditional and
   non-conditional forms with a plain `case`.  Unknown control values fall
   back to the prior expression.
2. Each TAGE table uses one consistent physical index permutation for
   prediction read, training read, ordinary write, and initialization write.
   Even tables exchange index bit 1 with the high bit; odd tables exchange
   bit 0 with the high bit.
3. The three stored non-C fetch flags use a self-inverse code.  All binary
   values decode exactly, while any value containing X or Z is retained.

The RTL does not add a pipeline-stage condition, new feature parameter, or
implementation attribute.  The TAGE and fetch-FIFO changes remain inside
their existing feature generate boundaries.

## Functional checks

- P5 enhanced-BPU directed regression: 1098 pass, 0 fail.
- IFU enhanced-recovery regression: 136 pass, 0 fail.
- BRU four-state comparison: 262144 pass, 0 fail.
- Fetch-flag four-state comparison: 1024 pass, 0 fail.
- P4 enhanced-BPU smoke, compiled with `PIPELINE_STAGES=4`: 1098 pass,
  0 fail.
- P5 performance CoreMark: 243451 ticks, 411.184210 Iter/s, CRC values
  `e714/1fd7/8e3a/e714`, branch accuracy 92.5284%.

## Native `AreaOptimized_high` synthesis

Build directory:
`build/vivado_a200t_matrix/p5_cond_jump_split_tage_interleave_metadata_codec_area_synth_run2/`

The OOC and wrapper runs use P5 at 150 MHz, RV32, C/A disabled,
ZBA/ZBB/ZBS/ZBC enabled, misaligned data enabled, a 64-entry one-way LSU hot
cache, CSR read predecode, and four 128-entry enhanced-BPU TAGE tables.
Both runs use `Flow_AreaOptimized_high` and
`synth_design -directive AreaOptimized_high`.

| Metric | Prior retained P5 performance result | This checkpoint | Delta |
| --- | ---: | ---: | ---: |
| WNS | -0.594 ns | -0.333 ns | +0.261 ns |
| TNS | -44.695 ns | -24.714 ns | +19.981 ns |
| WHS | +0.029 ns | +0.029 ns | 0.000 ns |
| Setup failing endpoints | 125 | 125 | 0 |
| `u_core` LUT | 7985 | 8056 | +71 |
| Logic LUT | 7213 | 7284 | +71 |
| LUTRAM | 772 | 772 | 0 |
| `u_core` FF | 3792 | 3794 | +2 |

The performance synthesis gate is `WNS >= -0.500 ns` with
`u_core <= 9500 LUT`.  This checkpoint passes both conditions.  The new
worst setup endpoint is a TAGE training-write control path at -0.333 ns; the
previous qGHR-to-IFU-PC family is absent from the maximum 2000 setup paths.

## Post-route implementation

The isolated implementation run completed in:
`build/vivado_a200t_matrix/p5_perf_150m_78be1c8d_impl_endh_r1/`.

It rebuilt the OOC IP and wrapper from the committed RTL rather than reusing a
previous routed checkpoint.  The checked source and materialized IP copies had
the following matching SHA-256 values:

| File | SHA-256 |
| --- | --- |
| `core/enhanced_bpu.sv` | `74c4708a9d2ff471adbe4bc66bc238e9c1615e28a35afdd009e3fccfaba7cff3` |
| `core/exu_bru.sv` | `e4953a21df9ffc52e539cc823afdd36a880a6be05824bca40a03641619abb59e` |

The run retained the synthesis policy above and used the following
implementation directives:

```text
opt_design       ExploreArea
place_design     ExtraNetDelay_high
phys_opt_design  AggressiveExplore
route_design     Explore
post-route phys_opt_design  AggressiveExplore
```

The final report is from the post-route physical-optimization DCP, with the
clock period still 6.667 ns (150 MHz):

| Metric | Post-route result |
| --- | ---: |
| WNS | +0.001 ns |
| TNS | 0.000 ns |
| Setup failing endpoints | 0 |
| WHS | +0.067 ns |
| THS | 0.000 ns |
| Hold failing endpoints | 0 |
| `u_core` LUT | 8114 |
| Logic LUT | 7364 |
| LUTRAM | 750 |
| `u_core` FF | 3798 |
| DSP | 5 |

The implementation gate is `WNS >= 0.000 ns`; the run passed it.  The
post-route maximum-path report is deliberately kept with the build directory.
Its first path is a dispatch bypass-control bit to a WBU FIFO RAM address
input, at +0.001 ns.  The previous LSU-input-FIFO to IFU-PC path is now
positive (+0.032 ns in the reported maximum paths).

For comparison, the same committed RTL with the prior `ExtraTimingOpt`
placement policy ended at -0.049 ns, while route-only trials using
`AggressiveExplore` and `NoTimingRelaxation` did not improve that result.
`ExtraNetDelay_high` is therefore the retained implementation setting for this
P5 performance checkpoint.
