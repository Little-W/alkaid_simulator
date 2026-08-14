# Report the fully linked pre-implementation synthesis design from a Vivado
# project run.  A hierarchical block-design wrapper checkpoint intentionally
# contains black boxes, so opening that checkpoint directly does not provide
# the generated clock or the Alkaid core timing paths.  `open_run synth_1`
# resolves the child OOC checkpoints exactly as the native project flow does.

set project_path [lindex $argv 0]
if {$project_path eq ""} {
    error "Vivado project path is required"
}
if {![file exists $project_path]} {
    error "Vivado project does not exist: $project_path"
}

set rpt_dir [lindex $argv 1]
if {$rpt_dir eq ""} {
    set rpt_dir "[file rootname $project_path]_synth_reports"
}

set run_name [lindex $argv 2]
if {$run_name eq ""} {
    set run_name "synth_1"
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
open_project $project_path

set run_obj [get_runs -quiet $run_name]
if {[llength $run_obj] != 1} {
    error "Expected one synthesis run '$run_name', found [llength $run_obj]"
}
set run_status [get_property STATUS $run_obj]
if {[string first "Complete" $run_status] < 0} {
    error "Synthesis run '$run_name' is not complete: $run_status"
}

# This is deliberately not open_checkpoint: Vivado stitches the core, clock
# wizard and reset IP DCPs only when the project synthesis run is opened.
open_run $run_name

set generated_clocks [get_clocks -quiet -filter {IS_GENERATED == 1}]
if {[llength $generated_clocks] == 0} {
    error "The opened synthesis run has no generated clocks; refusing to report an unconstrained wrapper"
}

set core_cells [get_cells -quiet -hierarchical *u_core*]
if {[llength $core_cells] != 1} {
    error "Expected exactly one stitched u_core cell, found [llength $core_cells]"
}
set core_cell [lindex $core_cells 0]
if {[get_property IS_BLACKBOX $core_cell]} {
    error "Stitched u_core is still a black box: $core_cell"
}
set core_descendants [get_cells -quiet -hierarchical -filter {NAME =~ */u_core/*}]
if {[llength $core_descendants] == 0} {
    error "Stitched u_core has no descendant cells: $core_cell"
}
puts "Reporting complete synthesized design from '$run_name'"
puts "Stitched core: $core_cell ([llength $core_descendants] descendants)"
puts "Generated clocks: $generated_clocks"

report_clocks -file [file join $rpt_dir clocks.rpt]
report_utilization -hierarchical -hierarchical_depth 8 \
    -file [file join $rpt_dir util_hier.rpt]
report_utilization -cells $core_cell \
    -file [file join $rpt_dir u_core_util.rpt]
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths $timing_max_paths -input_pins -routable_nets \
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

close_project
