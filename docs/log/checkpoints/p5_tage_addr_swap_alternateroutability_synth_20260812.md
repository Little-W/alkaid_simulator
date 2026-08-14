# Superseded P5 synthesis setting: `AlternateRoutability`

## Source checkpoint

- Branch: `dev`
- RTL checkpoint: `e8602aba timing(bpu): relocate TAGE read address fanout`
- Build-script checkpoint: `37ab89dc build(vivado): reset optional synthesis controls`
- FPGA and tool: `xc7a200t-fbg484-3`, Vivado `2024.2.1`

This run changes no RTL, verification source, or design parameter. It changes
only the wrapper and OOC synthesis directive from `AreaOptimized_high` to
`AlternateRoutability`. The Vivado project, IP repository, and temporary
directories are all under the workspace build directory.

## Configuration

P5 at 150 MHz, RV32, C/A disabled, ZBA/ZBB/ZBS/ZBC enabled, misaligned-data
support enabled, 64-entry one-way LSU hot cache enabled, I/D cache disabled,
and enhanced BPU with four 128-entry TAGE tables enabled. The synthesis gate
is `WNS >= -0.500 ns`; the performance-mode area limit is `u_core <= 9500 LUT`.

The setting-specific controls were:

```text
VIVADO_SYN_DIRECTIVE=AlternateRoutability
VIVADO_SYN_STRATEGY=
VIVADO_SYN_RESOURCE_SHARING=
VIVADO_SYN_NO_LC=
```

Both the wrapper and OOC `runme.log` files contain
`synth_design ... -directive AlternateRoutability`. The isolated build is in
`build/vivado_a200t_matrix/p5_tage_addr_swap_altroute_synth/`.

## Functional status

The source is identical to the retained address-swap RTL checkpoint, so the
following completed checks remain applicable:

- enhanced-BPU directed regression: 87 pass, 0 fail;
- IFU enhanced-recovery regression: 136 pass, 0 fail;
- RTL structure: depth 15, combinational cycles 0;
- CoreMark: 243451 ticks, 411.184210 Iterations/Sec, CRC `e714`, conditional
  branch accuracy 92.5284%.

CoreMark was not repeated because this A/B changes only a Vivado synthesis
directive; RTL and parameters are unchanged.

## Native synthesis result

Reports:
`build/vivado_a200t_matrix/p5_tage_addr_swap_altroute_synth/alkaid_synth_reports/current/`

| Metric | Retained `AreaOptimized_high` | `AlternateRoutability` | Delta |
| --- | ---: | ---: | ---: |
| WNS | `-0.605 ns` | `-0.458 ns` | `+0.147 ns` |
| TNS | `-44.648 ns` | `-34.888 ns` | `+9.760 ns` |
| WHS | `+0.029 ns` | `+0.029 ns` | `0.000 ns` |
| Setup failing endpoints | `139` | `113` | `-26` |
| `u_core` LUT | `7974` | `8960` | `+986` |
| Logic LUT | `7202` | `8188` | `+986` |
| LUTRAM | `772` | `772` | `0` |
| `u_core` FF | `3792` | `3802` | `+10` |
| DSP | `5` | `5` | `0` |
| RAMB18 / RAMB36 | `0 / 0` | `0 / 0` | `0 / 0` |

The synthesis WNS passes the `-0.500 ns` gate by 42 ps. The result remains
inside the 9500 LUT performance-mode limit with 540 LUT of headroom.

The worst endpoint is BPU query feedback:
`query_ghr_q[0] -> query_pc_q[25..28]`, 6.928 ns, 11 levels, 1.526 ns logic
and 5.402 ns routing. Routing is 78% of this delay. This replaces the retained
baseline's ALU branch to IFU-PC worst path, which was 7.075 ns over 14 levels.

## Implementation

Not applicable as an acceptance result. A partial isolated implementation was
started before the Area-only synthesis requirement was stated, then stopped
before route completion. No routed or post-route physical-optimization result
from that incomplete run is used.

## Decision

Superseded for acceptance. Although the synthesis WNS meets the temporary
`-0.500 ns` gate, the directive is not Area optimization. Subsequent P5 work
must use `AreaOptimized_high` and achieve `WNS >= -0.500 ns` under that
directive before implementation. The prior `PerformanceOptimized` setting also
remains rejected because it produced `WNS=-0.787 ns`.
