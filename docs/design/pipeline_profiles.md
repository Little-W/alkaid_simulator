# Configurable pipeline profiles

`PIPELINE_STAGES` is the single public selector for the Alkaid pipeline
implementation. Supported values are `3`, `4`, and `5`; the default is `5`,
preserving the existing implementation when the parameter is omitted.

The parameter is carried by the simulation Make flow, the Vivado Verilog
defines, the packaged SoC IP, `alkaid_soc_top`, and `core_top`. A build with
any other value must fail during configuration or elaboration.

## Checkpoint integration status

The current `dev` checkpoint contains only the validated three-, four-, and
five-stage implementations. Deeper-pipeline experiments, their cache work,
and their AXI boundary work are kept on dedicated branches rather than in this
integration baseline.

The integrated CoreMark regression results are:

| Stages | Default | Performance | CRC |
|---:|---:|---:|---:|
| 3 | 335.300429 | 379.616132 | `0xe714` |
| 4 | 336.745689 | 366.784037 | `0xe714` |
| 5 | 332.446808 | 362.360853 | `0xe714` |

The last profile-local OOC screens report 3-stage WNS `+1.030 ns` with
3449 CORE LUTs and 4-stage WNS `+0.714 ns` with 3755 CORE LUTs. These are
positive timing checkpoints, not final acceptance: both profiles still exceed
their LUT ceilings, and the unified source must be re-synthesized and fully
routed before release.

The Make profile also derives `PIPELINE_TARGET_CLK_MHZ`,
`PIPELINE_TARGET_CLK_PERIOD_NS`, and `PIPELINE_LUT_LIMIT`. The
`vivado_alkaid_soc_create_project` target programs the KC705 clock wizard from
the 100 MHz board clock to the selected profile frequency. Candidate builds
must still override the project and IP-repository paths so that concurrent
profiles never share generated IP state.

## Acceptance matrix

| Stages | Profile | Target clock | CORE Slice LUT ceiling | Default CoreMark | Performance CoreMark |
|---:|---|---:|---:|---:|---:|
| 3 | ultra-low-power / minimum area | 75 MHz | 2500 | at least the 5-stage score | at least the 5-stage score |
| 4 | compact balanced | 125 MHz | 3000 | at least the 5-stage score | at least the 5-stage score |
| 5 | default | 200 MHz | 4100 | baseline | baseline |

The current five-stage reference scores are `332.446808` in the unchanged
default configuration and `362.360853` in the performance configuration.
Both produce `crcfinal = 0xe714`. Therefore the initial numeric gates are:

- 3/4 stages: default `>= 332.446808`, performance `>= 362.360853`.

Short-pipeline profiles should exceed, rather than merely equal, the
five-stage score once their reduced dependency and redirect penalties are
implemented.

## Measurement rules

- LUT limits apply to the synthesized `CORE` hierarchy, not board glue or
  clocking logic.
- Timing is accepted only at the profile clock period: 13.333 ns, 8.000 ns,
  and 5.000 ns respectively.
- AERA screening uses `Flow_AreaOptimized_high` and
  `AreaOptimized_high`. Final acceptance uses full routed timing with
  positive WNS.
- CoreMark is run from the candidate worktree's real directory with
  `DUMPWAVE=0`, `XLEN=32`, and `RT_NANO_AUTORUN_COREMARK=1`.
- The performance configuration additionally enables Zba/Zbb/Zbs,
  misaligned data, the 64-entry LSU hot cache, enhanced BPU, and TAGE.
- No fanout, preservation, or placement attribute may hide an RTL timing
  issue.
