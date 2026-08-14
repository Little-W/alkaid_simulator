# P5 retained timing checkpoint: parallel dispatch result-selector LSB

## Source checkpoint

- Branch: `dev`
- Parent RTL: `34ea89dd checkpoint(p5): supersede non-area synthesis setting`
- FPGA and tool: `xc7a200t-fbg484-3`, Vivado `2024.2.1`

## RTL change

For P5 only, dispatch now derives `alu_result_sel[0]` separately from the
current issue record and the wait record.  A plain `case` selects the two
one-bit results after both decodes; an X/Z source selection falls back to the
original selected 39-bit ALU control-word encoder.  Bits `[4:1]` continue to
use the existing encoder.  P3 and P4 retain the original path.

This targets the two retained-baseline endpoints that shared the full
current/wait selection followed by `encode_alu_result_sel`:

- `input_fifo_empty -> dispatch_pipe.payload_q[alu_result_sel][0]`;
- `u_clint.int_state[1] -> dispatch_pipe.payload_q[alu_result_sel][0]`.

## Functional checks

- Dispatch directed regression, P3: 18 pass, 0 fail.
- Dispatch directed regression, P4: 20 pass, 0 fail.
- Dispatch directed regression, P5: 20 pass, 0 fail.
- Dispatch-pipe directed regression, P5: 3 pass, 0 fail.
- Dispatch hot-cache directed regression, P5 feature configuration: 46 pass,
  0 fail.
- P5 CoreMark: 243451 ticks; 411.184210 Iter/s; CRC `e714`; conditional
  branch accuracy 92.5284%.  These match the retained baseline.
- P5 RTL structure: depth 15, combinational cycles 0.

## Native `AreaOptimized_high` synthesis

Build directory:
`build/vivado_a200t_matrix/p5_dispatch_parallel_lsb_area_synth/`

The OOC core run and wrapper run both executed
`synth_design -directive AreaOptimized_high` with
`Flow_AreaOptimized_high`.  All reports are in the candidate-local
`alkaid_synth_reports/current/` directory.

| Metric | Retained baseline | Dispatch LSB split | Delta |
| --- | ---: | ---: | ---: |
| WNS | -0.605 ns | -0.594 ns | +0.011 ns |
| TNS | -44.648 ns | -44.695 ns | -0.047 ns |
| WHS | +0.029 ns | +0.029 ns | 0.000 ns |
| Setup failing endpoints | 139 | 125 | -14 |
| `u_core` LUT | 7974 | 7985 | +11 |
| Logic LUT | 7202 | 7213 | +11 |
| LUTRAM | 772 | 772 | 0 |
| FF | 3792 | 3792 | 0 |
| F7 muxes | 236 | 229 | -7 |

The two selected `alu_result_sel[0]` endpoints no longer occur in either the
full or deduplicated top-2000 report.  The worst endpoint remains the branch
ALU-to-IFU PC family at -0.594 ns over 14 levels.  The next two active timing
families are ALU-to-`lsu_hot_cache_action_valid` at -0.550 ns and BPU
qGHR-to-qPC at -0.493/-0.488 ns.

## Implementation

Not run.  The required area-mode synthesis gate is `WNS >= -0.500 ns`; this
candidate improves WNS but still misses that gate by 94 ps.  It is retained as
an incremental source checkpoint because it removes the two targeted endpoint
families with a verified 11 ps WNS improvement.  A later RTL change must meet
the synthesis gate before implementation is started.
