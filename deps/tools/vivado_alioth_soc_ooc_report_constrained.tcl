set dcp_path [lindex $argv 0]
if {$dcp_path eq ""} {
    set dcp_path "/home/etc/FPGA/jichuangsai/alioth_soc/rv_test.runs/alioth_soc_t1_alioth_soc_0_0_synth_1/alioth_soc_t1_alioth_soc_0_0.dcp"
}

set rpt_dir [lindex $argv 1]
if {$rpt_dir eq ""} {
    set rpt_dir "/media/proj_tmp/alkaid_simulator/build/alioth_ooc_reports/current_constrained"
}

set clk_period [lindex $argv 2]
if {$clk_period eq ""} {
    set clk_period 10.000
}

file mkdir $rpt_dir
open_checkpoint $dcp_path

set clk_ports [get_ports -quiet clk]
if {[llength $clk_ports] == 0} {
    set clk_ports [get_ports -quiet *clk*]
}
if {[llength [get_clocks -quiet core_clk]] == 0 && [llength $clk_ports] > 0} {
    create_clock -name core_clk -period $clk_period $clk_ports
}

report_clocks -file [file join $rpt_dir clocks_ooc_synth_10ns.rpt]
report_utilization -hierarchical -hierarchical_depth 6 \
    -file [file join $rpt_dir util_hier_ooc_synth_10ns.rpt]
report_utilization -cells [get_cells -hierarchical *u_core*] \
    -file [file join $rpt_dir u_core_util_ooc_synth_10ns.rpt]
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths 100 -input_pins -routable_nets \
    -name timing_2 \
    -file [file join $rpt_dir timing_summary_ooc_synth_10ns.rpt]
report_timing -delay_type max -max_paths 500 -nworst 20 -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file [file join $rpt_dir timing_paths_max_500_ooc_synth_10ns.rpt]
report_timing -delay_type min -max_paths 100 -nworst 20 -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file [file join $rpt_dir timing_paths_min_100_ooc_synth_10ns.rpt]

close_design
