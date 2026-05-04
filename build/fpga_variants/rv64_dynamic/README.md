# rv64_dynamic

Top: `deps/hardware-level/src/alkaid/fpga/fpga_top.sv`

Use in Vivado after creating/selecting your board project:

```tcl
source build/fpga_variants/rv64_dynamic/vivado_read.tcl
```

This package intentionally does not include XDC constraints, FPGA part selection, clocks, or bitstream settings.
