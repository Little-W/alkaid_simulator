# P5 structural-path report and Vivado correlation checkpoint

## Scope

This checkpoint changes only the RTL-structure analysis tooling.  It does not
change synthesizable CPU RTL, parameters, clocking, CoreMark behavior, or
Vivado directives.

The tool work has two parts:

1. `analyze_rtl_structure.py` now writes a Vivado-style ranked list of
   register-D and register-control candidates, with full hierarchical names,
   deterministic structural deduplication, a Markdown report, and a compact
   catalog of every deduplicated endpoint for later comparison.
2. `correlate_rtl_structure_vivado_timing.py` compares that catalog with a
   completed `timing_paths_max_2000_dedup.rpt`.  It reports endpoint-family
   coverage separately from full start-to-end path coverage, so an
   endpoint name collision cannot be mistaken for a timing-model match.

`make rtl-vivado-correlation` invokes the comparison after `rtl-structure`.
The caller must supply `RTL_VIVADO_TIMING_REPORT` from the same RTL snapshot,
P5 parameters, 150 MHz constraint, and `AreaOptimized_high` synthesis run.

## Structural-depth correction

The former global structural maximum of 15 was not a CPU logic path.  It came
from the checker charging `ceil(log2(entries))` for every dynamic array
select, including these synchronous block-RAM reads:

| Instance | Array | Raw AST depth | Vivado implementation | Logical contribution |
| --- | --- | ---: | --- | ---: |
| `u_imem.ram_inst` | 32K × 32 | 15 | 32 `RAMB36`, 0 LUT / 0 FF | 0 |
| `u_dmem.ram_inst` | 16K × 32 | 14 | 16 `RAMB36`, 0 LUT / 0 FF | 0 |

The checker now recognizes only a dynamic RHS read in an `ASSIGNDLY` whose
array declaration has `(* ram_style = "block" *)` or `"ultra"`.  It retains
the raw 15/14 values in `synchronous_macro_reads`, but treats the read as a
synchronous macro boundary for logical-combination depth.  Async/LUTRAM
arrays retain their normal dynamic-select cost.

P5 structural integration result:

| Metric | Result |
| --- | ---: |
| Logical maximum combination depth | 9 |
| Raw maximum depth | 15 |
| Detailed ranked paths | 20 |
| Deduplicated endpoint catalog | 1588 |
| Synchronous block-RAM reads recorded | 2 |
| Combinational cycles | 0 |

Thus the requested logical-depth limit of 13 is met without pretending that
the two block-RAM address reads are ordinary LUT mux chains.

## Baseline comparison with actual Vivado synthesis

The first comparison uses the frozen P5 dispatch-LSB Area baseline, whose
native synthesis is recorded in
`docs/log/checkpoints/p5_dispatch_parallel_lsb_area_synth_20260812.md`:

- FPGA/tool: `xc7a200t-fbg484-3`, Vivado `2024.2.1`.
- Mode: `AreaOptimized_high`, 150 MHz P5 enhanced configuration.
- Synthesis result: WNS `-0.594 ns`, TNS `-44.695 ns`, WHS `+0.029 ns`,
  `u_core=7985` LUT.
- Actual worst family: ALU-bank bit → IFU PC, 14 logic levels, with 70% of
  its delay in routing.

The comparison used all 144 deduplicated paths available in that report:

| Correlation measure | Result |
| --- | ---: |
| Vivado endpoint families | 26 |
| Structural endpoint-family coverage | 24 / 26 (92.3%) |
| Full start-to-end path matches | 0 / 26 (0.0%) |
| Rank correlation for full path matches | not available |
| Calibration status | **not calibrated** |

The high endpoint coverage only says that most endpoint register families are
visible in the structural catalog.  It does **not** establish timing-model
agreement: the structural graph currently does not reconstruct the physical
ALU-bank launch, cross-module implementation, or routing delay seen by Vivado.
Therefore the checker may be used to flag source-level depth and reporting
regressions, but it must not be used to accept a timing optimization in place
of the actual `AreaOptimized_high` Vivado report.

## Reproducible use after a candidate synthesis

```sh
make rtl-vivado-correlation \
  BUILD_DIR=<candidate-structure-build> \
  RTL_VIVADO_TIMING_REPORT=<candidate>/alkaid_synth_reports/current/timing_paths_max_2000_dedup.rpt
```

The generated files are:

- `<BUILD_DIR>/rtl-structure/alkaid_soc_top.timing_paths.md`;
- `<BUILD_DIR>/rtl-structure/alkaid_soc_top.vivado_correlation.json`;
- `<BUILD_DIR>/rtl-structure/alkaid_soc_top.vivado_correlation.md`.

For every retained timing candidate, record the calibration status alongside
WNS/TNS/area.  A `not_calibrated` result is an explicit warning to inspect the
Vivado path directly; it is not a timing pass.
