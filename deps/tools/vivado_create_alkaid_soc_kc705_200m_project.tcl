set project_dir [lindex $argv 0]
if {$project_dir eq ""} {
    set project_dir "build/vivado_a200t"
}

set ip_repo_dir [lindex $argv 1]
if {$ip_repo_dir eq ""} {
    set ip_repo_dir "/home/etc/FPGA/jichuangsai/ip_soc"
}

set bd_tcl [lindex $argv 2]
if {$bd_tcl eq ""} {
    set bd_tcl "/home/etc/FPGA/jichuangsai/alkaid_soc/alkaid_soc_t1.tcl"
}

set part_name [lindex $argv 3]
if {$part_name eq ""} {
    set part_name "xc7a200tfbg484-3"
}

set board_part [lindex $argv 4]
if {$board_part eq ""} {
    # The A200T board used by this project has no installed Vivado board part.
    set board_part ""
}

set sys_clk_mhz [lindex $argv 5]
if {$sys_clk_mhz eq ""} {
    set sys_clk_mhz 50.000
}

set core_clk_mhz [lindex $argv 6]
if {$core_clk_mhz eq ""} {
    set core_clk_mhz 150.000
}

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

proc set_property_if_present {obj prop value} {
    if {[lsearch -exact [list_property $obj] $prop] < 0} {
        puts "Skipping missing property $prop on $obj"
        return
    }

    if {[catch {set_property $prop $value $obj} msg]} {
        puts "WARNING: failed to set $prop=$value on $obj: $msg"
    } else {
        puts "Set $prop=$value on $obj"
    }
}

proc configure_clk_wizard {sys_clk_mhz core_clk_mhz} {
    if {![string is double -strict $sys_clk_mhz] || $sys_clk_mhz <= 0.0} {
        error "Board clock frequency must be positive, got '$sys_clk_mhz'"
    }
    if {![string is double -strict $core_clk_mhz] || $core_clk_mhz <= 0.0} {
        error "Core clock frequency must be positive, got '$core_clk_mhz'"
    }

    set clk_wiz [get_bd_cells -quiet clk_wiz_0]
    if {[llength $clk_wiz] == 0} {
        error "clk_wiz_0 not found in block design"
    }
    set clk_wiz [lindex $clk_wiz 0]

    # Let Clocking Wizard select a legal MMCM solution.  The requested output
    # frequency creates the generated-clock timing constraint for the complete
    # block design; no core-period XDC or profile-specific MMCM table is used.
    foreach setting [list \
        [list CONFIG.PRIM_IN_FREQ $sys_clk_mhz] \
        [list CONFIG.CLKIN1_JITTER_PS 200.0] \
        [list CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $core_clk_mhz] \
        [list CONFIG.NUM_OUT_CLKS 1] \
        [list CONFIG.CLKOUT2_USED false] \
        [list CONFIG.RESET_TYPE ACTIVE_LOW] \
    ] {
        set_property_if_present $clk_wiz [lindex $setting 0] [lindex $setting 1]
    }
}

proc create_alkaid_soc_bd {sys_clk_mhz core_clk_mhz} {
    create_bd_design alkaid_soc_t1
    current_bd_design alkaid_soc_t1

    set uart_0 [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:uart_rtl:1.0 UART_0]
    set gpio0 [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:gpio_rtl:1.0 GPIO0]

    set sys_clk_hz [expr {int(round(double($sys_clk_mhz) * 1000000.0))}]
    set sys_clk [create_bd_port -dir I -type clk -freq_hz $sys_clk_hz sys_clk]
    set_property -dict [list \
        CONFIG.CLK_DOMAIN {sys_clk_100MHz} \
        CONFIG.FREQ_HZ $sys_clk_hz \
    ] $sys_clk

    set sys_rst_n [create_bd_port -dir I -type rst sys_rst_n]
    set_property -dict [list CONFIG.POLARITY {ACTIVE_LOW}] $sys_rst_n

    create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clk_wiz_0
    configure_clk_wizard $sys_clk_mhz $core_clk_mhz

    set proc_sys_reset_0 [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 proc_sys_reset_0]
    set alkaid_soc_0 [create_bd_cell -type ip -vlnv xilinx.com:user:alkaid_soc:1.0 alkaid_soc_0]

    connect_bd_intf_net -intf_net alkaid_soc_0_UART \
        [get_bd_intf_ports $uart_0] [get_bd_intf_pins alkaid_soc_0/UART]
    connect_bd_intf_net -intf_net alkaid_soc_0_GPIO0 \
        [get_bd_intf_ports $gpio0] [get_bd_intf_pins alkaid_soc_0/GPIO0]

    connect_bd_net -net sys_clk_1 \
        [get_bd_ports sys_clk] [get_bd_pins clk_wiz_0/clk_in1]
    connect_bd_net -net clk_wiz_0_clk_out1 \
        [get_bd_pins clk_wiz_0/clk_out1] \
        [get_bd_pins proc_sys_reset_0/slowest_sync_clk] \
        [get_bd_pins alkaid_soc_0/clk]
    connect_bd_net -net clk_wiz_0_locked \
        [get_bd_pins clk_wiz_0/locked] \
        [get_bd_pins proc_sys_reset_0/dcm_locked]
    connect_bd_net -net proc_sys_reset_0_interconnect_aresetn \
        [get_bd_pins proc_sys_reset_0/interconnect_aresetn] \
        [get_bd_pins alkaid_soc_0/rst_n]
    connect_bd_net -net sys_rst_n_1 \
        [get_bd_ports sys_rst_n] \
        [get_bd_pins clk_wiz_0/resetn] \
        [get_bd_pins proc_sys_reset_0/ext_reset_in]

    save_bd_design
}

file mkdir $project_dir
set project_dir [file normalize $project_dir]
set ip_repo_dir [file normalize $ip_repo_dir]
set bd_tcl [file normalize $bd_tcl]

if {![file isdirectory $ip_repo_dir]} {
    error "IP repository not found: $ip_repo_dir"
}

create_project rv_test $project_dir -part $part_name -force
if {$board_part ne ""} {
    set_property board_part $board_part [current_project]
}
set_property target_language Verilog [current_project]
set_property ip_repo_paths $ip_repo_dir [current_project]
update_ip_catalog -rebuild

create_alkaid_soc_bd $sys_clk_mhz $core_clk_mhz
set bd_file [get_files -quiet */alkaid_soc_t1.bd]
if {[llength $bd_file] == 0} {
    set bd_file [get_files -quiet *alkaid_soc_t1.bd]
}
if {[llength $bd_file] == 0} {
    error "alkaid_soc_t1.bd was not created"
}
set bd_file [lindex $bd_file 0]
open_bd_design $bd_file

set sys_clk [get_bd_ports -quiet sys_clk]
if {[llength $sys_clk] == 0} {
    error "sys_clk BD port not found"
}
set sys_clk [lindex $sys_clk 0]
set sys_clk_hz [expr {int(round(double($sys_clk_mhz) * 1000000.0))}]
set_property_if_present $sys_clk CONFIG.FREQ_HZ $sys_clk_hz
set_property_if_present $sys_clk CONFIG.CLK_DOMAIN sys_clk_100MHz

configure_clk_wizard $sys_clk_mhz $core_clk_mhz
validate_bd_design
save_bd_design

set xdc_dir [file join $project_dir rv_test.srcs constrs_1 new]
file mkdir $xdc_dir
set xdc_file [file join $xdc_dir "alkaid_a200t_board_clock.xdc"]
set sys_clk_period [format "%.3f" [expr {1000.0 / double($sys_clk_mhz)}]]
set fp [open $xdc_file w]
puts $fp "# Alkaid A200T board-level input constraints."
puts $fp "# sys_clk is a ${sys_clk_mhz} MHz board input; clk_wiz_0 generates the SoC clock."
puts $fp "# The clock wizard IP owns the synthesis clock constraint."
puts $fp "set_false_path -from \[get_ports sys_rst_n\]"
puts $fp "set_property CFGBVS VCCO \[current_design\]"
puts $fp "set_property CONFIG_VOLTAGE 2.5 \[current_design\]"
puts $fp "set_property BITSTREAM.GENERAL.COMPRESS true \[current_design\]"
close $fp
add_files -fileset constrs_1 -norecurse $xdc_file
set xdc_obj [lindex [get_files -quiet $xdc_file] 0]
if {$xdc_obj ne ""} {
    set_property USED_IN_SYNTHESIS false $xdc_obj
    set_property USED_IN_IMPLEMENTATION true $xdc_obj
}

generate_target all $bd_file
set wrapper_file [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 hdl alkaid_soc_t1_wrapper.v]
if {[file exists $wrapper_file] && [llength [get_files -quiet $wrapper_file]] == 0} {
    add_files -norecurse -fileset sources_1 $wrapper_file
}
if {[file exists $wrapper_file]} {
    set_property top alkaid_soc_t1_wrapper [get_filesets sources_1]
}
update_compile_order -fileset sources_1

close_project

puts "Created Alkaid A200T project: [file join $project_dir rv_test.xpr]"
puts "Input clock: ${sys_clk_mhz} MHz"
puts "Clock wizard output target: ${core_clk_mhz} MHz"
