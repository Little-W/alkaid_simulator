# Standalone P3 synthesis flow for the legacy Alkaid SoC.
#
# It reads this candidate worktree directly, so concurrent PPA experiments
# cannot consume an IP cache generated from another checkout.
# Args: <out_dir> <part> <period_ns> <space-separated Verilog defines>
if {[info exists ::env(VIVADO_MAX_THREADS)] &&
    [string is integer -strict $::env(VIVADO_MAX_THREADS)]} {
    set_param general.maxThreads $::env(VIVADO_MAX_THREADS)
}

set repo_dir [file normalize [file join [file dirname [info script]] .. ..]]
set out_dir [file normalize [file join $repo_dir build p3_a200t_50m]]
set part_name "xc7a200tfbg484-3"
set target_period_ns "20.000"
set define_arg ""

if {$argc > 0 && [lindex $argv 0] ne ""} {
    set out_dir [file normalize [lindex $argv 0]]
}
if {$argc > 1 && [lindex $argv 1] ne ""} {
    set part_name [lindex $argv 1]
}
if {$argc > 2 && [lindex $argv 2] ne ""} {
    set target_period_ns [lindex $argv 2]
}
if {$argc > 3 && [lindex $argv 3] ne ""} {
    set define_arg [lindex $argv 3]
}
if {![string is double -strict $target_period_ns] || $target_period_ns <= 0.0} {
    error "Clock period must be a positive number, got '$target_period_ns'"
}

set rtl_root [file join $repo_dir deps hardware-level src alkaid rtl]
set include_dirs [list \
    [file join $rtl_root core] \
    [file join $rtl_root utils] \
    [file join $rtl_root soc] \
    [file join $rtl_root subsys] \
    [file join $rtl_root perips] \
    [file join $rtl_root perips apb_uart] \
    [file join $rtl_root perips apb_i2c] \
    [file join $rtl_root perips apb_gpio] \
    [file join $rtl_root perips apb_spi_master] \
    [file join $rtl_root perips apb_adv_timer]]
set source_dirs [list \
    [file join $rtl_root utils] \
    [file join $rtl_root core] \
    [file join $rtl_root subsys] \
    [file join $rtl_root perips] \
    [file join $rtl_root perips apb_uart] \
    [file join $rtl_root perips apb_i2c] \
    [file join $rtl_root perips apb_gpio] \
    [file join $rtl_root perips apb_spi_master] \
    [file join $rtl_root perips apb_adv_timer] \
    [file join $rtl_root soc]]
set sources [list]
foreach source_dir $source_dirs {
    foreach source [lsort [concat [glob -nocomplain -directory $source_dir *.sv] \
                                   [glob -nocomplain -directory $source_dir *.v]]] {
        lappend sources $source
    }
}
if {[llength $sources] == 0} {
    error "No RTL sources found below $rtl_root"
}

file mkdir $out_dir
puts "P3 Alkaid SoC: part=$part_name period=${target_period_ns}ns"
puts "Candidate RTL: $repo_dir"
puts "Results: $out_dir"

create_project -in_memory -part $part_name
set_property include_dirs $include_dirs [current_fileset]
if {$define_arg ne ""} {
    set_property verilog_define [split $define_arg] [current_fileset]
    puts "Verilog defines: $define_arg"
}
read_verilog -sv {*}$sources

set clk_half_period [expr {$target_period_ns / 2.0}]
set generated_xdc [file join $out_dir profile_clock.xdc]
set generated_xdc_handle [open $generated_xdc w]
puts $generated_xdc_handle "create_clock -name clk -period $target_period_ns -waveform {0.000 $clk_half_period} \[get_ports clk\]"
puts $generated_xdc_handle "create_clock -name low_speed_clk_i -period 10.000 -waveform {0.000 5.000} \[get_ports low_speed_clk_i\]"
puts $generated_xdc_handle "set_clock_groups -asynchronous -group \[get_clocks clk\] -group \[get_clocks low_speed_clk_i\]"
close $generated_xdc_handle
read_xdc $generated_xdc

# P3 is area constrained; use the profile's high-area-reduction strategy.
synth_design -top alkaid_soc_top -part $part_name -directive AreaOptimized_high
write_checkpoint -force [file join $out_dir alkaid_soc_synth.dcp]
report_timing_summary -delay_type max -max_paths 200 \
    -file [file join $out_dir timing_summary_synth.rpt]
report_timing -delay_type max -max_paths 200 \
    -file [file join $out_dir timing_paths_synth.rpt]
report_utilization -hierarchical -hierarchical_depth 5 \
    -file [file join $out_dir utilization_hier_synth.rpt]
report_utilization -file [file join $out_dir utilization_synth.rpt]

puts "P3_A200T_SYNTH_DONE"
exit
