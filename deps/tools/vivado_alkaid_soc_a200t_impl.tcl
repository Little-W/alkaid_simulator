# Non-project synthesis and implementation flow for the traditional
# alkaid_soc_top hierarchy on the Artix-7 xc7a200tfbg484-3.  It deliberately
# reads the repository file list directly so this check does not depend on a
# KC705 block-design project or a generated IP cache.

set repo_dir [file normalize [file join [file dirname [info script]] .. ..]]
set out_dir [file normalize [file join $repo_dir build alkaid_soc_a200t_impl]]
set part_name "xc7a200tfbg484-3"
set target_period_ns "10.000"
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

set source_dir [file join $repo_dir syn soc_top]
set filelist [file join $source_dir filelist soc_top.f]

if {![file exists $filelist]} {
    error "Traditional Alkaid SoC file list not found: $filelist"
}
if {![string is double -strict $target_period_ns] || $target_period_ns <= 0.0} {
    error "Clock period must be a positive number, got '$target_period_ns'"
}

file mkdir $out_dir
puts "Traditional Alkaid SoC: part=$part_name period=${target_period_ns}ns"
puts "Results: $out_dir"

set defines $define_arg
if {$defines eq "" && [info exists ::env(VIVADO_VERILOG_DEFINE)]} {
    set defines $::env(VIVADO_VERILOG_DEFINE)
} elseif {$defines eq "" && [info exists ::env(VIVADO_VERILOG_DEFINES)]} {
    set defines $::env(VIVADO_VERILOG_DEFINES)
}

create_project -in_memory -part $part_name
set include_dirs [list]
set sources [list]
set file_handle [open $filelist r]
foreach raw_line [split [read $file_handle] "\n"] {
    set line [string trim $raw_line]
    if {$line eq "" || [string match "#*" $line]} {
        continue
    }
    if {[string first "+incdir+" $line] == 0} {
        lappend include_dirs [file normalize [file join $source_dir \
            [string range $line 8 end]]]
    } else {
        lappend sources [file normalize [file join $source_dir $line]]
    }
}
close $file_handle

set read_cmd [list read_verilog -sv]
if {[llength $include_dirs] > 0} {
    set_property include_dirs $include_dirs [current_fileset]
}
if {$defines ne ""} {
    set_property verilog_define [split $defines] [current_fileset]
    puts "Verilog defines: $defines"
}
lappend read_cmd {*}$sources
cd $source_dir
eval $read_cmd

# Keep the low-speed input at its board rate while applying the selected
# profile constraint to the CPU clock.  These two domains are intentionally
# asynchronous, exactly as in the legacy 100 MHz XDC.  The generated XDC is
# read before elaboration, which is required by the non-project flow.
set clk_half_period [expr {$target_period_ns / 2.0}]
set generated_xdc [file join $out_dir profile_clock.xdc]
set generated_xdc_handle [open $generated_xdc w]
puts $generated_xdc_handle "create_clock -name clk -period $target_period_ns -waveform {0.000 $clk_half_period} \[get_ports clk\]"
puts $generated_xdc_handle "create_clock -name low_speed_clk_i -period 10.000 -waveform {0.000 5.000} \[get_ports low_speed_clk_i\]"
puts $generated_xdc_handle "set_clock_groups -asynchronous -group \[get_clocks clk\] -group \[get_clocks low_speed_clk_i\]"
close $generated_xdc_handle
read_xdc $generated_xdc

synth_design -top alkaid_soc_top -part $part_name
write_checkpoint -force [file join $out_dir alkaid_soc_synth.dcp]
report_timing_summary -delay_type max -max_paths 200 \
    -file [file join $out_dir timing_summary_synth.rpt]
report_utilization -hierarchical -hierarchical_depth 5 \
    -file [file join $out_dir utilization_hier_synth.rpt]
report_utilization -file [file join $out_dir utilization_synth.rpt]

opt_design
place_design
phys_opt_design -directive Explore
route_design -directive Explore
report_timing_summary -delay_type max -max_paths 200 \
    -file [file join $out_dir timing_summary_routed.rpt]
report_timing -delay_type max -max_paths 200 \
    -file [file join $out_dir timing_paths_routed.rpt]
report_utilization -hierarchical -hierarchical_depth 5 \
    -file [file join $out_dir utilization_hier_routed.rpt]
report_utilization -file [file join $out_dir utilization_routed.rpt]
write_checkpoint -force [file join $out_dir alkaid_soc_routed.dcp]

puts "TRADITIONAL_ALKAID_SOC_A200T_IMPL_DONE"
exit
