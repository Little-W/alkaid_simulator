set project_path [lindex $argv 0]
if {$project_path eq ""} {
    set project_path "/home/etc/FPGA/jichuangsai/alkaid_soc/rv_test.xpr"
}

set run_name [lindex $argv 1]
if {$run_name eq ""} {
    error "run name is required"
}

set to_step [lindex $argv 2]
set jobs [lindex $argv 3]
if {$jobs eq ""} {
    set jobs 2
}

proc env_or_default {name default_value} {
    if {[info exists ::env($name)] && $::env($name) ne ""} {
        return $::env($name)
    }
    return $default_value
}

proc set_run_property_if_present {run_obj prop_name prop_value} {
    if {$prop_value eq ""} {
        return
    }

    if {[catch {set_property -dict [list $prop_name $prop_value] $run_obj} msg]} {
        puts "WARNING: failed to set $prop_name on [get_property NAME $run_obj]: $msg"
    } else {
        puts "Set [get_property NAME $run_obj] $prop_name = $prop_value"
    }
}

proc alkaid_synth_strategy_default {} {
    return "AreaOptimized_high"
}

proc alkaid_synth_run_strategy_from_directive {directive} {
    if {$directive eq ""} {
        return ""
    }

    set lower [string tolower $directive]
    if {$lower eq "default"} {
        return "Vivado Synthesis Defaults"
    }
    return "Flow_$directive"
}

proc alkaid_synth_control_set_threshold_from_directive {directive} {
    set lower [string tolower $directive]
    if {[string match "areaoptimized*" $lower]} {
        return 1
    }
    return ""
}

proc selected_synth_directive {} {
    set env_directive [env_or_default VIVADO_SYN_DIRECTIVE ""]
    if {$env_directive ne ""} {
        return $env_directive
    }

    return [alkaid_synth_strategy_default]
}

proc configure_verilog_defines {} {
    set defines [env_or_default VIVADO_VERILOG_DEFINE ""]
    if {$defines eq ""} {
        set defines [env_or_default VIVADO_VERILOG_DEFINES ""]
    }
    if {$defines eq ""} {
        return
    }

    foreach fileset [get_filesets -quiet] {
        set fileset_type [get_property FILESET_TYPE $fileset]
        if {$fileset_type eq "DesignSrcs"} {
            set_property verilog_define [split $defines] $fileset
            puts "Set [get_property NAME $fileset] verilog_define = $defines"
        }
    }
}

proc verilog_define_synth_options {} {
    set defines [env_or_default VIVADO_VERILOG_DEFINE ""]
    if {$defines eq ""} {
        set defines [env_or_default VIVADO_VERILOG_DEFINES ""]
    }
    if {$defines eq ""} {
        return ""
    }

    set opts ""
    foreach define [split $defines] {
        if {$define ne ""} {
            append opts " -verilog_define $define"
        }
    }
    return [string trim $opts]
}

proc configure_synth_run {run_name} {
    set run_obj [get_runs -quiet $run_name]
    if {[llength $run_obj] == 0} {
        return
    }

    set directive [selected_synth_directive]
    set strategy [env_or_default VIVADO_SYN_STRATEGY ""]
    if {$strategy eq ""} {
        set strategy [alkaid_synth_run_strategy_from_directive $directive]
    }
    set control_set_threshold [alkaid_synth_control_set_threshold_from_directive $directive]
    set resource_sharing [env_or_default VIVADO_SYN_RESOURCE_SHARING ""]
    set no_lc [env_or_default VIVADO_SYN_NO_LC ""]

    set_run_property_if_present $run_obj strategy $strategy
    if {$directive ne ""} {
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.DIRECTIVE $directive
    }
    set_run_property_if_present $run_obj \
        STEPS.SYNTH_DESIGN.ARGS.CONTROL_SET_OPT_THRESHOLD $control_set_threshold
    if {$resource_sharing ne ""} {
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.RESOURCE_SHARING $resource_sharing
    }
    if {$no_lc ne ""} {
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.NO_LC $no_lc
    }

    set define_opts [verilog_define_synth_options]
    set_run_property_if_present $run_obj {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} $define_opts
}

proc configure_impl_run {run_name} {
    set run_obj [get_runs -quiet $run_name]
    if {[llength $run_obj] == 0} {
        return
    }

    set opt_directive [env_or_default VIVADO_OPT_DIRECTIVE ""]
    set place_directive [env_or_default VIVADO_PLACE_DIRECTIVE ""]
    set phys_opt_directive [env_or_default VIVADO_PHYS_OPT_DIRECTIVE ""]
    set route_directive [env_or_default VIVADO_ROUTE_DIRECTIVE ""]
    set post_route_phys_opt_directive [env_or_default VIVADO_POST_ROUTE_PHYS_OPT_DIRECTIVE ""]

    if {$opt_directive ne ""} {
        set_run_property_if_present $run_obj STEPS.OPT_DESIGN.ARGS.DIRECTIVE $opt_directive
    }
    if {$place_directive ne ""} {
        set_run_property_if_present $run_obj STEPS.PLACE_DESIGN.ARGS.DIRECTIVE $place_directive
    }
    if {$phys_opt_directive ne ""} {
        set_run_property_if_present $run_obj STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE $phys_opt_directive
    }
    if {$route_directive ne ""} {
        set_run_property_if_present $run_obj STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE $route_directive
    }
    if {$post_route_phys_opt_directive ne ""} {
        set_run_property_if_present $run_obj STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE $post_route_phys_opt_directive
    } else {
        set_run_property_if_present $run_obj STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED false
    }
}

proc alkaid_soc_ip_synth_run_complete {project_path} {
    set project_dir [file dirname $project_path]
    set run_dir [file join $project_dir rv_test.runs alkaid_soc_t1_alkaid_soc_0_0_synth_1]
    set dcp_path [file join $run_dir alkaid_soc_t1_alkaid_soc_0_0.dcp]
    set end_marker [file join $run_dir .vivado.end.rst]
    set error_marker [file join $run_dir .vivado.error.rst]

    if {[file exists $error_marker]} {
        return 0
    }
    return [expr {[file exists $dcp_path] && [file exists $end_marker]}]
}

proc launch_selected_run {run_name to_step jobs} {
    if {$to_step eq ""} {
        launch_runs $run_name -jobs $jobs
    } else {
        launch_runs $run_name -to_step $to_step -jobs $jobs
    }
}

proc generate_run_scripts {run_name} {
    launch_runs $run_name -scripts_only
}

proc require_run_complete {run_name to_step} {
    set run_obj [get_runs $run_name]
    set status [get_property STATUS $run_obj]
    set progress [get_property PROGRESS $run_obj]
    puts "Run $run_name status: $status"
    puts "Run $run_name progress: $progress"

    if {$to_step eq ""} {
        if {[string first "Complete" $status] < 0} {
            error "Run $run_name did not complete successfully: $status"
        }
        if {$progress ne "100%"} {
            error "Run $run_name did not complete: progress=$progress status=$status"
        }
    }

    return [list $status $progress]
}

proc reset_run_if_present {run_name} {
    set runs [get_runs -quiet $run_name]
    if {[llength $runs] == 0} {
        return
    }

    if {[catch {reset_runs $run_name} msg]} {
        puts "WARNING: reset_runs $run_name failed: $msg"
    } else {
        puts "Reset Vivado run $run_name"
    }
}

proc configure_ooc_clock_constraint {run_name project_path} {
    set clk_period [env_or_default VIVADO_OOC_CLK_PERIOD ""]
    if {$clk_period eq ""} {
        return
    }
    if {![string is double -strict $clk_period] || $clk_period <= 0.0} {
        error "VIVADO_OOC_CLK_PERIOD must be a positive number, got '$clk_period'"
    }

    set clk_period [format "%.3f" $clk_period]
    set project_dir [file dirname [file normalize $project_path]]
    set constrset_name alkaid_core_ooc_timing
    set constrsets [get_filesets -quiet $constrset_name]
    if {[llength $constrsets] == 0} {
        create_fileset -constrset $constrset_name
        set constrsets [get_filesets $constrset_name]
    }
    set constrset [lindex $constrsets 0]

    set xdc_dir [file join $project_dir ooc_constraints]
    file mkdir $xdc_dir
    set xdc_path [file join $xdc_dir alkaid_core_ooc_timing.xdc]
    set fp [open $xdc_path w]
    puts $fp "# Timing constraint for the Alkaid core out-of-context synthesis run."
    puts $fp "create_clock -name core_clk -period $clk_period \[get_ports clk\]"
    close $fp

    set xdc_files [get_files -quiet -of_objects $constrset $xdc_path]
    if {[llength $xdc_files] == 0} {
        add_files -fileset $constrset_name -norecurse $xdc_path
        set xdc_files [get_files -quiet -of_objects $constrset $xdc_path]
    }
    if {[llength $xdc_files] == 0} {
        error "Failed to add OOC timing constraint: $xdc_path"
    }
    set xdc_file [lindex $xdc_files 0]
    set_property USED_IN_SYNTHESIS true $xdc_file
    set_property USED_IN_IMPLEMENTATION false $xdc_file

    set run_obj [get_runs -quiet $run_name]
    if {[llength $run_obj] == 0} {
        error "Cannot bind OOC timing constraint: run '$run_name' does not exist"
    }
    if {[lsearch -exact [list_property $run_obj] CONSTRSET] < 0} {
        error "Vivado run '$run_name' has no CONSTRSET property"
    }
    set_property CONSTRSET $constrset_name $run_obj
    puts "Bound $run_name to $xdc_path with core_clk period ${clk_period}ns"
}

proc materialize_alkaid_ooc_run {run_name} {
    if {[llength [get_runs -quiet $run_name]] > 0} {
        return
    }

    if {[llength [get_runs -quiet synth_1]] == 0} {
        error "Vivado run '$run_name' requires bootstrap synth_1, but synth_1 is unavailable"
    }

    puts "Vivado run '$run_name' not found; generating synth_1 scripts to materialize Alkaid SoC OOC run"
    configure_synth_run synth_1
    reset_run_if_present synth_1
    generate_run_scripts synth_1

    if {[llength [get_runs -quiet $run_name]] == 0} {
        error "Vivado run '$run_name' was not created by synth_1 script generation"
    }
}

open_project $project_path
set alkaid_ip_repo_dir [env_or_default VIVADO_ALKAID_IP_REPO_DIR ""]
if {$alkaid_ip_repo_dir ne ""} {
    set_property ip_repo_paths [list $alkaid_ip_repo_dir] [current_project]
    puts "Set project IP repository path to $alkaid_ip_repo_dir"
    update_ip_catalog -rebuild
}
configure_verilog_defines

set requested_run_name $run_name
set fallback_materializes_ip 0

set alkaid_ooc_run_name alkaid_soc_t1_alkaid_soc_0_0_synth_1
if {$run_name eq $alkaid_ooc_run_name} {
    materialize_alkaid_ooc_run $alkaid_ooc_run_name
    puts "Configuring Vivado IP OOC run '$run_name' with the selected synthesis strategy"
    configure_synth_run $alkaid_ooc_run_name
    configure_ooc_clock_constraint $alkaid_ooc_run_name $project_path
    reset_run_if_present $alkaid_ooc_run_name
    configure_synth_run $alkaid_ooc_run_name
    launch_selected_run $alkaid_ooc_run_name "" $jobs
    wait_on_run $alkaid_ooc_run_name
    require_run_complete $alkaid_ooc_run_name ""

    if {![alkaid_soc_ip_synth_run_complete $project_path]} {
        error "Alkaid SoC OOC IP synthesis completed but expected products were not generated"
    }

    puts "Hidden Alkaid SoC OOC IP synthesis completed"
    close_project
    exit
}

set runs [get_runs -quiet $run_name]
if {[llength $runs] == 0} {
    if {$run_name eq $alkaid_ooc_run_name} {
        set fallback_runs [get_runs -quiet synth_1]
        if {[llength $fallback_runs] == 0} {
            error "Vivado run '$run_name' not found and bootstrap synth_1 is unavailable"
        }

        puts "Vivado run '$run_name' not found; launching synth_1 once to create Alkaid SoC OOC run"
        configure_synth_run synth_1
        launch_selected_run synth_1 "" $jobs
        wait_on_run synth_1
        require_run_complete synth_1 ""

        set runs [get_runs -quiet $run_name]
        if {[llength $runs] == 0} {
            puts "Vivado run '$run_name' still not found; accepting synth_1 fallback if it materialized Alkaid SoC IP products"
            set run_name synth_1
            set runs $fallback_runs
            set fallback_materializes_ip 1
        } else {
            puts "Vivado run '$run_name' created; resetting and launching it with selected synthesis strategy"
            reset_runs $run_name
        }
    } else {
        error "Vivado run '$run_name' not found"
    }
}

if {$run_name eq "synth_1"} {
    configure_synth_run synth_1
    configure_synth_run alkaid_soc_t1_alkaid_soc_0_0_synth_1
} elseif {[string first "_synth_" $run_name] >= 0} {
    configure_synth_run $run_name
}

if {$run_name eq "impl_1"} {
    configure_impl_run impl_1
}

if {[catch {launch_selected_run $run_name $to_step $jobs} launch_msg]} {
    if {[string first "needs to be reset" $launch_msg] >= 0} {
        puts "Run $run_name needs reset before launch; resetting and retrying"
        reset_runs $run_name
        launch_selected_run $run_name $to_step $jobs
    } else {
        error $launch_msg
    }
}
wait_on_run $run_name

set run_obj [get_runs $run_name]
set status [get_property STATUS $run_obj]
set progress [get_property PROGRESS $run_obj]
puts "Run $run_name status: $status"
puts "Run $run_name progress: $progress"

if {$to_step eq ""} {
    if {$fallback_materializes_ip &&
        $requested_run_name eq "alkaid_soc_t1_alkaid_soc_0_0_synth_1" &&
        [alkaid_soc_ip_synth_run_complete $project_path]} {
        puts "Hidden Alkaid SoC OOC IP synthesis completed; accepting fallback synth_1 status: $status"
    } elseif {[string first "Complete" $status] < 0} {
        error "Run $run_name did not complete successfully: $status"
    } elseif {$progress ne "100%"} {
        error "Run $run_name did not complete: progress=$progress status=$status"
    }
} else {
    set reached_to_step 0
    if {[string first "Complete" $status] >= 0} {
        set reached_to_step 1
    } elseif {($to_step eq "route_design") && ([string first "Not started phys_opt_design" $status] >= 0)} {
        set reached_to_step 1
    } elseif {[string first $to_step $status] >= 0} {
        set reached_to_step 1
    }

    if {!$reached_to_step} {
        error "Run $run_name did not reach requested step '$to_step': progress=$progress status=$status"
    }
}

close_project
