set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir ../../..]]
set filelist_path [file join $script_dir rtl_files.f]
set defines_path [file join $script_dir defines.txt]
set define_args [list]
set def_fh [open $defines_path r]
while {[gets $def_fh line] >= 0} {
    set line [string trim $line]
    if {$line ne "" && ![string match "#*" $line]} {
        lappend define_args -define $line
    }
}
close $def_fh
set fh [open $filelist_path r]
while {[gets $fh relpath] >= 0} {
    set relpath [string trim $relpath]
    if {$relpath ne "" && ![string match "#*" $relpath]} {
        read_verilog -sv {*}${define_args} [file normalize [file join $repo_root $relpath]]
    }
}
close $fh
set_property top fpga_top [current_fileset]
