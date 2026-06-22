set project_path [lindex $argv 0]
if {$project_path eq ""} {
    set project_path "/home/etc/FPGA/jichuangsai/alioth_soc/rv_test.xpr"
}

set ip_repo_src [lindex $argv 1]
if {$ip_repo_src eq ""} {
    set ip_repo_src "/home/etc/FPGA/jichuangsai/ip_soc/src"
}

proc copy_tree_force {src_dir dst_dir} {
    if {![file isdirectory $src_dir] || ![file isdirectory $dst_dir]} {
        return
    }

    foreach item [glob -nocomplain -directory $src_dir *] {
        if {[file isdirectory $item]} {
            continue
        }
        file copy -force $item $dst_dir
    }
}

proc sync_current_ipshared {project_path ip_repo_src} {
    set copied_dirs 0
    set project_dir [file dirname $project_path]
    set bases [list \
        [file join $project_dir rv_test.ip_user_files bd alioth_soc_t1 ipshared] \
        [file join $project_dir rv_test.gen sources_1 bd alioth_soc_t1 ipshared]]

    foreach base $bases {
        foreach hash_dir [glob -nocomplain -directory $base -types d *] {
            set dst_src [file join $hash_dir src]
            if {[file isdirectory $dst_src]} {
                puts "Syncing generated ipshared RTL into $dst_src"
                copy_tree_force $ip_repo_src $dst_src
                incr copied_dirs
            }
        }
    }

    if {$copied_dirs == 0} {
        puts "WARNING: no generated ipshared src directory found to sync"
    }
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

proc remove_stale_alioth_soc_products {project_path} {
    set project_dir [file dirname $project_path]
    set ooc_run_dir [file join $project_dir rv_test.runs alioth_soc_t1_alioth_soc_0_0_synth_1]
    set wrapper_run_dir [file join $project_dir rv_test.runs synth_1]
    set gen_ip_dir [file join $project_dir rv_test.gen sources_1 bd alioth_soc_t1 ip alioth_soc_t1_alioth_soc_0_0_1]
    set user_ip_dir [file join $project_dir rv_test.ip_user_files bd alioth_soc_t1 ip alioth_soc_t1_alioth_soc_0_0_1]

    set product_patterns [list \
        [file join $ooc_run_dir alioth_soc_t1_alioth_soc_0_0.dcp] \
        [file join $ooc_run_dir alioth_soc_t1_alioth_soc_0_0_utilization_synth.rpt] \
        [file join $ooc_run_dir alioth_soc_t1_alioth_soc_0_0_utilization_synth.pb] \
        [file join $ooc_run_dir alioth_soc_t1_alioth_soc_0_0.vds] \
        [file join $ooc_run_dir __synthesis_is_complete__] \
        [file join $ooc_run_dir .vivado.begin.rst] \
        [file join $ooc_run_dir .vivado.end.rst] \
        [file join $wrapper_run_dir alioth_soc_t1_wrapper.dcp] \
        [file join $wrapper_run_dir alioth_soc_t1_wrapper_utilization_synth.rpt] \
        [file join $wrapper_run_dir alioth_soc_t1_wrapper_utilization_synth.pb] \
        [file join $gen_ip_dir alioth_soc_t1_alioth_soc_0_0.dcp] \
        [file join $gen_ip_dir alioth_soc_t1_alioth_soc_0_0_stub.v] \
        [file join $gen_ip_dir alioth_soc_t1_alioth_soc_0_0_stub.vhdl] \
        [file join $gen_ip_dir alioth_soc_t1_alioth_soc_0_0_sim_netlist.v] \
        [file join $gen_ip_dir alioth_soc_t1_alioth_soc_0_0_sim_netlist.vhdl] \
        [file join $user_ip_dir alioth_soc_t1_alioth_soc_0_0_sim_netlist.v] \
        [file join $user_ip_dir alioth_soc_t1_alioth_soc_0_0_sim_netlist.vhdl]]

    foreach pattern $product_patterns {
        foreach item [glob -nocomplain $pattern] {
            puts "Removing stale generated alioth_soc product $item"
            file delete -force $item
        }
    }
}

open_project $project_path

set bd_file [get_files -quiet */alioth_soc_t1.bd]
if {[llength $bd_file] == 0} {
    set bd_file [get_files -quiet *alioth_soc_t1.bd]
}
if {[llength $bd_file] == 0} {
    error "alioth_soc_t1.bd not found in project"
}
set bd_file [lindex $bd_file 0]

open_bd_design $bd_file
update_ip_catalog

set alioth_ips [get_ips -quiet alioth_soc_t1_alioth_soc_0_0]
if {[llength $alioth_ips] > 0} {
    if {[catch {upgrade_ip -quiet $alioth_ips} msg]} {
        puts "WARNING: upgrade_ip skipped or failed: $msg"
    }
}

validate_bd_design
save_bd_design
# Keep the alioth_soc custom IP as an out-of-context checkpoint. CORE area is
# measured from this DCP; Singular BD synthesis drops the per-IP synth run and
# can leave stale generated IP DCPs in place.
set_property synth_checkpoint_mode Hierarchical $bd_file
generate_target all $bd_file
export_ip_user_files -of_objects $bd_file -no_script -sync -force -quiet
sync_current_ipshared $project_path $ip_repo_src
remove_stale_alioth_soc_products $project_path

reset_run_if_present alioth_soc_t1_alioth_soc_0_0_synth_1
reset_run_if_present synth_1
reset_run_if_present impl_1

close_project
