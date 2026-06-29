set project_path [lindex $argv 0]
if {$project_path eq ""} {
    set project_path "/home/etc/FPGA/jichuangsai/alioth_soc/rv_test.xpr"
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
    set props [list_property $run_obj]
    if {[lsearch -exact $props $prop_name] < 0} {
        return
    }

    if {[catch {set_property -dict [list $prop_name $prop_value] $run_obj} msg]} {
        puts "WARNING: failed to set $prop_name on [get_property NAME $run_obj]: $msg"
    } else {
        puts "Set [get_property NAME $run_obj] $prop_name = $prop_value"
    }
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

    set directive [env_or_default VIVADO_SYN_DIRECTIVE ""]
    set resource_sharing [env_or_default VIVADO_SYN_RESOURCE_SHARING ""]
    set no_lc [env_or_default VIVADO_SYN_NO_LC ""]

    if {$directive ne ""} {
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.DIRECTIVE $directive
    }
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
    }
}

proc alioth_soc_ip_synth_run_complete {project_path} {
    set project_dir [file dirname $project_path]
    set run_dir [file join $project_dir rv_test.runs alioth_soc_t1_alioth_soc_0_0_synth_1]
    set dcp_path [file join $run_dir alioth_soc_t1_alioth_soc_0_0.dcp]
    set end_marker [file join $run_dir .vivado.end.rst]
    set error_marker [file join $run_dir .vivado.error.rst]

    if {[file exists $error_marker]} {
        return 0
    }
    return [expr {[file exists $dcp_path] && [file exists $end_marker]}]
}

open_project $project_path
configure_verilog_defines

set requested_run_name $run_name
set fallback_materializes_ip 0
set runs [get_runs -quiet $run_name]
if {[llength $runs] == 0} {
    if {$run_name eq "alioth_soc_t1_alioth_soc_0_0_synth_1"} {
        set fallback_runs [get_runs -quiet synth_1]
        if {[llength $fallback_runs] > 0} {
            puts "Vivado run '$run_name' not found; launching synth_1 to materialize alioth_soc IP products"
            set run_name synth_1
            set runs $fallback_runs
            set fallback_materializes_ip 1
        } else {
            error "Vivado run '$run_name' not found and fallback synth_1 is unavailable"
        }
    } else {
        error "Vivado run '$run_name' not found"
    }
}

if {$run_name eq "synth_1"} {
    configure_synth_run synth_1
    configure_synth_run alioth_soc_t1_alioth_soc_0_0_synth_1
} else {
    configure_synth_run $run_name
}

if {$run_name eq "impl_1"} {
    configure_impl_run impl_1
}

proc launch_selected_run {run_name to_step jobs} {
    if {$to_step eq ""} {
        launch_runs $run_name -jobs $jobs
    } else {
        launch_runs $run_name -to_step $to_step -jobs $jobs
    }
}

if {[catch {launch_selected_run $run_name $to_step $jobs} launch_msg]} {
    if {[string first "needs to be reset" $launch_msg] >= 0} {
        puts "Run $run_name needs reset before launch; resetting and retrying"
        reset_run $run_name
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
        $requested_run_name eq "alioth_soc_t1_alioth_soc_0_0_synth_1" &&
        [alioth_soc_ip_synth_run_complete $project_path]} {
        puts "Hidden alioth_soc OOC IP synthesis completed; accepting fallback synth_1 status: $status"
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
