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
    set jobs 3
}
if {![string is integer -strict $jobs] || $jobs < 1} {
    error "Vivado thread count must be a positive integer, got '$jobs'"
}

# Keep managed implementation hooks alongside this launcher.  They are copied
# into each project below so an exported project retains the exact physical
# optimization policy that produced its bitstream.
set alkaid_launch_run_tool_dir [file dirname [file normalize [info script]]]

# `launch_runs -jobs` only bounds concurrent project runs.  Synthesis,
# implementation and timing analysis have their own internal worker pool, so
# bind it explicitly as well.  Keep the same value for both controls.
if {[catch {set_param general.maxThreads $jobs} msg]} {
    puts "WARNING: failed to set Vivado general.maxThreads=$jobs: $msg"
} else {
    puts "Set Vivado general.maxThreads = $jobs"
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

# Project runs persist properties across invocations.  Optional synthesis
# switches must therefore be reset explicitly when the caller does not set
# them; otherwise an earlier experiment (for example -no_lc) silently leaks
# into a later matrix result.
proc reset_run_property_if_present {run_obj prop_name} {
    if {[catch {reset_property $prop_name $run_obj} msg]} {
        puts "WARNING: failed to reset $prop_name on [get_property NAME $run_obj]: $msg"
    } else {
        puts "Reset [get_property NAME $run_obj] $prop_name"
    }
}

# These are Vivado implementation-policy notices, not unresolved RTL
# diagnostics.  8-7129 is emitted for intentionally optional interface pins
# after a parameterized feature is compiled out; consuming every such pin only
# to silence the message would add logic to the measured design.  8-6841 is
# the 7-series mapper reporting its selected single-write-enable BRAM form;
# forcing ByteWide decomposition increases LUT use.  8-7080 merely states
# that this particular run does not meet Vivado's optional parallel-synthesis
# partition criteria while the caller still intentionally uses its requested
# three-thread limit.  The proc_sys_reset BD IP has four fixed optional reset
# outputs; Alkaid intentionally consumes only interconnect_aresetn, and the
# generated wrapper reports those omitted ports as 8-7071/8-7023 even though
# their logic is safely trimmed.  Keep all actionable RTL and XDC warnings
# visible.
proc configure_known_tool_notice_policy {} {
    foreach message_id [list \
        {Synth 8-7129} {Synth 8-6841} {Synth 8-7080} \
        {Synth 8-7071} {Synth 8-7023}] {
        # Message rules are stored in the project.  Remove the prior rule
        # before restoring this documented policy so repeated native make
        # invocations do not themselves emit Common 17-1361.
        catch {reset_msg_config -quiet -id $message_id -suppress}
        set_msg_config -id $message_id -suppress
    }
}

# Board pin, bitstream and reset-port constraints are implementation-only.
# The clock wizard's in-context XDC is the authoritative synthesis clock
# source.  Keeping board XDC out of synthesis prevents black-box constraint
# diagnostics and duplicate sys_clk definitions while preserving every board
# constraint for implementation.  Support both the maintained project name
# and the fresh-project generator name.
proc configure_board_constraint_usage {} {
    set constrsets [get_filesets -quiet constrs_1]
    if {[llength $constrsets] == 0} {
        return
    }

    foreach xdc_file [get_files -quiet -of_objects [lindex $constrsets 0]] {
        set base_name [file tail [get_property NAME $xdc_file]]
        if {$base_name ni {con_1.xdc alkaid_a200t_board_clock.xdc}} {
            continue
        }
        set_property USED_IN_SYNTHESIS false $xdc_file
        set_property USED_IN_IMPLEMENTATION true $xdc_file
        puts "Set board constraint $base_name implementation-only; clk_wiz XDC remains active for synthesis"
    }
}

proc alkaid_synth_strategy_default {} {
    return "AreaOptimized_high"
}

proc alkaid_synth_run_strategy_from_directive {directive} {
    set lower [string tolower $directive]
    if {[string match "areaoptimized*" $lower]} {
        return "Flow_AreaOptimized_high"
    }

    # Synthesis directives and project strategies are separate Vivado enums.
    # Do not manufacture a Flow_<directive> strategy: for example,
    # PerformanceOptimized is a valid directive but not a Vivado-2024 flow
    # strategy.  An explicit VIVADO_SYN_STRATEGY remains supported.
    return ""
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

    if {$strategy ne ""} {
        set_run_property_if_present $run_obj strategy $strategy
    } else {
        reset_run_property_if_present $run_obj strategy
    }
    if {$directive ne ""} {
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.DIRECTIVE $directive
    }
    if {$control_set_threshold ne ""} {
        set_run_property_if_present $run_obj \
            STEPS.SYNTH_DESIGN.ARGS.CONTROL_SET_OPT_THRESHOLD $control_set_threshold
    } else {
        reset_run_property_if_present $run_obj \
            STEPS.SYNTH_DESIGN.ARGS.CONTROL_SET_OPT_THRESHOLD
    }
    if {$resource_sharing ne ""} {
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.RESOURCE_SHARING $resource_sharing
    } else {
        reset_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.RESOURCE_SHARING
    }
    if {$no_lc ne ""} {
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.NO_LC $no_lc
    } else {
        reset_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.NO_LC
    }

    set define_opts [verilog_define_synth_options]
    set_run_property_if_present $run_obj {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} $define_opts
}

proc alkaid_managed_impl_hook_names {} {
    return [list \
        vivado_alkaid_soc_marginal_fanout_common.tcl \
        vivado_alkaid_soc_marginal_fanout_pre.tcl \
        vivado_alkaid_soc_marginal_fanout_post.tcl]
}

proc alkaid_add_utils_file {utils_fileset file_path} {
    set existing [get_files -quiet -of_objects $utils_fileset $file_path]
    if {[llength $existing] > 0} {
        return
    }
    if {[catch {add_files -fileset [get_property NAME $utils_fileset] \
            -norecurse $file_path} message]} {
        error "Could not add managed Vivado hook $file_path to utils_1: $message"
    }
}

proc alkaid_install_managed_impl_hooks {project_path} {
    global alkaid_launch_run_tool_dir

    set utils_filesets [get_filesets -quiet utils_1]
    if {[llength $utils_filesets] != 1} {
        error "Expected exactly one utils_1 fileset for managed Vivado hooks, found [llength $utils_filesets]"
    }
    set utils_fileset [lindex $utils_filesets 0]
    set project_dir [file dirname [file normalize $project_path]]
    set hook_dir [file join $project_dir alkaid_vivado_hooks]
    if {[catch {file mkdir $hook_dir} message]} {
        error "Could not create managed Vivado hook directory $hook_dir: $message"
    }

    array set installed_hooks {}
    foreach hook_name [alkaid_managed_impl_hook_names] {
        set source_path [file join $alkaid_launch_run_tool_dir $hook_name]
        if {![file isfile $source_path]} {
            error "Managed Vivado hook is missing: $source_path"
        }
        set installed_path [file join $hook_dir $hook_name]
        if {[catch {file copy -force $source_path $installed_path} message]} {
            error "Could not install managed Vivado hook $installed_path: $message"
        }
        alkaid_add_utils_file $utils_fileset $installed_path
        set installed_hooks($hook_name) [file normalize $installed_path]
    }
    return [array get installed_hooks]
}

proc alkaid_set_managed_impl_hook {run_obj property_name hook_path} {
    if {[lsearch -exact [list_property $run_obj] $property_name] < 0} {
        error "Vivado run [get_property NAME $run_obj] does not support required hook property $property_name"
    }
    set existing [string trim [get_property $property_name $run_obj]]
    set expected [file normalize $hook_path]
    if {$existing ne "" && [file normalize $existing] ne $expected} {
        error "Refusing to replace existing $property_name hook '$existing' on [get_property NAME $run_obj]; preserve or merge it explicitly before enabling the managed fanout hook"
    }
    if {[catch {set_property $property_name $expected $run_obj} message]} {
        error "Could not set $property_name on [get_property NAME $run_obj]: $message"
    }
    puts "Set [get_property NAME $run_obj] $property_name = $expected"
}

proc alkaid_clear_managed_impl_hook {run_obj property_name hook_path} {
    if {[lsearch -exact [list_property $run_obj] $property_name] < 0} {
        return
    }
    set existing [string trim [get_property $property_name $run_obj]]
    if {$existing eq "" || [file normalize $existing] ne [file normalize $hook_path]} {
        return
    }
    if {[catch {reset_property $property_name $run_obj} message]} {
        error "Could not clear managed $property_name hook on [get_property NAME $run_obj]: $message"
    }
    puts "Cleared managed [get_property NAME $run_obj] $property_name hook"
}

proc configure_marginal_fanout_hooks {run_obj project_path enable} {
    array set hooks [alkaid_install_managed_impl_hooks $project_path]
    set pre_property STEPS.PHYS_OPT_DESIGN.TCL.PRE
    set post_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.TCL.PRE

    if {!$enable} {
        # A caller that disables either normal physopt stage should not retain
        # this paired optimization from an earlier project invocation.  Leave
        # unrelated user hooks untouched.
        alkaid_clear_managed_impl_hook $run_obj $pre_property \
            $hooks(vivado_alkaid_soc_marginal_fanout_pre.tcl)
        alkaid_clear_managed_impl_hook $run_obj $post_property \
            $hooks(vivado_alkaid_soc_marginal_fanout_post.tcl)
        return
    }

    # Vivado exposes one pre-hook per step.  Do not silently replace a user
    # hook: failing before launch preserves the existing flow state instead of
    # changing it behind the user's back.
    alkaid_set_managed_impl_hook $run_obj $pre_property \
        $hooks(vivado_alkaid_soc_marginal_fanout_pre.tcl)
    alkaid_set_managed_impl_hook $run_obj $post_property \
        $hooks(vivado_alkaid_soc_marginal_fanout_post.tcl)
}

proc configure_impl_run {run_name project_path} {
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
        # A directive alone does not enable this optional implementation
        # stage in a project run.  Keep it explicitly enabled whenever the
        # caller requests one, otherwise generated impl scripts stop at
        # route_design even though the Makefile asks for post-route physopt.
        set_run_property_if_present $run_obj STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true
        set_run_property_if_present $run_obj STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE $post_route_phys_opt_directive
    } else {
        set_run_property_if_present $run_obj STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED false
    }

    # The hook only supplements the existing pre- and post-route physical
    # optimization stages; it does not create a hidden alternative flow.
    configure_marginal_fanout_hooks $run_obj $project_path \
        [expr {$phys_opt_directive ne "" && $post_route_phys_opt_directive ne ""}]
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

proc clock_wizard_output_frequency {} {
    # open_project does not make a block design current.  Load the Alkaid BD
    # explicitly so the OOC-only constraint is derived from the same clock
    # wizard that constrains the complete implementation.
    set bd_files [get_files -quiet */alkaid_soc_t1.bd]
    if {[llength $bd_files] == 0} {
        set bd_files [get_files -quiet *alkaid_soc_t1.bd]
    }
    if {[llength $bd_files] != 1} {
        error "Expected exactly one alkaid_soc_t1.bd in the project, found [llength $bd_files]"
    }
    open_bd_design [lindex $bd_files 0]

    set clk_wizards [get_bd_cells -quiet -hier \
        -filter {VLNV =~ "xilinx.com:ip:clk_wiz:*"}]
    if {[llength $clk_wizards] != 1} {
        error "Expected exactly one clock wizard in the block design, found [llength $clk_wizards]"
    }

    set clk_wiz [lindex $clk_wizards 0]
    set output_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ
    if {[lsearch -exact [list_property $clk_wiz] $output_property] < 0} {
        error "Clock wizard [get_property NAME $clk_wiz] has no $output_property property"
    }

    set core_clk_mhz [get_property $output_property $clk_wiz]
    if {![string is double -strict $core_clk_mhz] || $core_clk_mhz <= 0.0} {
        error "Clock wizard output frequency must be positive, got '$core_clk_mhz'"
    }
    return $core_clk_mhz
}

proc configure_ooc_clock_constraint {run_name project_path} {
    set core_clk_mhz [clock_wizard_output_frequency]

    # The standalone core has no clock wizard. Derive this synthesis-only
    # constraint from the configured block-design wizard; the complete design
    # itself is constrained only by the wizard's generated clock.
    set clk_period [format "%.3f" [expr {1000.0 / double($core_clk_mhz)}]]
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
    puts $fp "# Derived from clk_wiz_0 CLKOUT1_REQUESTED_OUT_FREQ=$core_clk_mhz MHz."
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
configure_known_tool_notice_policy
configure_board_constraint_usage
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
    configure_impl_run impl_1 $project_path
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
