# Configurable pipeline profiles

`PIPELINE_STAGES` is the single public selector for the Alkaid pipeline
implementation. Supported values are `3`, `4`, `5`, and `6`; the default is
`5`, preserving the existing implementation when the parameter is omitted.

The parameter is carried by the simulation Make flow, the Vivado Verilog
defines, the packaged SoC IP, `alkaid_soc_top`, and `core_top`. A build with
any other value must fail during configuration or elaboration.

## Checkpoint integration status

The current `dev` checkpoint integrates the validated three-, four-, and
five-stage implementations. The six-stage value remains reserved by the
public configuration and build flow, but its experimental RTL is intentionally
not part of this checkpoint: cache-on verification still has known stale-fill
and independent AXI write-channel failures. Until that branch passes protocol,
CoreMark, area, and timing acceptance, `PIPELINE_STAGES=6` from this checkpoint
must not be treated as a functional six-stage implementation.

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
| 6 | high-frequency | 270 MHz | 6000 | target within 10, hard limit 15 points below baseline | target within 10, hard limit 15 points below baseline |

The current five-stage reference scores are `332.446808` in the unchanged
default configuration and `362.360853` in the performance configuration.
Both produce `crcfinal = 0xe714`. Therefore the initial numeric gates are:

- 3/4 stages: default `>= 332.446808`, performance `>= 362.360853`.
- 6 stages: target default `>= 322.446808` and performance
  `>= 352.360853`; absolute gates are default `>= 317.446808` and
  performance `>= 347.360853`.

Short-pipeline profiles should exceed, rather than merely equal, the
five-stage score once their reduced dependency and redirect penalties are
implemented.

## Measurement rules

- LUT limits apply to the synthesized `CORE` hierarchy, not board glue or
  clocking logic.
- Timing is accepted only at the profile clock period: 13.333 ns, 8.000 ns,
  5.000 ns, and 3.704 ns respectively.
- AERA screening uses `Flow_AreaOptimized_high` and
  `AreaOptimized_high`. Final acceptance uses full routed timing with
  positive WNS.
- CoreMark is run from the candidate worktree's real directory with
  `DUMPWAVE=0`, `XLEN=32`, and `RT_NANO_AUTORUN_COREMARK=1`.
- The performance configuration additionally enables Zba/Zbb/Zbs,
  misaligned data, the 64-entry LSU hot cache, enhanced BPU, and TAGE.
- No fanout, preservation, or placement attribute may hide an RTL timing
  issue.

## Six-stage memory contract

Selecting six stages enables a registered instruction-response boundary, a
one-stage bus ping-pong buffer by default, and instruction/data caches. The
buffer depth remains separately overridable to two stages for timing
experiments, but `PIPELINE_STAGES=6` alone must select a functional cached
profile.

The added state must preserve independent AXI address/data handshakes,
backpressure, response ordering, error propagation, flush cancellation, and
precise architectural retirement. Cache refill and write behavior must be
covered by directed protocol tests before performance or timing results are
accepted.
