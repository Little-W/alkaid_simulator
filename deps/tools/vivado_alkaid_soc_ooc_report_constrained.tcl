set dcp_path [lindex $argv 0]
if {$dcp_path eq ""} {
    set dcp_path "/home/etc/FPGA/jichuangsai/alkaid_soc/rv_test.runs/alkaid_soc_t1_alkaid_soc_0_0_synth_1/alkaid_soc_t1_alkaid_soc_0_0.dcp"
}

set rpt_dir [lindex $argv 1]
if {$rpt_dir eq ""} {
    set rpt_dir "/media/proj_tmp/alkaid_simulator/build/alkaid_ooc_reports/current_constrained"
}

set timing_max_paths 2000
set timing_nworst 20
set script_dir [file dirname [file normalize [info script]]]
set timing_dedup_script [file join $script_dir dedup_vivado_timing_paths.py]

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

proc generated_ooc_clock_xdc {dcp_path} {
    # The packaged OOC DCP drops its XDC on write_checkpoint.  Recover only
    # the constraint emitted by vivado_alkaid_soc_launch_run.tcl from the
    # configured clock-wizard frequency; do not invent a target period here.
    set dcp_dir [file dirname [file normalize $dcp_path]]
    set project_dir [file normalize [file join $dcp_dir .. ..]]
    set xdc_path [file join $project_dir ooc_constraints alkaid_core_ooc_timing.xdc]
    if {![file exists $xdc_path]} {
        error "Missing generated OOC clock constraint: $xdc_path"
    }

    set fp [open $xdc_path r]
    set xdc_text [read $fp]
    close $fp
    if {[string first "Derived from clk_wiz_0" $xdc_text] < 0} {
        error "Refusing non-clock-wizard OOC constraint: $xdc_path"
    }
    return $xdc_path
}

file mkdir $rpt_dir
open_checkpoint $dcp_path

if {[llength [get_clocks -quiet]] == 0} {
    set generated_xdc [generated_ooc_clock_xdc $dcp_path]
    puts "Loading clock-wizard-derived OOC constraint: $generated_xdc"
    read_xdc $generated_xdc
}
if {[llength [get_clocks -quiet]] == 0} {
    error "OOC checkpoint has no usable clock after loading its generated constraint"
}

report_clocks -file [file join $rpt_dir clocks_ooc_synth.rpt]
report_utilization -hierarchical -hierarchical_depth 6 \
    -file [file join $rpt_dir util_hier_ooc_synth.rpt]
report_utilization -cells [get_cells -hierarchical *u_core*] \
    -file [file join $rpt_dir u_core_util_ooc_synth.rpt]
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths $timing_max_paths -input_pins -routable_nets \
    -name timing_2 \
    -file [file join $rpt_dir timing_summary_ooc_synth.rpt]

set max_timing_rpt [file join $rpt_dir timing_paths_max_2000_ooc_synth.rpt]
set min_timing_rpt [file join $rpt_dir timing_paths_min_2000_ooc_synth.rpt]

report_timing -delay_type max -max_paths $timing_max_paths -nworst $timing_nworst -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file $max_timing_rpt
dedup_timing_report $timing_dedup_script $max_timing_rpt

report_timing -delay_type min -max_paths $timing_max_paths -nworst $timing_nworst -sort_by slack \
    -path_type full -input_pins -routable_nets \
    -file $min_timing_rpt
dedup_timing_report $timing_dedup_script $min_timing_rpt

close_design
