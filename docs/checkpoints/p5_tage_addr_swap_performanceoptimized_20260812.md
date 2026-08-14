# Rejected P5 synthesis setting A/B: `PerformanceOptimized`

## Source checkpoint

- Branch: `dev`
- RTL checkpoint: `e8602aba timing(bpu): relocate TAGE read address fanout`
- Build-script checkpoint: `37ab89dc build(vivado): reset optional synthesis controls`
- FPGA and tool: `xc7a200t-fbg484-3`, Vivado `2024.2.1`

This A/B changed no RTL, verification source, or design parameter. It only
changed the wrapper and OOC synthesis directive from `AreaOptimized_high` to
`PerformanceOptimized`. The project and IP repository were created under the
workspace build directory so this run did not reuse the shared Vivado project.

## Configuration

P5 at 150 MHz, RV32, C/A disabled, ZBA/ZBB/ZBS/ZBC enabled, misaligned-data
support enabled, 64-entry one-way LSU hot cache enabled, I/D cache disabled,
and enhanced BPU with four 128-entry TAGE tables enabled. The synthesis gate
was `WNS >= -0.500 ns` and the performance-mode area limit was `u_core <= 9500
LUT`.

The setting-specific invocation used:

```text
VIVADO_SYN_DIRECTIVE=PerformanceOptimized
VIVADO_SYN_STRATEGY=
VIVADO_SYN_RESOURCE_SHARING=
VIVADO_SYN_NO_LC=
```

`ALKAID_SOC_DIR`, `ALKAID_IP_REPO_DIR`, `TMPDIR`, `TEMP`, and `TMP` all pointed
inside `build/vivado_a200t_matrix/p5_tage_addr_swap_perf_synth/`.

## Functional status

Because the design source is identical to the retained address-swap checkpoint,
the already completed P5 checks remain the applicable functional evidence:

- enhanced-BPU directed regression: 87 pass, 0 fail;
- IFU enhanced-recovery regression: 136 pass, 0 fail;
- RTL structure: depth 15, combinational cycles 0;
- CoreMark: 243451 ticks, 411.184210 Iterations/Sec, CRC `e714`, conditional
  branch accuracy 92.5284%.

CoreMark was not repeated for this synthesis-setting-only A/B. No RTL or
parameter changed between the cited run and this synthesis run.

## Native synthesis result

Reports:
`build/vivado_a200t_matrix/p5_tage_addr_swap_perf_synth/alkaid_synth_reports/current/`

| Metric | Retained `AreaOptimized_high` | `PerformanceOptimized` | Delta |
| --- | ---: | ---: | ---: |
| WNS | `-0.605 ns` | `-0.787 ns` | `-0.182 ns` |
| TNS | `-44.648 ns` | `-36.169 ns` | `+8.479 ns` |
| WHS | `+0.029 ns` | `+0.029 ns` | `0.000 ns` |
| Setup failing endpoints | `139` | `110` | `-29` |
| `u_core` LUT | `7974` | `8690` | `+716` |
| Logic LUT | `7202` | `7918` | `+716` |
| LUTRAM | `772` | `772` | `0` |
| `u_core` FF | `3792` | `3802` | `+10` |
| DSP | `5` | `5` | `0` |
| RAMB18 / RAMB36 | `0 / 0` | `0 / 0` | `0 / 0` |

The retained setting's worst endpoint is branch recovery to IFU PC:
`alu_bank1_reg[25] -> ifu_ifetch.pc_r_reg[*]`, 7.075 ns, 14 levels, 2.119 ns
logic and 4.956 ns routing. Under `PerformanceOptimized`, the worst endpoint
moved to the BPU query feedback path:
`query_ghr_q[0] -> query_pc_q[29..31]`, 7.257 ns, 11 levels, 1.526 ns logic
and 5.731 ns routing. Routing is 79% of this path delay.

## Implementation

Implementation was not run. The synthesis result misses the required
`-0.500 ns` WNS gate by 0.287 ns and is 182 ps worse than the retained setting,
while consuming 716 additional LUTs.

## Decision

Rejected. No RTL, testbench, or configuration source is retained from this
A/B. The `dev` source remains at the address-swap checkpoint plus the build
script reset fix. The ignored build report is retained for later comparison;
the isolated project may be removed after the next accepted or rejected
setting A/B has been recorded.
