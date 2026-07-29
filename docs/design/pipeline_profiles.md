# Configurable pipeline profiles

`PIPELINE_STAGES` is the single public selector for the Alkaid pipeline
implementation. Supported values are `3`, `4`, `5`, and `6`; the default is
`5`, preserving the existing implementation when the parameter is omitted.

The parameter is carried by the simulation Make flow, the Vivado Verilog
defines, the packaged SoC IP, `alkaid_soc_top`, and `core_top`. A build with
any other value must fail during configuration or elaboration.

## Acceptance matrix

| Stages | Profile | Target clock | CORE Slice LUT ceiling | Default CoreMark | Performance CoreMark |
|---:|---|---:|---:|---:|---:|
| 3 | ultra-low-power / minimum area | 75 MHz | 2500 | at least the 5-stage score | at least the 5-stage score |
| 4 | compact balanced | 125 MHz | 3000 | at least the 5-stage score | at least the 5-stage score |
| 5 | default | 200 MHz | 4100 | baseline | baseline |
| 6 | high-frequency | 250 MHz | 6000 | no more than 10 points below baseline | no more than 10 points below baseline |

The current five-stage reference scores are `332.446808` in the unchanged
default configuration and `362.360853` in the performance configuration.
Both produce `crcfinal = 0xe714`. Therefore the initial numeric gates are:

- 3/4 stages: default `>= 332.446808`, performance `>= 362.360853`.
- 6 stages: default `>= 322.446808`, performance `>= 352.360853`.

Short-pipeline profiles should exceed, rather than merely equal, the
five-stage score once their reduced dependency and redirect penalties are
implemented.

## Measurement rules

- LUT limits apply to the synthesized `CORE` hierarchy, not board glue or
  clocking logic.
- Timing is accepted only at the profile clock period: 13.333 ns, 8.000 ns,
  5.000 ns, and 4.000 ns respectively.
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
