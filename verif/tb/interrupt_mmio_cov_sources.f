# Run one top at a time with -top clint_mmio_cov_tb or -top plic_mmio_cov_tb.
# Paths are relative to the repository root.
+incdir+deps/hardware-level/src/alkaid/rtl/core
+incdir+verif/tb

deps/hardware-level/src/alkaid/rtl/core/clint_swi.sv
deps/hardware-level/src/alkaid/rtl/core/clint.sv
deps/hardware-level/src/alkaid/rtl/core/plic_priority_arbiter.sv
deps/hardware-level/src/alkaid/rtl/core/plic.sv
deps/hardware-level/src/alkaid/rtl/core/plic_top.sv

verif/tb/clint_mmio_cov_tb.sv
verif/tb/plic_mmio_cov_tb.sv
