# Minimal pinout for deps/hardware-level/src/alkaid/fpga/fpga_top.sv
# Board mapping follows the existing /home/jrq/alioth_soc Vivado project.

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.GENERAL.COMPRESS true [current_design]
set_property BITSTREAM.CONFIG.CONFIGRATE 50 [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property BITSTREAM.CONFIG.SPI_FALL_EDGE yes [current_design]

create_clock -period 20.000 -name clk [get_ports clk]

set_property PACKAGE_PIN R4 [get_ports clk]
set_property IOSTANDARD LVCMOS15 [get_ports clk]

set_property PACKAGE_PIN U7 [get_ports rst_n]
set_property IOSTANDARD LVCMOS15 [get_ports rst_n]

set_property PACKAGE_PIN E14 [get_ports uart0_rxd]
set_property IOSTANDARD LVCMOS33 [get_ports uart0_rxd]

set_property PACKAGE_PIN D17 [get_ports uart0_txd]
set_property IOSTANDARD LVCMOS33 [get_ports uart0_txd]

set_property PACKAGE_PIN W7 [get_ports led_pass]
set_property IOSTANDARD LVCMOS15 [get_ports led_pass]

set_property PACKAGE_PIN Y7 [get_ports led_fail]
set_property IOSTANDARD LVCMOS15 [get_ports led_fail]
