# Rejected P5 A/B: direct-condition release of live BPU prediction output

## Change under test

In P5 enhanced, non-compressed mode, the live BPU `pc_valid` mask was released
only for two fully-known direct conditional recovery patterns.  A plain
six-bit `case` preserved the original expression for every other 0/1/X/Z
input combination, including interrupt and generic-recovery coexistence.

## Functional checks

- IFU enhanced-recovery regression: 192 pass, 0 fail.
- Four-state Icarus version of the same recovery test: 208 pass, 0 fail.
- Combined P5 CoreMark: 243451 ticks; 411.184210 Iter/s; CRC `e714`;
  conditional branch accuracy 92.5284%.
- Combined P5 RTL structure: depth 15, combinational cycles 0.

## Native `AreaOptimized_high` synthesis

The controlled combined run used an isolated project at
`build/vivado_a200t_matrix/p5_ctrl_branch_dispatch_parallel_lsb_area_synth/`.
Both OOC and wrapper commands used `-directive AreaOptimized_high`.

| Metric | Retained baseline | Combined candidate | Delta |
| --- | ---: | ---: | ---: |
| WNS | -0.605 ns | -1.296 ns | -0.691 ns |
| TNS | -44.648 ns | -84.231 ns | -39.583 ns |
| WHS | +0.029 ns | +0.029 ns | 0.000 ns |
| `u_core` LUT | 7974 | 8066 | +92 |
| FF | 3792 | 3792 | 0 |

The new leading endpoint was `query_pc_q_reg[2]/C -> ifetch pc_r_reg[*]/D`,
7.766 ns over 14 levels.  This proves that releasing the BPU live output
created a worse qPC-to-IFU-PC timing family even though the direct recovery
data selection itself remained functionally correct.

## Decision

The `pc_valid` RTL and its added test rows were removed immediately and are
not included in the source checkpoint.  The dispatch LSB split was then
re-synthesized independently; its separate result is recorded in
`docs/log/checkpoints/p5_dispatch_parallel_lsb_area_synth_20260812.md`.
