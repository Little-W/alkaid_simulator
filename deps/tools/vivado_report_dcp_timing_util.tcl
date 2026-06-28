set dcp_path [lindex $argv 0]
if {$dcp_path eq ""} {
    error "DCP path is required"
}

set rpt_dir [lindex $argv 1]
if {$rpt_dir eq ""} {
    set rpt_dir "[file rootname $dcp_path]_reports"
}

set clk_period [lindex $argv 2]
if {$clk_period eq ""} {
    set clk_period 10.000
}

set force_clk_name [lindex $argv 3]
set force_clk_target [lindex $argv 4]

file mkdir $rpt_dir
open_checkpoint $dcp_path

if {$force_clk_name ne ""} {
    if {$force_clk_target eq ""} {
        error "Forced clock target is required when forcing a clock period"
    }

    set force_clk_targets [get_pins -hierarchical -quiet $force_clk_target]
    if {[llength $force_clk_targets] == 0} {
        set force_clk_targets [get_ports -quiet $force_clk_target]
    }
    if {[llength $force_clk_targets] == 0} {
        error "Forced clock target '$force_clk_target' not found"
    }

    # Vivado has no delete_clocks command. A user clock on the same source
    # intentionally overrides the auto-generated clock for timing rechecks.
    create_clock -name $force_clk_name -period $clk_period [lindex $force_clk_targets 0]
}

if {[llength [get_clocks -quiet]] == 0} {
    set clk_ports [get_ports -quiet clk]
    if {[llength $clk_ports] == 0} {
        set clk_ports [get_ports -quiet *clk*]
    }
    if {[llength $clk_ports] > 0} {
        create_clock -name core_clk -period $clk_period [lindex $clk_ports 0]
    }
}

report_clocks -file [file join $rpt_dir clocks.rpt]
report_utilization -hierarchical -hierarchical_depth 8 \
    -file [file join $rpt_dir util_hier.rpt]
report_utilization -cells [get_cells -hierarchical *u_core*] \
    -file [file join $rpt_dir u_core_util.rpt]
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths 100 -input_pins -routable_nets \
    -name timing_2 \
    -file [file join $rpt_dir timing_summary.rpt]
report_timing -delay_type max -max_paths 500 -nworst 20 -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file [file join $rpt_dir timing_paths_max_500.rpt]
report_timing -delay_type min -max_paths 100 -nworst 20 -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file [file join $rpt_dir timing_paths_min_100.rpt]

close_design
