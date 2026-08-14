# Rejected P5 A/B: canonical-BNE `jump_flag_o` specialization

## Change under test

The candidate specialized the final `jump_flag_o` expression for the fully
known P5 enhanced, non-compressed canonical BNE control encoding.  Its plain
`case` default retained the original expression for every other control
encoding, including all X/Z values.  The BNE branch duplicated the existing
redirect, target-mismatch, fence, interrupt, and target-misalignment terms so
that the BNE result would no longer need the shared `jump_addr_o[1]` mux.

The intended target was the retained AreaOptimized-high worst family:
`alu_bank1_reg[25] -> ifu_ifetch.pc_r`, which passes through
`cond_branch_taken_local`, `jump_addr_o1`, `jump_flag`, `ctrl_jump_flag_o`,
and the live BPU prediction gate.

## Functional checks

- P5 enhanced/non-C recovery-interface test under Icarus: 137 pass, 0 fail.
  This included canonical BNE taken/rollback/target-match/target-mismatch,
  target-misalignment, interrupt suppression, and X/Z fallback checks.
- The corresponding Verilator test: 133 pass, 0 fail.

## Rejection

The full P5 CoreMark run for the candidate did not complete after more than
five minutes of continuous simulation CPU time, so it did not produce the
required completion record and CRC.  The run was stopped; consequently no
native synthesis result is accepted for this candidate.

The candidate RTL and added test rows were removed immediately.  This record
exists only to prevent retrying the same BNE-output specialization without a
new architectural reason and a complete CoreMark result.
