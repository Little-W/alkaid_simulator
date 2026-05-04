set variant [lindex $argv 0]
if {$variant eq ""} {
    error "Usage: vivado -mode batch -source build_and_program_variant.tcl -tclargs <variant>"
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir ../..]]
set read_root [file normalize [file join $script_dir vivado_src $variant]]
if {![file exists $read_root]} {
    set read_root $repo_root
}
set variant_dir [file normalize [file join $script_dir $variant]]
set work_dir [file normalize [file join $script_dir vivado_runs $variant]]
set xdc_path [file normalize [file join $script_dir alkaid_fpga_minimal.xdc]]
set itcm_mem [file normalize [file join $variant_dir mem main_itcm.mem]]
set dtcm_mem [file normalize [file join $variant_dir mem main_dtcm.mem]]

if {![file exists $variant_dir]} {
    error "Variant directory not found: $variant_dir"
}
if {![file exists $itcm_mem] || ![file exists $dtcm_mem]} {
    error "Missing BRAM init mem files under $variant_dir/mem"
}

file mkdir $work_dir
cd $work_dir
create_project -force "alkaid_$variant" . -part xc7a200tfbg484-3
set_property is_compile_unit_mode true [current_fileset]
set_property XPM_LIBRARIES XPM_MEMORY [current_project]

set define_args [list]
set def_fh [open [file join $variant_dir defines.txt] r]
while {[gets $def_fh line] >= 0} {
    set line [string trim $line]
    if {$line ne "" && ![string match "#*" $line]} {
        lappend define_args -define $line
    }
}
close $def_fh

lappend define_args -define ALKAID_INIT_ITCM=1
lappend define_args -define ALKAID_INIT_DTCM=1
lappend define_args -define ALKAID_XILINX_XPM
lappend define_args -define "ALKAID_ITCM_INIT_FILE=\"$itcm_mem\""
lappend define_args -define "ALKAID_DTCM_INIT_FILE=\"$dtcm_mem\""

set include_dirs [list \
    [file join $read_root deps/hardware-level/src/alkaid/rtl/core] \
    [file join $read_root deps/hardware-level/src/alkaid/rtl/utils] \
    [file join $read_root deps/hardware-level/src/alkaid/rtl/soc] \
    [file join $read_root deps/hardware-level/src/alkaid/rtl/subsys] \
    [file join $read_root deps/hardware-level/src/alkaid/rtl/perips] \
    [file join $read_root deps/hardware-level/src/alkaid/fpga] \
]
set_property include_dirs $include_dirs [current_fileset]

set fh [open [file join $variant_dir rtl_files.f] r]
while {[gets $fh relpath] >= 0} {
    set relpath [string trim $relpath]
    if {$relpath ne "" && ![string match "#*" $relpath]} {
        read_verilog -sv {*}$define_args [file normalize [file join $read_root $relpath]]
    }
}
close $fh

add_files -fileset constrs_1 $xdc_path
set_property top fpga_top [current_fileset]
update_compile_order -fileset sources_1

launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    error "synth_1 did not complete"
}

launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "impl_1 did not complete"
}

set bit_path [file normalize [glob -nocomplain [file join $work_dir alkaid_$variant.runs impl_1 *.bit]]]
if {$bit_path eq ""} {
    error "Bitstream not found"
}
set out_bit [file normalize [file join $variant_dir "$variant.bit"]]
file copy -force $bit_path $out_bit
puts "BITSTREAM=$out_bit"

open_hw_manager
connect_hw_server -url localhost:3121
open_hw_target
set devs [get_hw_devices]
if {[llength $devs] == 0} {
    error "No FPGA devices found on hardware target"
}
set dev [lindex $devs 0]
current_hw_device $dev
refresh_hw_device $dev
set_property PROGRAM.FILE $out_bit $dev
program_hw_devices $dev
puts "PROGRAMMED=$variant DEVICE=$dev BIT=$out_bit"
