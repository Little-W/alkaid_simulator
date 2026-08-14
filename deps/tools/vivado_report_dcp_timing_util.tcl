set dcp_path [lindex $argv 0]
if {$dcp_path eq ""} {
    error "DCP path is required"
}

set rpt_dir [lindex $argv 1]
if {$rpt_dir eq ""} {
    set rpt_dir "[file rootname $dcp_path]_reports"
}

set timing_max_paths 2000
set timing_nworst 20
set script_dir [file dirname [file normalize [info script]]]
set timing_dedup_script [file join $script_dir dedup_vivado_timing_paths.py]

set vivado_max_threads 3
if {[info exists ::env(VIVADO_MAX_THREADS)] &&
    [string is integer -strict $::env(VIVADO_MAX_THREADS)] &&
    $::env(VIVADO_MAX_THREADS) > 0} {
    set vivado_max_threads $::env(VIVADO_MAX_THREADS)
}
if {[catch {set_param general.maxThreads $vivado_max_threads} msg]} {
    puts "WARNING: failed to set Vivado general.maxThreads=$vivado_max_threads: $msg"
} else {
    puts "Set Vivado general.maxThreads = $vivado_max_threads"
}

proc dedup_timing_report {dedup_script rpt_path} {
    if {![file exists $rpt_path]} {
        puts "WARNING: timing report not found for dedup: $rpt_path"
        return
    }
    if {![file exists $dedup_script]} {
        puts "WARNING: timing dedup script not found: $dedup_script"
        return
    }
    if {[catch {exec python3 $dedup_script $rpt_path} msg]} {
        puts "WARNING: timing dedup failed for $rpt_path: $msg"
    } else {
        puts $msg
    }
}

file mkdir $rpt_dir
open_checkpoint $dcp_path

if {[llength [get_clocks -quiet]] == 0} {
    error "Checkpoint has no timing clocks; report the complete clock-wizard-constrained design instead of adding a manual clock."
}

report_clocks -file [file join $rpt_dir clocks.rpt]
report_utilization -hierarchical -hierarchical_depth 8 \
    -file [file join $rpt_dir util_hier.rpt]
report_utilization -cells [get_cells -hierarchical *u_core*] \
    -file [file join $rpt_dir u_core_util.rpt]
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths $timing_max_paths -input_pins -routable_nets \
    -name timing_2 \
    -file [file join $rpt_dir timing_summary.rpt]

set max_timing_rpt [file join $rpt_dir timing_paths_max_2000.rpt]
set min_timing_rpt [file join $rpt_dir timing_paths_min_2000.rpt]

report_timing -delay_type max -max_paths $timing_max_paths -nworst $timing_nworst -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file $max_timing_rpt
dedup_timing_report $timing_dedup_script $max_timing_rpt

report_timing -delay_type min -max_paths $timing_max_paths -nworst $timing_nworst -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file $min_timing_rpt
dedup_timing_report $timing_dedup_script $min_timing_rpt

close_design
