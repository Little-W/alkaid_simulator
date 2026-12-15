source [file join [file dirname [info script]] vivado_alkaid_soc_npu_ports.tcl]

set project_path [lindex $argv 0]
if {$project_path eq ""} {
    set project_path "/home/etc/FPGA/jichuangsai/alkaid_soc/rv_test.xpr"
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
        set dst [file join $dst_dir [file tail $item]]
        if {[file isdirectory $item]} {
            file mkdir $dst
            copy_tree_force $item $dst
        } else {
            file copy -force $item $dst_dir
        }
    }
}

# Vivado serializes every matching project message rule into each generated
# run script.  The project carried a stale suppression for Common 17-179;
# generated run Tcl already installs its own rule, so even one project copy
# produces a duplicate-rule warning.  Remove only that stale project rule and
# leave all unrelated project rules untouched.
proc remove_duplicate_project_msg_rules {project_file message_id} {
    if {![file exists $project_file]} {
        return
    }

    set fp [open $project_file r]
    set content [read $fp]
    close $fp

    set out_lines [list]
    set block_lines [list]
    set in_rule 0
    set removed 0

    foreach line [split $content "\n"] {
        if {!$in_rule && [string trim $line] eq "<MsgRule>"} {
            set in_rule 1
            set block_lines [list $line]
            continue
        }

        if {$in_rule} {
            lappend block_lines $line
            if {[string first "</MsgRule>" $line] >= 0} {
                set block_text [join $block_lines "\n"]
                set message_attr "<MsgAttr Name=\"Id\" Val=\"${message_id}\"/>"
                if {[string first $message_attr $block_text] >= 0} {
                    incr removed
                } else {
                    foreach block_line $block_lines {
                        lappend out_lines $block_line
                    }
                }
                set in_rule 0
                set block_lines [list]
            }
        } else {
            lappend out_lines $line
        }
    }

    if {$in_rule} {
        foreach block_line $block_lines {
            lappend out_lines $block_line
        }
    }

    if {$removed > 0} {
        set fp [open $project_file w]
        puts -nonewline $fp [join $out_lines "\n"]
        close $fp
        puts "Removed $removed duplicate Common ${message_id} message rules from $project_file"
    }
}

# The native refresh intentionally removes stale generated IP products before
# reopening the project.  Vivado then reports the missing generated-run file
# and the temporarily locked custom IP before this script upgrades and
# regenerates it.  These two notices describe that deliberate intermediate
# state; a real upgrade failure remains visible below.
proc configure_preproject_sync_notice_policy {} {
    foreach message_id [list {Project 1-509} {BD 41-1661}] {
        catch {reset_msg_config -quiet -id $message_id -suppress}
        set_msg_config -id $message_id -suppress
    }
}

proc remove_xml_file_entry_by_suffix {xml_file source_suffix} {
    if {![file exists $xml_file]} {
        return
    }

    set fp [open $xml_file r]
    set content [read $fp]
    close $fp

    set out_lines [list]
    set block_lines [list]
    set in_file 0
    set removed 0

    foreach line [split $content "\n"] {
        if {!$in_file && ([string first "<spirit:file>" $line] >= 0)} {
            set in_file 1
            set block_lines [list $line]
            continue
        }

        if {$in_file} {
            lappend block_lines $line
            if {[string first "</spirit:file>" $line] >= 0} {
                set block_text [join $block_lines "\n"]
                if {[string first "${source_suffix}</spirit:name>" $block_text] >= 0} {
                    incr removed
                } else {
                    foreach block_line $block_lines {
                        lappend out_lines $block_line
                    }
                }
                set in_file 0
                set block_lines [list]
            }
        } else {
            lappend out_lines $line
        }
    }

    if {$in_file} {
        foreach block_line $block_lines {
            lappend out_lines $block_line
        }
    }

    if {$removed > 0} {
        set fp [open $xml_file w]
        puts -nonewline $fp [join $out_lines "\n"]
        close $fp
        puts "Removed $removed duplicate source entries ending with $source_suffix from $xml_file"
    }
}

proc remove_duplicate_perip_top_sources {xml_file} {
    remove_xml_file_entry_by_suffix $xml_file "src/apb_gpio/apb_gpio.v"
    remove_xml_file_entry_by_suffix $xml_file "src/apb_uart/apb_uart.v"
}

proc remove_stale_ooo_component_sources {xml_file ip_repo_src} {
    remove_xml_file_entry_by_suffix $xml_file "src/ooo_dispatch_dp.sv"
    remove_xml_file_entry_by_suffix $xml_file "src/branch_context.sv"

    foreach stale_file {
        ooo_dispatch_dp.sv
        branch_context.sv
    } {
        set path [file join $ip_repo_src $stale_file]
        if {[file exists $path]} {
            puts "Removing stale Alkaid SoC source $path"
            file delete -force $path
        }
    }
}

proc remove_stale_ooo_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set content [remove_xml_named_block $content modelParameter ENABLE_SUPERSCALAR changed]
    set content [remove_xml_named_block $content parameter ENABLE_SUPERSCALAR changed]

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed stale OoO IP parameters from $component_xml"
    }
}

proc remove_stale_ooo_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set content [remove_tcl_proc $content "update_PARAM_VALUE.ENABLE_SUPERSCALAR" changed]
    set content [remove_tcl_proc $content "validate_PARAM_VALUE.ENABLE_SUPERSCALAR" changed]
    set content [remove_tcl_proc $content "update_MODELPARAM_VALUE.ENABLE_SUPERSCALAR" changed]

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed stale OoO XGUI procs from $xgui_tcl"
    }
}

# An earlier experimental IP package exposed this switch, but the RTL now
# selects the shared write-index structure directly from the static history
# geometry. Remove every generated representation before upgrading the cell so
# stale BD metadata cannot regenerate a named parameter override.
proc remove_retired_tage_shared_write_index_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set name ENABLE_BPU_TAGE_SHARED_WRITE_INDEX
    set content [remove_xml_named_block $content modelParameter $name changed]
    set content [remove_xml_named_block $content parameter $name changed]

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed retired TAGE write-index IP parameter from $component_xml"
    }
}

proc remove_retired_tage_shared_write_index_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set name ENABLE_BPU_TAGE_SHARED_WRITE_INDEX
    foreach proc_name [list \
            "update_PARAM_VALUE.$name" \
            "validate_PARAM_VALUE.$name" \
            "update_GUI_for_PARAM_VALUE.$name" \
            "update_gui_for_PARAM_VALUE.$name" \
            "update_PARAM_ENABLEMENT.$name" \
            "update_MODELPARAM_VALUE.$name"] {
        set content [remove_tcl_proc $content $proc_name changed]
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed retired TAGE write-index XGUI parameter from $xgui_tcl"
    }
}

proc ensure_component_source_file {component_xml source_name anchor_name} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set source_entry "      <spirit:file>\n        <spirit:name>$source_name</spirit:name>\n        <spirit:fileType>systemVerilogSource</spirit:fileType>\n        <spirit:userFileType>IMPORTED_FILE</spirit:userFileType>\n      </spirit:file>\n"

    set out_lines [list]
    set block_lines [list]
    set in_file 0
    set anchors 0

    foreach line [split $content "\n"] {
        if {!$in_file && [string first "<spirit:file>" $line] >= 0} {
            set in_file 1
            set block_lines [list $line]
            continue
        }

        if {$in_file} {
            lappend block_lines $line
            if {[string first "</spirit:file>" $line] >= 0} {
                set block_text [join $block_lines "\n"]
                set file_name ""
                regexp {<spirit:name>([^<]+)</spirit:name>} $block_text match file_name

                if {$file_name ne $source_name} {
                    foreach block_line $block_lines {
                        lappend out_lines $block_line
                    }
                    if {$file_name eq $anchor_name} {
                        incr anchors
                        foreach source_line [split [string trimright $source_entry "\n"] "\n"] {
                            lappend out_lines $source_line
                        }
                    }
                }

                set in_file 0
                set block_lines [list]
            }
            continue
        }

        lappend out_lines $line
    }

    if {$in_file} {
        foreach block_line $block_lines {
            lappend out_lines $block_line
        }
    }

    if {$anchors == 0} {
        error "Could not insert $source_name into $component_xml; anchor $anchor_name not found"
    }

    set new_content [join $out_lines "\n"]
    if {$new_content ne $content} {
        set fp [open $component_xml w]
        puts -nonewline $fp $new_content
        close $fp
        puts "Registered $source_name in $component_xml"
    }
}

proc insert_text_before_anchor {content anchor insert_text label file_name} {
    if {[string first $anchor $content] < 0} {
        error "Could not insert $label into $file_name; anchor not found"
    }

    return [string map [list $anchor "${insert_text}${anchor}"] $content]
}

proc insert_text_after_anchor {content anchor insert_text label file_name} {
    if {[string first $anchor $content] < 0} {
        error "Could not insert $label into $file_name; anchor not found"
    }

    return [string map [list $anchor "${anchor}${insert_text}"] $content]
}

proc ensure_alkaid_component_identity {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    foreach required {
        "<spirit:name>alkaid_soc</spirit:name>"
        "<spirit:modelName>alkaid_soc_top</spirit:modelName>"
        "src/alkaid_soc_top.sv"
        "xgui/alkaid_soc_v1_0.tcl"
    } {
        if {[string first $required $content] < 0} {
            puts "WARNING: Alkaid SoC IP identity entry missing from $component_xml: $required"
        }
    }
}

# Several packaged feature parameters use this named ON/OFF choice. Keep the
# choice in IP-XACT rather than relying on an implementation-specific choice
# identifier, otherwise Vivado renders a combo box with the raw value but no
# selectable entries.
proc ensure_alkaid_onoff_choice {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    if {[string first "<spirit:name>choice_pairs_alkaid_onoff</spirit:name>" $content] >= 0} {
        return
    }

    set choice "    <spirit:choice>\n      <spirit:name>choice_pairs_alkaid_onoff</spirit:name>\n      <spirit:enumeration spirit:text=\"ON\">1</spirit:enumeration>\n      <spirit:enumeration spirit:text=\"OFF\">0</spirit:enumeration>\n    </spirit:choice>\n"
    set content [insert_text_before_anchor $content "  </spirit:choices>\n" $choice \
        "Alkaid ON/OFF choice" $component_xml]

    if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
            $content match core_revision]} {
        regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
            $content "<xilinx:coreRevision>[expr {$core_revision + 1}]</xilinx:coreRevision>" content
    }

    set fp [open $component_xml w]
    puts -nonewline $fp $content
    close $fp
    puts "Registered reusable ON/OFF choice in $component_xml"
}

proc alkaid_xgui_tcl_path {ip_repo_dir} {
    return [file join $ip_repo_dir xgui alkaid_soc_v1_0.tcl]
}

proc replace_tcl_proc {content proc_name replacement changed_var} {
    upvar $changed_var changed

    set start [string first "proc $proc_name " $content]
    if {$start < 0} {
        return $content
    }

    set next_proc [string first "\nproc " $content [expr {$start + 1}]]
    if {$next_proc < 0} {
        set next_proc [string length $content]
    }

    set old_proc [string range $content $start [expr {$next_proc - 1}]]
    if {$old_proc ne $replacement} {
        set content [string replace $content $start [expr {$next_proc - 1}] $replacement]
        set changed 1
    }

    return $content
}

proc remove_extra_tcl_procs {content proc_name changed_var} {
    upvar $changed_var changed

    set first_start [string first "proc $proc_name " $content]
    if {$first_start < 0} {
        return $content
    }

    set search_start [expr {$first_start + 1}]
    while 1 {
        set start [string first "\nproc $proc_name " $content $search_start]
        if {$start < 0} {
            break
        }

        set next_proc [string first "\nproc " $content [expr {$start + 1}]]
        if {$next_proc < 0} {
            set next_proc [string length $content]
        }

        set content [string replace $content $start [expr {$next_proc - 1}] ""]
        set changed 1
    }

    return $content
}

proc remove_tcl_proc {content proc_name changed_var} {
    upvar $changed_var changed

    set search_start 0
    while 1 {
        set start [string first "proc $proc_name " $content $search_start]
        if {$start < 0} {
            break
        }

        if {$start > 0 && [string index $content [expr {$start - 1}]] ne "\n"} {
            set search_start [expr {$start + 1}]
            continue
        }

        set next_proc [string first "\nproc " $content [expr {$start + 1}]]
        if {$next_proc < 0} {
            set next_proc [string length $content]
        }

        set content [string replace $content $start [expr {$next_proc - 1}] ""]
        set changed 1
    }

    return $content
}

proc remove_xml_named_block {content tag_name object_name changed_var} {
    upvar $changed_var changed

    set start_re "<spirit:${tag_name}(>| )"
    set end_tag "</spirit:${tag_name}>"
    set name_tag "<spirit:name>${object_name}</spirit:name>"
    set out_lines [list]
    set block_lines [list]
    set in_block 0

    foreach line [split $content "\n"] {
        if {!$in_block && [regexp $start_re $line]} {
            set in_block 1
            set block_lines [list $line]
            continue
        }

        if {$in_block} {
            lappend block_lines $line
            if {[string first $end_tag $line] >= 0} {
                set block_text [join $block_lines "\n"]
                if {[string first $name_tag $block_text] >= 0} {
                    set changed 1
                } else {
                    foreach block_line $block_lines {
                        lappend out_lines $block_line
                    }
                }
                set in_block 0
                set block_lines [list]
            }
            continue
        }

        lappend out_lines $line
    }

    if {$in_block} {
        foreach block_line $block_lines {
            lappend out_lines $block_line
        }
    }

    return [join $out_lines "\n"]
}

proc set_xml_value_by_id {content value_id value changed_var} {
    upvar $changed_var changed
    set out_lines [list]

    foreach line [split $content "\n"] {
        if {[string first "spirit:id=\"$value_id\"" $line] >= 0} {
            set old_line $line
            regsub {>[^<]*</spirit:value>} $line ">$value</spirit:value>" line
            if {$line ne $old_line} {
                set changed 1
            }
        }
        lappend out_lines $line
    }

    return [join $out_lines "\n"]
}

proc set_xml_range_by_id {content value_id minimum maximum changed_var} {
    upvar $changed_var changed
    set out_lines [list]

    foreach line [split $content "\n"] {
        if {[string first "spirit:id=\"$value_id\"" $line] >= 0} {
            set old_line $line
            regsub {spirit:minimum="[^"]+"} $line "spirit:minimum=\"$minimum\"" line
            regsub {spirit:maximum="[^"]+"} $line "spirit:maximum=\"$maximum\"" line
            if {$line ne $old_line} {
                set changed 1
            }
        }
        lappend out_lines $line
    }

    return [join $out_lines "\n"]
}

proc ensure_alkaid_pipeline_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"

    if {[string first "MODELPARAM_VALUE.PIPELINE_STAGES" $content] < 0} {
        set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>PIPELINE_STAGES</spirit:name>\n        <spirit:displayName>Pipeline Stages</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.PIPELINE_STAGES\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.PIPELINE_STAGES&apos;))\" spirit:order=\"1\" spirit:minimum=\"3\" spirit:maximum=\"5\" spirit:rangeType=\"long\">5</spirit:value>\n      </spirit:modelParameter>\n"
        set content [insert_text_before_anchor $content $model_anchor $model_param \
            "PIPELINE_STAGES model parameter" $component_xml]
        set changed 1
    }

    if {[string first "spirit:id=\"PARAM_VALUE.PIPELINE_STAGES\"" $content] < 0} {
        set user_param "    <spirit:parameter>\n      <spirit:name>PIPELINE_STAGES</spirit:name>\n      <spirit:displayName>流水线级数</spirit:displayName>\n      <spirit:description>Select the 3, 4 or 5 stage implementation profile. The default profile is 5 stages.</spirit:description>\n      <spirit:value spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.PIPELINE_STAGES\" spirit:order=\"1\" spirit:minimum=\"3\" spirit:maximum=\"5\" spirit:rangeType=\"long\">5</spirit:value>\n    </spirit:parameter>\n"
        set content [insert_text_before_anchor $content $user_anchor $user_param \
            "PIPELINE_STAGES user parameter" $component_xml]
        set changed 1
    }

    set content [set_xml_value_by_id $content "PARAM_VALUE.PIPELINE_STAGES" 5 changed]
    set content [set_xml_value_by_id $content "MODELPARAM_VALUE.PIPELINE_STAGES" 5 changed]
    set content [set_xml_range_by_id $content "PARAM_VALUE.PIPELINE_STAGES" 3 5 changed]
    set content [set_xml_range_by_id $content "MODELPARAM_VALUE.PIPELINE_STAGES" 3 5 changed]
    set old_content $content
    set content [string map {
        "Select the 3, 4, 5 or 6 stage implementation profile."
        "Select the 3, 4 or 5 stage implementation profile."
    } $content]
    if {$content ne $old_content} {
        set changed 1
    }

    if {$changed} {
        if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
                $content match core_revision]} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
        }
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered PIPELINE_STAGES IP parameter in $component_xml"
    }
}

proc ensure_alkaid_pipeline_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set old_content $content
    set content [string map {
        "Select the 3, 4, 5 or 6 stage implementation profile."
        "Select the 3, 4 or 5 stage implementation profile."
    } $content]
    if {$content ne $old_content} {
        set changed 1
    }

    set param_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"

    if {[string first "proc update_PARAM_VALUE.PIPELINE_STAGES " $content] < 0} {
        set insert_text "proc update_PARAM_VALUE.PIPELINE_STAGES { PARAM_VALUE.PIPELINE_STAGES } {}\n"
        set content [insert_text_before_anchor $content $param_proc_anchor $insert_text \
            "PIPELINE_STAGES XGUI parameter procs" $xgui_tcl]
        set changed 1
    }

    # IP Integrator may invoke a validator while restoring an older cell
    # configuration, before dependent parameter objects exist. The supported
    # range is enforced by component.xml and configure_alkaid_feature_parameters.
    set validate_proc "proc validate_PARAM_VALUE.PIPELINE_STAGES { PARAM_VALUE.PIPELINE_STAGES } {\n  return true\n}"
    if {[string first "proc validate_PARAM_VALUE.PIPELINE_STAGES " $content] < 0} {
        set content [insert_text_before_anchor $content $param_proc_anchor \
            "\n${validate_proc}\n" "PIPELINE_STAGES XGUI validation proc" $xgui_tcl]
        set changed 1
    } else {
        set content [replace_tcl_proc $content "validate_PARAM_VALUE.PIPELINE_STAGES" \
            $validate_proc changed]
    }
    set content [remove_extra_tcl_procs $content \
        "validate_PARAM_VALUE.PIPELINE_STAGES" changed]

    if {[string first "proc update_MODELPARAM_VALUE.PIPELINE_STAGES " $content] < 0} {
        set insert_text "proc update_MODELPARAM_VALUE.PIPELINE_STAGES { MODELPARAM_VALUE.PIPELINE_STAGES PARAM_VALUE.PIPELINE_STAGES } {\n  set_property value \[get_property value \${PARAM_VALUE.PIPELINE_STAGES}\] \${MODELPARAM_VALUE.PIPELINE_STAGES}\n}\n\n"
        set content [insert_text_before_anchor $content $param_proc_anchor $insert_text \
            "PIPELINE_STAGES XGUI model parameter proc" $xgui_tcl]
        set changed 1
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered PIPELINE_STAGES XGUI parameter in $xgui_tcl"
    }
}

# ENABLE_ZBC is a real IP parameter rather than only a synthesis define.  The
# native project instantiates alkaid_soc_top from packaged IP, so registering
# both the user value and its generated model parameter is required for the
# block-design cell to propagate ENABLE_ZBC into the RTL.
proc ensure_alkaid_zbc_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"

    if {[string first "MODELPARAM_VALUE.ENABLE_ZBC" $content] < 0} {
        set model_param "      <spirit:modelParameter spirit:dataType=\"integer\">\n        <spirit:name>ENABLE_ZBC</spirit:name>\n        <spirit:displayName>Enable Zbc</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.ENABLE_ZBC\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.ENABLE_ZBC&apos;))\" spirit:order=\"6\" spirit:minimum=\"0\" spirit:maximum=\"1\" spirit:rangeType=\"long\">0</spirit:value>\n      </spirit:modelParameter>\n"
        set content [insert_text_before_anchor $content $model_anchor $model_param \
            "ENABLE_ZBC model parameter" $component_xml]
        set changed 1
    }

    if {[string first "spirit:id=\"PARAM_VALUE.ENABLE_ZBC\"" $content] < 0} {
        set user_param "    <spirit:parameter>\n      <spirit:name>ENABLE_ZBC</spirit:name>\n      <spirit:displayName>Zbc扩展</spirit:displayName>\n      <spirit:description>Enable the Zbc carry-less multiplication extension.</spirit:description>\n      <spirit:value spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.ENABLE_ZBC\" spirit:choiceRef=\"choice_pairs_e3a71f0e\" spirit:order=\"6\">0</spirit:value>\n    </spirit:parameter>\n"
        set content [insert_text_before_anchor $content $user_anchor $user_param \
            "ENABLE_ZBC user parameter" $component_xml]
        set changed 1
    }

    set content [set_xml_value_by_id $content "PARAM_VALUE.ENABLE_ZBC" 0 changed]
    set content [set_xml_value_by_id $content "MODELPARAM_VALUE.ENABLE_ZBC" 0 changed]
    set content [set_xml_range_by_id $content "PARAM_VALUE.ENABLE_ZBC" 0 1 changed]
    set content [set_xml_range_by_id $content "MODELPARAM_VALUE.ENABLE_ZBC" 0 1 changed]

    if {$changed} {
        if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
                $content match core_revision]} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
        }
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered ENABLE_ZBC IP parameter in $component_xml"
    }
}

proc ensure_alkaid_zbc_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set param_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"
    set update_proc "proc update_PARAM_VALUE.ENABLE_ZBC { PARAM_VALUE.ENABLE_ZBC } {}\n"
    set validate_proc "proc validate_PARAM_VALUE.ENABLE_ZBC { PARAM_VALUE.ENABLE_ZBC } {\n  return true\n}"
    set model_proc "proc update_MODELPARAM_VALUE.ENABLE_ZBC { MODELPARAM_VALUE.ENABLE_ZBC PARAM_VALUE.ENABLE_ZBC } {\n  set_property value \[get_property value \${PARAM_VALUE.ENABLE_ZBC}\] \${MODELPARAM_VALUE.ENABLE_ZBC}\n}"

    if {[string first "proc update_PARAM_VALUE.ENABLE_ZBC " $content] < 0} {
        set content [insert_text_before_anchor $content $param_proc_anchor \
            $update_proc "ENABLE_ZBC XGUI parameter proc" $xgui_tcl]
        set changed 1
    } else {
        set content [replace_tcl_proc $content "update_PARAM_VALUE.ENABLE_ZBC" \
            [string trimright $update_proc] changed]
    }

    if {[string first "proc validate_PARAM_VALUE.ENABLE_ZBC " $content] < 0} {
        set content [insert_text_before_anchor $content $param_proc_anchor \
            "\n${validate_proc}\n" "ENABLE_ZBC XGUI validation proc" $xgui_tcl]
        set changed 1
    } else {
        set content [replace_tcl_proc $content "validate_PARAM_VALUE.ENABLE_ZBC" \
            $validate_proc changed]
    }

    if {[string first "proc update_MODELPARAM_VALUE.ENABLE_ZBC " $content] < 0} {
        set content [insert_text_before_anchor $content $param_proc_anchor \
            "\n${model_proc}\n" "ENABLE_ZBC XGUI model parameter proc" $xgui_tcl]
        set changed 1
    } else {
        set content [replace_tcl_proc $content "update_MODELPARAM_VALUE.ENABLE_ZBC" \
            $model_proc changed]
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered ENABLE_ZBC XGUI parameter in $xgui_tcl"
    }
}

proc ensure_alkaid_hot_cache_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_hot_cache_core_revision 72
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"

    if {[string first "MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE" $content] < 0} {
        set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>ENABLE_LSU_HOT_CACHE</spirit:name>\n        <spirit:displayName>LSU L0 Cache</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.ENABLE_LSU_HOT_CACHE&apos;))\" spirit:order=\"9\" spirit:minimum=\"0\" spirit:maximum=\"1\" spirit:rangeType=\"long\">0</spirit:value>\n      </spirit:modelParameter>\n"
        set content [insert_text_before_anchor $content $model_anchor $model_param \
            "ENABLE_LSU_HOT_CACHE model parameter" $component_xml]
        set changed 1
    }

    if {[string first "MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH" $content] < 0} {
        set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>LSU_HOT_CACHE_DEPTH</spirit:name>\n        <spirit:displayName>LSU L0 Cache条目数</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.LSU_HOT_CACHE_DEPTH&apos;))\" spirit:order=\"10\" spirit:minimum=\"1\" spirit:maximum=\"64\" spirit:rangeType=\"long\">2</spirit:value>\n      </spirit:modelParameter>\n"
        set content [insert_text_before_anchor $content $model_anchor $model_param \
            "LSU_HOT_CACHE_DEPTH model parameter" $component_xml]
        set changed 1
    }

    if {[string first "spirit:id=\"PARAM_VALUE.ENABLE_LSU_HOT_CACHE\"" $content] < 0} {
        set user_param "    <spirit:parameter>\n      <spirit:name>ENABLE_LSU_HOT_CACHE</spirit:name>\n      <spirit:displayName>LSU L0 Cache</spirit:displayName>\n      <spirit:description>启用用于 load 依赖分支的轻量 LSU L0 Cache。</spirit:description>\n      <spirit:value spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.ENABLE_LSU_HOT_CACHE\" spirit:choiceRef=\"choice_pairs_alkaid_onoff\" spirit:order=\"9\">0</spirit:value>\n    </spirit:parameter>\n"
        set content [insert_text_before_anchor $content $user_anchor $user_param \
            "ENABLE_LSU_HOT_CACHE user parameter" $component_xml]
        set changed 1
    }

    if {[string first "spirit:id=\"PARAM_VALUE.LSU_HOT_CACHE_DEPTH\"" $content] < 0} {
        set user_param "    <spirit:parameter>\n      <spirit:name>LSU_HOT_CACHE_DEPTH</spirit:name>\n      <spirit:displayName>LSU L0 Cache条目数</spirit:displayName>\n      <spirit:description>直接映射 LSU L0 Cache 的条目数。</spirit:description>\n      <spirit:value spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.LSU_HOT_CACHE_DEPTH\" spirit:order=\"10\" spirit:minimum=\"1\" spirit:maximum=\"64\" spirit:rangeType=\"long\">2</spirit:value>\n    </spirit:parameter>\n"
        set content [insert_text_before_anchor $content $user_anchor $user_param \
            "LSU_HOT_CACHE_DEPTH user parameter" $component_xml]
        set changed 1
    }

    set old_content $content
    set content [string map [list \
        "<spirit:displayName>Enable LSU Hot Cache</spirit:displayName>" "<spirit:displayName>LSU L0 Cache</spirit:displayName>" \
        "<spirit:displayName>LSU Hot Cache Depth</spirit:displayName>" "<spirit:displayName>LSU L0 Cache条目数</spirit:displayName>" \
        "<spirit:displayName>LSU热点缓存</spirit:displayName>" "<spirit:displayName>LSU L0 Cache</spirit:displayName>" \
        "<spirit:displayName>Enable LSU L0 Cache</spirit:displayName>" "<spirit:displayName>LSU L0 Cache</spirit:displayName>" \
        "<spirit:displayName>LSU热点缓存深度</spirit:displayName>" "<spirit:displayName>LSU L0 Cache条目数</spirit:displayName>" \
        "<spirit:displayName>LSU L0 Cache Entries</spirit:displayName>" "<spirit:displayName>LSU L0 Cache条目数</spirit:displayName>" \
        "Enable the lightweight LSU hot cache for load-dependent branches." "启用用于 load 依赖分支的轻量 LSU L0 Cache。" \
        "Enable the lightweight LSU L0 Cache for load-dependent branches." "启用用于 load 依赖分支的轻量 LSU L0 Cache。" \
        "Direct-mapped hot-cache entry count. RTL caps values above 64." "直接映射 LSU L0 Cache 的条目数。" \
        "Direct-mapped hot-cache entry count. RTL caps values above 128." "直接映射 LSU L0 Cache 的条目数。" \
        "Direct-mapped LSU L0 Cache entry count. RTL caps values above 64." "直接映射 LSU L0 Cache 的条目数。" \
        "Direct-mapped LSU L0 Cache entry count. RTL caps values above 128." "直接映射 LSU L0 Cache 的条目数。"] $content]
    if {$content ne $old_content} {
        set changed 1
    }

    set content [set_xml_value_by_id $content "PARAM_VALUE.ENABLE_MISALIGNED_DATA" 0 changed]
    set content [set_xml_value_by_id $content "MODELPARAM_VALUE.ENABLE_MISALIGNED_DATA" 0 changed]
    set content [set_xml_value_by_id $content "PARAM_VALUE.ENABLE_LSU_HOT_CACHE" 0 changed]
    set content [set_xml_value_by_id $content "MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE" 0 changed]

    set hot_cache_depth_dependency "([alkaid_xml_param_dep ENABLE_LSU_HOT_CACHE] = 1)"
    set content [alkaid_xml_set_named_block_enablement \
        $content parameter LSU_HOT_CACHE_DEPTH parameterInfo PARAM_ENABLEMENT \
        $hot_cache_depth_dependency false changed]

    if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
            $content match core_revision]} {
        if {$core_revision < $min_hot_cache_core_revision} {
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$min_hot_cache_core_revision</xilinx:coreRevision>" content
            set changed 1
        } elseif {$changed} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
            set changed 1
        }
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered LSU hot-cache IP parameters in $component_xml"
    }
}

proc ensure_alkaid_hot_cache_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0

    if {[string first "ipgui::add_param \$IPINST -name \"ENABLE_LSU_HOT_CACHE\"" $content] < 0} {
        set anchor "  set ENABLE_MISALIGNED_DATA \[ipgui::add_param \$IPINST -name \"ENABLE_MISALIGNED_DATA\" -parent \${feature_page} -widget comboBox\]\n  set_property tooltip {Enable or disable hardware handling for misaligned data loads and stores.} \${ENABLE_MISALIGNED_DATA}\n"
        set insert_text "  set ENABLE_LSU_HOT_CACHE \[ipgui::add_param \$IPINST -name \"ENABLE_LSU_HOT_CACHE\" -parent \${feature_page} -widget comboBox\]\n  set_property tooltip {启用用于 load 依赖分支的轻量 LSU L0 Cache。} \${ENABLE_LSU_HOT_CACHE}\n\n  set LSU_HOT_CACHE_DEPTH \[ipgui::add_param \$IPINST -name \"LSU_HOT_CACHE_DEPTH\" -parent \${feature_page}\]\n  set_property tooltip {直接映射 LSU L0 Cache 的条目数。} \${LSU_HOT_CACHE_DEPTH}\n"
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "LSU hot-cache XGUI widgets" $xgui_tcl]
        set changed 1
    }

    if {[string first "proc update_PARAM_VALUE.ENABLE_LSU_HOT_CACHE" $content] < 0} {
        set anchor "proc update_PARAM_VALUE.ENABLE_MISALIGNED_DATA { PARAM_VALUE.ENABLE_MISALIGNED_DATA } {}\nproc validate_PARAM_VALUE.ENABLE_MISALIGNED_DATA { PARAM_VALUE.ENABLE_MISALIGNED_DATA } {\n  return true\n}\n"
        set insert_text "\nproc update_PARAM_VALUE.ENABLE_LSU_HOT_CACHE { PARAM_VALUE.ENABLE_LSU_HOT_CACHE } {}\nproc validate_PARAM_VALUE.ENABLE_LSU_HOT_CACHE { PARAM_VALUE.ENABLE_LSU_HOT_CACHE } {\n  return true\n}\n\nproc update_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {}\nproc validate_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  return true\n}\n"
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "LSU hot-cache XGUI parameter procs" $xgui_tcl]
        set changed 1
    }

    set depth_enable_proc [string trimright [alkaid_lsu_xgui_param_enable_proc LSU_HOT_CACHE_DEPTH]]
    set param_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"
    if {[string first "proc update_PARAM_ENABLEMENT.LSU_HOT_CACHE_DEPTH " $content] < 0} {
        set content [insert_text_before_anchor $content $param_proc_anchor \
            "\n${depth_enable_proc}\n" "LSU hot-cache depth enablement proc" $xgui_tcl]
        set changed 1
    } else {
        set content [replace_tcl_proc $content "update_PARAM_ENABLEMENT.LSU_HOT_CACHE_DEPTH" \
            $depth_enable_proc changed]
    }

    set old_depth_validate "proc validate_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  set depth \[get_property value \${PARAM_VALUE.LSU_HOT_CACHE_DEPTH}\]\n  if {!\[string is integer -strict \$depth\]} {\n    return false\n  }\n  return \[expr {\$depth >= 1 && \$depth <= 64}\]\n}\n"
    set new_depth_validate "proc validate_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  return true\n}\n"
    if {[string first $old_depth_validate $content] >= 0} {
        set content [string map [list $old_depth_validate $new_depth_validate] $content]
        set changed 1
    }

    if {[string first "proc update_MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE" $content] < 0} {
        set anchor "proc update_MODELPARAM_VALUE.ENABLE_MISALIGNED_DATA { MODELPARAM_VALUE.ENABLE_MISALIGNED_DATA PARAM_VALUE.ENABLE_MISALIGNED_DATA } {\n  set_property value \[get_property value \${PARAM_VALUE.ENABLE_MISALIGNED_DATA}\] \${MODELPARAM_VALUE.ENABLE_MISALIGNED_DATA}\n}\n"
        set insert_text "\nproc update_MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE { MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE PARAM_VALUE.ENABLE_LSU_HOT_CACHE } {\n  set_property value \[get_property value \${PARAM_VALUE.ENABLE_LSU_HOT_CACHE}\] \${MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE}\n}\n\nproc update_MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH { MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  set_property value \[get_property value \${PARAM_VALUE.LSU_HOT_CACHE_DEPTH}\] \${MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH}\n}\n"
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "LSU hot-cache XGUI model parameter procs" $xgui_tcl]
        set changed 1
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered LSU hot-cache XGUI parameters in $xgui_tcl"
    }
}

proc alkaid_lsu_xgui_param_enable_proc {name} {
    if {$name eq "LSU_HOT_CACHE_DEPTH"} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.ENABLE_LSU_HOT_CACHE } {
  set hot_cache_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_LSU_HOT_CACHE}]]
  set_property enabled $hot_cache_on ${PARAM_ENABLEMENT.%s}
}
} $name $name $name]
    }

    return ""
}

proc alkaid_axi_cache_parameter_specs {} {
    return [list \
        [list ENABLE_NPU_AXI "External NPU AXI" "NPU AXI接口" \
            "启用原生64位NPU DMA和控制接口；需要RV64。DMA只路由DTCM且不提供缓存一致性。" 0 0 1 71 1] \
        [list AXI_PINGPONG_MASTER_STAGES "Crossbar Master FIFO" "Crossbar 主端 FIFO" \
            "在 M0/M1 进入 crossbar 仲裁前为完整 AXI4-Full 五通道设置 FIFO 深度：0 为直通，1/2 为一项/两项。" 0 0 2 47 0] \
        [list AXI_PINGPONG_SLAVE_STAGES "Crossbar Slave FIFO" "Crossbar 从端 FIFO" \
            "在 crossbar 路由后的每个目标端为完整 AXI4-Full 五通道设置 FIFO 深度：0 为直通，1/2 为一项/两项。" 0 0 2 48 0] \
        [list ENABLE_ICACHE "ICache" "ICache" \
            "启用 IFU 取指路径上的可选只读 ICache" 0 0 1 51 1] \
        [list ICACHE_ENTRIES "ICache条目数" "ICache条目数" \
            "ICache 所有相联路合计的缓存行数，使用 2 到 2048 的二次幂" 64 2 2048 52 0] \
        [list ICACHE_WAYS "Instruction Cache Ways" "ICache相联路数" \
            "ICache 可选择一路直接相联或两路组相联，总缓存行数不随路数增加" 1 1 2 53 0] \
        [list ICACHE_OUTSTANDING_DEPTH "ICache Outstanding Depth" "ICache未完成读深度" \
            "ICache 未命中读 FIFO 深度，可设置为 1 到 4" 2 1 4 54 0] \
        [list ICACHE_PREFETCH "ICache Prefetch" "ICache相邻字预取" \
            "启用 ICache 相邻字预取，预取请求使用未命中读 FIFO" 1 0 1 55 1] \
        [list ENABLE_DCACHE "DCache" "DCache" \
            "启用 LSU 数据路径上的可选直写 DCache" 0 0 1 56 1] \
        [list DCACHE_ENTRIES "DCache条目数" "DCache条目数" \
            "DCache 所有相联路合计的缓存行数，使用 2 到 8192 的二次幂" 64 2 8192 57 0] \
        [list DCACHE_WAYS "Data Cache Ways" "DCache相联路数" \
            "DCache 可选择一路直接相联或两路组相联，总缓存行数不随路数增加" 2 1 2 58 0] \
        [list DCACHE_OUTSTANDING_DEPTH "DCache Outstanding Depth" "DCache未完成读深度" \
            "DCache 未命中读 FIFO 深度，可设置为 1 到 4" 2 1 4 59 0]]
}

proc alkaid_axi_pingpong_parameter_specs {} {
    set pingpong_specs [list]
    foreach spec [alkaid_axi_cache_parameter_specs] {
        lassign $spec name
        if {$name in {AXI_PINGPONG_MASTER_STAGES AXI_PINGPONG_SLAVE_STAGES}} {
            lappend pingpong_specs $spec
        }
    }
    return $pingpong_specs
}

proc alkaid_axi_cache_xgui_parameter_specs {} {
    set gui_specs [list]
    foreach spec [alkaid_axi_cache_parameter_specs] {
        lassign $spec name
        if {$name in {AXI_PINGPONG_MASTER_STAGES AXI_PINGPONG_SLAVE_STAGES}} {
            continue
        }
        lappend gui_specs $spec
    }
    return $gui_specs
}

proc alkaid_axi_cache_geometry_param_names {} {
    return [list ICACHE_ENTRIES ICACHE_WAYS ICACHE_OUTSTANDING_DEPTH ICACHE_PREFETCH \
                 DCACHE_ENTRIES DCACHE_WAYS DCACHE_OUTSTANDING_DEPTH]
}

proc alkaid_axi_cache_geometry_enable_parameter {name} {
    if {$name in {ICACHE_ENTRIES ICACHE_WAYS ICACHE_OUTSTANDING_DEPTH ICACHE_PREFETCH}} {
        return ENABLE_ICACHE
    }
    return ENABLE_DCACHE
}

# P6 packaging exposed BUS_PIPE_STAGES even though the current P3/P4/P5
# alkaid_soc_top no longer has a matching RTL parameter. Preserve the restored
# Icache controls, but remove this one stale field before wrapper generation.
proc migrate_retired_p6_cache_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    foreach name {BUS_PIPE_STAGES} {
        set content [remove_xml_named_block $content modelParameter $name changed]
        set content [remove_xml_named_block $content parameter $name changed]
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Migrated retired P6 bus parameter out of $component_xml"
    }
}

proc migrate_retired_p6_cache_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    foreach name {BUS_PIPE_STAGES} {
        set content [remove_tcl_proc $content "update_PARAM_VALUE.$name" changed]
        set content [remove_tcl_proc $content "validate_PARAM_VALUE.$name" changed]
        set content [remove_tcl_proc $content "update_MODELPARAM_VALUE.$name" changed]
        set content [remove_tcl_proc $content "update_PARAM_ENABLEMENT.$name" changed]
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Migrated retired P6 bus XGUI parameter out of $xgui_tcl"
    }
}

# The first revision of these controls incorrectly made them aliases for the
# M0/M1 ping-pong stage counts. They are not independent RTL buffers, so remove
# their stale IP-XACT and XGUI representations before regenerating an IP.
proc remove_retired_axi_data_buffer_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    foreach name {ENABLE_IFU_INST_DATA_BUFFER ENABLE_LSU_DATA_BUFFER} {
        set content [remove_xml_named_block $content modelParameter $name changed]
        set content [remove_xml_named_block $content parameter $name changed]
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed retired AXI data-buffer alias parameters from $component_xml"
    }
}

proc remove_retired_axi_data_buffer_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    foreach name {ENABLE_IFU_INST_DATA_BUFFER ENABLE_LSU_DATA_BUFFER} {
        foreach proc_name [list \
                "update_PARAM_VALUE.$name" \
                "validate_PARAM_VALUE.$name" \
                "update_GUI_for_PARAM_VALUE.$name" \
                "update_gui_for_PARAM_VALUE.$name" \
                "update_PARAM_ENABLEMENT.$name" \
                "update_MODELPARAM_VALUE.$name"] {
            set content [remove_tcl_proc $content $proc_name changed]
        }
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed retired AXI data-buffer alias XGUI callbacks from $xgui_tcl"
    }
}

# The original per-master and fall-through policies have been replaced by the
# two complete crossbar-boundary FIFOs.  Remove stale IP-XACT metadata before
# adding the replacement parameters, so a regenerated GUI cannot expose both.
proc remove_retired_axi_pingpong_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    foreach name {M0_AXI_PINGPONG_STAGES M1_AXI_PINGPONG_STAGES M0_AXI_PINGPONG_FALL_THROUGH M1_AXI_PINGPONG_FALL_THROUGH} {
        set content [remove_xml_named_block $content modelParameter $name changed]
        set content [remove_xml_named_block $content parameter $name changed]
    }

    if {$changed} {
        # Make the metadata-only migration visible to Vivado's IP catalog.
        if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
                $content match core_revision]} {
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>[expr {$core_revision + 1}]</xilinx:coreRevision>" content
        }
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed retired AXI ping-pong IP parameters from $component_xml"
    }
}

proc remove_retired_axi_pingpong_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    foreach name {M0_AXI_PINGPONG_STAGES M1_AXI_PINGPONG_STAGES M0_AXI_PINGPONG_FALL_THROUGH M1_AXI_PINGPONG_FALL_THROUGH} {
        foreach proc_name [list \
                "update_PARAM_VALUE.$name" \
                "validate_PARAM_VALUE.$name" \
                "update_GUI_for_PARAM_VALUE.$name" \
                "update_gui_for_PARAM_VALUE.$name" \
                "update_PARAM_ENABLEMENT.$name" \
                "update_MODELPARAM_VALUE.$name"] {
            set content [remove_tcl_proc $content $proc_name changed]
        }
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed retired AXI ping-pong XGUI callbacks from $xgui_tcl"
    }
}

proc ensure_alkaid_axi_cache_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_axi_cache_core_revision 100
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"

    # Normalize labels in existing packaged IPs as well as newly inserted
    # parameters. The GUI reads these IP-XACT display names directly.
    set old_content $content
    set content [string map [list \
        "<spirit:displayName>M0 AXI乒乓缓冲级数</spirit:displayName>" "<spirit:displayName>IFU乒乓缓存</spirit:displayName>" \
        "<spirit:displayName>M1 AXI乒乓缓冲级数</spirit:displayName>" "<spirit:displayName>LSU乒乓缓存</spirit:displayName>" \
        "<spirit:displayName>M0 AXI Pingpong Stages</spirit:displayName>" "<spirit:displayName>IFU乒乓缓存</spirit:displayName>" \
        "<spirit:displayName>M1 AXI Pingpong Stages</spirit:displayName>" "<spirit:displayName>LSU乒乓缓存</spirit:displayName>" \
        "<spirit:displayName>M0 AXI Ping-Pong Stages</spirit:displayName>" "<spirit:displayName>IFU乒乓缓存</spirit:displayName>" \
        "<spirit:displayName>M1 AXI Ping-Pong Stages</spirit:displayName>" "<spirit:displayName>LSU乒乓缓存</spirit:displayName>" \
        "<spirit:displayName>启用AXI M0指令缓存</spirit:displayName>" "<spirit:displayName>ICache</spirit:displayName>" \
        "<spirit:displayName>指令缓存条目数</spirit:displayName>" "<spirit:displayName>ICache条目数</spirit:displayName>" \
        "<spirit:displayName>Instruction Cache Entries</spirit:displayName>" "<spirit:displayName>ICache条目数</spirit:displayName>" \
        "<spirit:displayName>Instruction Cache</spirit:displayName>" "<spirit:displayName>ICache</spirit:displayName>" \
        "<spirit:displayName>Enable AXI M0 Instruction Cache</spirit:displayName>" "<spirit:displayName>ICache</spirit:displayName>" \
        "<spirit:displayName>Enable Instruction Cache</spirit:displayName>" "<spirit:displayName>ICache</spirit:displayName>" \
        "<spirit:displayName>启用AXI M1数据缓存</spirit:displayName>" "<spirit:displayName>DCache</spirit:displayName>" \
        "<spirit:displayName>启用数据缓存</spirit:displayName>" "<spirit:displayName>DCache</spirit:displayName>" \
        "<spirit:displayName>数据缓存条目数</spirit:displayName>" "<spirit:displayName>DCache条目数</spirit:displayName>" \
        "<spirit:displayName>Data Cache Entries</spirit:displayName>" "<spirit:displayName>DCache条目数</spirit:displayName>" \
        "<spirit:displayName>Data Cache</spirit:displayName>" "<spirit:displayName>DCache</spirit:displayName>" \
        "<spirit:displayName>Enable AXI M1 Data Cache</spirit:displayName>" "<spirit:displayName>DCache</spirit:displayName>" \
        "<spirit:displayName>Enable Data Cache</spirit:displayName>" "<spirit:displayName>DCache</spirit:displayName>" \
        "Number of optional two-entry pingpong stages between AXI M0 and the interconnect. Set zero for a direct connection." "IFU 与 AXI 互连之间的双项乒乓缓存级数：0 为直通，1 为一级，2 为两级。" \
        "Number of two-entry ping-pong stages between AXI M0 and the interconnect: 0 for direct, 1 for one stage, or 2 for two stages." "IFU 与 AXI 互连之间的双项乒乓缓存级数：0 为直通，1 为一级，2 为两级。" \
        "Number of optional two-entry pingpong stages between AXI M1 and the interconnect. Set zero for a direct connection." "LSU 与 AXI 互连之间的双项乒乓缓存级数：0 为直通，1 为一级，2 为两级。" \
        "Number of two-entry ping-pong stages between AXI M1 and the interconnect: 0 for direct, 1 for one stage, or 2 for two stages." "LSU 与 AXI 互连之间的双项乒乓缓存级数：0 为直通，1 为一级，2 为两级。" \
        "Enable the optional read-only instruction cache on the AXI M0 fetch path." "启用 IFU 取指路径上的可选只读 ICache。" \
        "Direct-mapped AXI M0 read-only instruction-cache entry count; use a power of two from 2 through 1024." "直接映射 ICache 的条目数；使用 2 到 1024 的二次幂。" \
        "Enable the optional write-through data cache on the AXI M1 data path." "启用 LSU 数据路径上的可选直写 DCache。" \
        "Direct-mapped AXI M1 data-cache entry count; use a power of two from 2 through 1024." "直接映射 DCache 的条目数；使用 2 到 1024 的二次幂。"] $content]
    if {$content ne $old_content} {
        set changed 1
    }

    foreach spec [alkaid_axi_cache_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool

        if {[string first "MODELPARAM_VALUE.$name" $content] < 0} {
            set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>$name</spirit:name>\n        <spirit:displayName>$model_display</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.$name\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.$name&apos;))\" spirit:order=\"$order\" spirit:minimum=\"$minimum\" spirit:maximum=\"$maximum\" spirit:rangeType=\"long\">$default_value</spirit:value>\n      </spirit:modelParameter>\n"
            set content [insert_text_before_anchor $content $model_anchor $model_param \
                "$name model parameter" $component_xml]
            set changed 1
        }

        if {[string first "spirit:id=\"PARAM_VALUE.$name\"" $content] < 0} {
            if {$is_bool} {
                set value_attrs "spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.$name\" spirit:choiceRef=\"choice_pairs_alkaid_onoff\" spirit:order=\"$order\""
            } else {
                set value_attrs "spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.$name\" spirit:order=\"$order\" spirit:minimum=\"$minimum\" spirit:maximum=\"$maximum\" spirit:rangeType=\"long\""
            }
            set user_param "    <spirit:parameter>\n      <spirit:name>$name</spirit:name>\n      <spirit:displayName>$user_display</spirit:displayName>\n      <spirit:description>$description</spirit:description>\n      <spirit:value $value_attrs>$default_value</spirit:value>\n    </spirit:parameter>\n"
            set content [insert_text_before_anchor $content $user_anchor $user_param \
                "$name user parameter" $component_xml]
            set changed 1
        }

        set content [set_xml_value_by_id $content "PARAM_VALUE.$name" $default_value changed]
        set content [set_xml_value_by_id $content "MODELPARAM_VALUE.$name" $default_value changed]
        set content [set_xml_range_by_id $content "PARAM_VALUE.$name" $minimum $maximum changed]
        set content [set_xml_range_by_id $content "MODELPARAM_VALUE.$name" $minimum $maximum changed]
    }

    set old_content $content
    set content [string map [list \
        "Enable the local direct-mapped data cache. The six-stage profile enables it by default." \
        "启用 LSU 数据路径上的可选直写 DCache。" \
        "Direct-mapped data-cache entry count; use a power of two from 1 through 128." \
        "直接映射 DCache 的条目数；使用 2 到 1024 的二次幂。"] $content]
    if {$content ne $old_content} {
        set changed 1
    }

    foreach name [alkaid_axi_cache_geometry_param_names] {
        set enable_parameter [alkaid_axi_cache_geometry_enable_parameter $name]
        set dependency "([alkaid_xml_param_dep $enable_parameter] = 1)"
        set content [alkaid_xml_set_named_block_enablement \
            $content parameter $name parameterInfo PARAM_ENABLEMENT $dependency false changed]
    }

    if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
            $content match core_revision]} {
        if {$core_revision < $min_axi_cache_core_revision} {
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$min_axi_cache_core_revision</xilinx:coreRevision>" content
            set changed 1
        } elseif {$changed} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
            set changed 1
        }
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered AXI pingpong and cache IP parameters in $component_xml"
    }
}

proc alkaid_axi_cache_xgui_update_param_proc {name} {
    return [format {proc update_PARAM_VALUE.%s { PARAM_VALUE.%s } {}
} $name $name]
}

proc alkaid_axi_cache_xgui_validate_param_proc {name} {
    # Keep XGUI validation side-effect free. Vivado invokes these callbacks
    # during IP restoration before all dependent parameters are materialized;
    # the batch-flow validation in configure_alkaid_feature_parameters remains
    # the authoritative range check.
    return [format {proc validate_PARAM_VALUE.%s { PARAM_VALUE.%s } {
  return true
}
} $name $name]
}

proc alkaid_axi_cache_xgui_model_param_proc {name} {
    return [format {proc update_MODELPARAM_VALUE.%s { MODELPARAM_VALUE.%s PARAM_VALUE.%s } {
  set_property value [get_property value ${PARAM_VALUE.%s}] ${MODELPARAM_VALUE.%s}
}
} $name $name $name $name $name]
}

proc alkaid_axi_cache_xgui_param_enable_proc {name} {
    set enable_parameter [alkaid_axi_cache_geometry_enable_parameter $name]
    return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.%s } {
  set cache_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.%s}]]
  set_property enabled $cache_on ${PARAM_ENABLEMENT.%s}
}
} $name $name $enable_parameter $enable_parameter $name]
}

proc ensure_alkaid_axi_cache_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set param_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"

    foreach spec [alkaid_axi_cache_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set update_proc [string trimright [alkaid_axi_cache_xgui_update_param_proc $name]]
        set validate_proc [string trimright [alkaid_axi_cache_xgui_validate_param_proc $name]]

        if {[string first "proc update_PARAM_VALUE.$name " $content] < 0} {
            set content [insert_text_before_anchor $content $param_proc_anchor \
                "\n${update_proc}\n${validate_proc}\n" "$name XGUI parameter procs" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_PARAM_VALUE.$name" $update_proc changed]
            if {[string first "proc validate_PARAM_VALUE.$name " $content] < 0} {
                set content [insert_text_before_anchor $content $param_proc_anchor \
                    "\n${validate_proc}\n" "$name XGUI validation proc" $xgui_tcl]
                set changed 1
            } else {
                set content [replace_tcl_proc $content "validate_PARAM_VALUE.$name" $validate_proc changed]
            }
        }

        set model_proc [string trimright [alkaid_axi_cache_xgui_model_param_proc $name]]
        if {[string first "proc update_MODELPARAM_VALUE.$name " $content] < 0} {
            set content [insert_text_before_anchor $content $param_proc_anchor \
                "\n${model_proc}\n" "$name XGUI model parameter proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_MODELPARAM_VALUE.$name" $model_proc changed]
        }
    }

    foreach name [alkaid_axi_cache_geometry_param_names] {
        set enable_proc [string trimright [alkaid_axi_cache_xgui_param_enable_proc $name]]
        if {[string first "proc update_PARAM_ENABLEMENT.$name " $content] < 0} {
            set content [insert_text_before_anchor $content $param_proc_anchor \
                "\n${enable_proc}\n" "$name XGUI parameter enablement proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_PARAM_ENABLEMENT.$name" $enable_proc changed]
        }
    }

    # Normalize the generated proc boundaries on the first update too.  The
    # insertions above intentionally use a leading newline before a stable
    # anchor; replacing each body once avoids accumulating separator lines on
    # subsequent metadata refreshes.
    foreach spec [alkaid_axi_cache_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set update_proc [string trimright [alkaid_axi_cache_xgui_update_param_proc $name]]
        set validate_proc [string trimright [alkaid_axi_cache_xgui_validate_param_proc $name]]
        set model_proc [string trimright [alkaid_axi_cache_xgui_model_param_proc $name]]
        set content [replace_tcl_proc $content "update_PARAM_VALUE.$name" $update_proc changed]
        set content [replace_tcl_proc $content "validate_PARAM_VALUE.$name" $validate_proc changed]
        set content [replace_tcl_proc $content "update_MODELPARAM_VALUE.$name" $model_proc changed]
    }
    foreach name [alkaid_axi_cache_geometry_param_names] {
        set enable_proc [string trimright [alkaid_axi_cache_xgui_param_enable_proc $name]]
        set content [replace_tcl_proc $content "update_PARAM_ENABLEMENT.$name" $enable_proc changed]
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered AXI pingpong and cache XGUI parameters in $xgui_tcl"
    }
}

proc alkaid_mem_init_parameter_specs {} {
    return [list \
        [list INIT_ITCM "Enable ITCM Init" "初始化ITCM" \
            "Initialize ITCM contents from the configured memory file." 0 22 1] \
        [list ITCM_INIT_FILE "ITCM Init File" "ITCM初始化文件" \
            "ITCM memory initialization file used when INIT_ITCM is enabled." main_itcm.mem 23 0] \
        [list INIT_DTCM "Enable DTCM Init" "初始化DTCM" \
            "Initialize DTCM contents from the configured memory file." 0 24 1] \
        [list DTCM_INIT_FILE "DTCM Init File" "DTCM初始化文件" \
            "DTCM memory initialization file used when INIT_DTCM is enabled." main_dtcm.mem 25 0] \
        [list DTCM_REGISTER_RDATA "DTCM Read Data Register" "DTCM读数据寄存器" \
            "控制DTCM读数据是否增加一级寄存器。" 0 26 1]]
}

proc alkaid_mem_init_param_enable_dependency {name} {
    if {$name eq "ITCM_INIT_FILE"} {
        return "([alkaid_xml_param_dep INIT_ITCM] = 1)"
    }
    if {$name eq "DTCM_INIT_FILE"} {
        return "([alkaid_xml_param_dep INIT_DTCM] = 1)"
    }

    return ""
}

proc alkaid_mem_init_xgui_param_enable_proc {name} {
    if {$name eq "ITCM_INIT_FILE"} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.INIT_ITCM } {
  set init_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.INIT_ITCM}]]
  set_property enabled $init_on ${PARAM_ENABLEMENT.%s}
}
} $name $name $name]
    }
    if {$name eq "DTCM_INIT_FILE"} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.INIT_DTCM } {
  set init_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.INIT_DTCM}]]
  set_property enabled $init_on ${PARAM_ENABLEMENT.%s}
}
} $name $name $name]
    }

    return ""
}

proc alkaid_synth_strategy_default {} {
    return "AreaOptimized_high"
}

proc alkaid_synth_run_strategy_from_directive {directive} {
    set lower [string tolower $directive]
    if {[string match "areaoptimized*" $lower]} {
        return "Flow_AreaOptimized_high"
    }

    # A synthesis directive is not necessarily a project strategy.  Avoid
    # generating unsupported Flow_<directive> names; callers may still set
    # VIVADO_SYN_STRATEGY explicitly when they need a named strategy.
    return ""
}

proc alkaid_synth_control_set_threshold_from_directive {directive} {
    set lower [string tolower $directive]
    if {[string match "areaoptimized*" $lower]} {
        return 1
    }
    return ""
}

proc ensure_alkaid_build_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_build_core_revision 98

    set content [remove_xml_named_block $content choice \
        choice_list_alkaid_synth_strategy changed]
    set content [remove_xml_named_block $content parameter \
        SYNTH_STRATEGY changed]

    if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
            $content match core_revision]} {
        if {$core_revision < $min_build_core_revision} {
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$min_build_core_revision</xilinx:coreRevision>" content
            set changed 1
        } elseif {$changed} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
            set changed 1
        }
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed build-tool-only IP parameters from $component_xml"
    }
}

proc ensure_alkaid_build_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set content [remove_tcl_proc $content "update_PARAM_VALUE.SYNTH_STRATEGY" changed]
    set content [remove_tcl_proc $content "validate_PARAM_VALUE.SYNTH_STRATEGY" changed]

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Removed build-tool-only XGUI parameters from $xgui_tcl"
    }
}

proc alkaid_perip_parameter_specs {} {
    return [list \
        [list ENABLE_PERIP_TIMER "Enable Timer Peripheral" "启用Timer外设" \
            "Instantiate the APB advanced timer. PWM pins are multiplexed through GPIO0 IOF; keep GPIO0 enabled to drive PWM pins externally." 0 39] \
        [list ENABLE_PERIP_SPI "Enable SPI Peripheral" "启用SPI外设" \
            "Instantiate the APB SPI master. Its pins are multiplexed through GPIO0 IOF and require GPIO0 external pins." 0 40] \
        [list ENABLE_PERIP_I2C0 "Enable I2C0 Peripheral" "启用I2C0外设" \
            "Instantiate APB I2C0. Its pins are multiplexed through GPIO0 IOF and require GPIO0 external pins." 0 41] \
        [list ENABLE_PERIP_I2C1 "Enable I2C1 Peripheral" "启用I2C1外设" \
            "Instantiate APB I2C1. Its pins are multiplexed through GPIO0 IOF and require GPIO0 external pins." 0 42] \
        [list ENABLE_PERIP_UART0 "Enable UART0 Peripheral" "启用UART0外设" \
            "Instantiate APB UART0 and expose the dedicated UART0 external port." 1 43] \
        [list ENABLE_PERIP_UART1 "Enable UART1 Peripheral" "启用UART1外设" \
            "Instantiate APB UART1. Its pins are multiplexed through GPIO0 IOF and require GPIO0 external pins." 0 44] \
        [list ENABLE_PERIP_GPIO0 "Enable GPIO0 Peripheral" "启用GPIO0外设" \
            "Instantiate APB GPIO0 and expose the GPIO0 external port." 1 45] \
        [list ENABLE_PERIP_GPIO1 "Enable GPIO1 Peripheral" "启用GPIO1外设" \
            "Instantiate APB GPIO1 and expose the GPIO1 external port." 0 46]]
}

proc alkaid_perip_port_enablement_specs {} {
    return [list \
        [list uart0_rxd_i ENABLE_PERIP_UART0] \
        [list uart0_txd_o ENABLE_PERIP_UART0] \
        [list gpio0_in_i ENABLE_PERIP_GPIO0] \
        [list gpio0_out_o ENABLE_PERIP_GPIO0] \
        [list gpio0_dir_o ENABLE_PERIP_GPIO0] \
        [list gpio1_in_i ENABLE_PERIP_GPIO1] \
        [list gpio1_out_o ENABLE_PERIP_GPIO1] \
        [list gpio1_dir_o ENABLE_PERIP_GPIO1] \
        [list low_speed_clk_i ENABLE_PERIP_TIMER]]
}

proc alkaid_perip_bus_enablement_specs {} {
    return [list \
        [list UART ENABLE_PERIP_UART0] \
        [list GPIO0 ENABLE_PERIP_GPIO0] \
        [list GPIO1 ENABLE_PERIP_GPIO1]]
}

proc alkaid_perip_gpio0_dependent_params {} {
    return [list \
        ENABLE_PERIP_TIMER \
        ENABLE_PERIP_SPI \
        ENABLE_PERIP_I2C0 \
        ENABLE_PERIP_I2C1 \
        ENABLE_PERIP_UART1]
}

proc alkaid_perip_enablement_default {feature} {
    if {$feature in {ENABLE_PERIP_UART0 ENABLE_PERIP_GPIO0}} {
        return true
    }
    return false
}

proc alkaid_xml_set_named_block_enablement {content tag name info_tag id_prefix dependency default_enabled changed_var} {
    upvar $changed_var changed

    set out_lines [list]
    set block_lines [list]
    set in_block 0
    set found 0
    set start_tag "<spirit:${tag}>"
    set end_tag "</spirit:${tag}>"

    foreach line [split $content "\n"] {
        if {!$in_block && [string first $start_tag $line] >= 0} {
            set in_block 1
            set block_lines [list $line]
            continue
        }

        if {$in_block} {
            lappend block_lines $line
            if {[string first $end_tag $line] >= 0} {
                set block_text [join $block_lines "\n"]
                if {[string first "<spirit:name>${name}</spirit:name>" $block_text] >= 0} {
                    set found 1
                    set clean_lines [list]
                    set vendor_lines [list]
                    set in_vendor 0

                    foreach block_line $block_lines {
                        if {!$in_vendor && [string first "<spirit:vendorExtensions>" $block_line] >= 0} {
                            set in_vendor 1
                            set vendor_lines [list $block_line]
                            continue
                        }

                        if {$in_vendor} {
                            lappend vendor_lines $block_line
                            if {[string first "</spirit:vendorExtensions>" $block_line] >= 0} {
                                set vendor_text [join $vendor_lines "\n"]
                                if {[string first "<xilinx:${info_tag}>" $vendor_text] < 0} {
                                    foreach vendor_line $vendor_lines {
                                        lappend clean_lines $vendor_line
                                    }
                                }
                                set in_vendor 0
                                set vendor_lines [list]
                            }
                            continue
                        }

                        if {[string first $end_tag $block_line] >= 0} {
                            lappend clean_lines "      <spirit:vendorExtensions>"
                            lappend clean_lines "        <xilinx:${info_tag}>"
                            lappend clean_lines "          <xilinx:enablement>"
                            lappend clean_lines "            <xilinx:isEnabled xilinx:resolve=\"dependent\" xilinx:id=\"${id_prefix}.${name}\" xilinx:dependency=\"${dependency}\">${default_enabled}</xilinx:isEnabled>"
                            lappend clean_lines "          </xilinx:enablement>"
                            lappend clean_lines "        </xilinx:${info_tag}>"
                            lappend clean_lines "      </spirit:vendorExtensions>"
                        }
                        lappend clean_lines $block_line
                    }

                    set new_block_text [join $clean_lines "\n"]
                    if {$new_block_text ne $block_text} {
                        set changed 1
                    }
                    foreach clean_line $clean_lines {
                        lappend out_lines $clean_line
                    }
                } else {
                    foreach block_line $block_lines {
                        lappend out_lines $block_line
                    }
                }
                set in_block 0
                set block_lines [list]
            }
            continue
        }

        lappend out_lines $line
    }

    if {$in_block} {
        foreach block_line $block_lines {
            lappend out_lines $block_line
        }
    }

    if {!$found} {
        puts "WARNING: ${tag} $name not found while adding enablement"
    }

    return [join $out_lines "\n"]
}

proc alkaid_xml_remove_named_block_info {content tag name info_tag changed_var} {
    upvar $changed_var changed

    set out_lines [list]
    set block_lines [list]
    set in_block 0
    set found 0
    set start_tag "<spirit:${tag}>"
    set end_tag "</spirit:${tag}>"

    foreach line [split $content "\n"] {
        if {!$in_block && [string first $start_tag $line] >= 0} {
            set in_block 1
            set block_lines [list $line]
            continue
        }

        if {$in_block} {
            lappend block_lines $line
            if {[string first $end_tag $line] >= 0} {
                set block_text [join $block_lines "\n"]
                if {[string first "<spirit:name>${name}</spirit:name>" $block_text] >= 0} {
                    set found 1
                    set clean_lines [list]
                    set vendor_lines [list]
                    set in_vendor 0

                    foreach block_line $block_lines {
                        if {!$in_vendor && [string first "<spirit:vendorExtensions>" $block_line] >= 0} {
                            set in_vendor 1
                            set vendor_lines [list $block_line]
                            continue
                        }

                        if {$in_vendor} {
                            lappend vendor_lines $block_line
                            if {[string first "</spirit:vendorExtensions>" $block_line] >= 0} {
                                set vendor_text [join $vendor_lines "\n"]
                                if {[string first "<xilinx:${info_tag}>" $vendor_text] < 0} {
                                    foreach vendor_line $vendor_lines {
                                        lappend clean_lines $vendor_line
                                    }
                                } else {
                                    set changed 1
                                }
                                set in_vendor 0
                                set vendor_lines [list]
                            }
                            continue
                        }

                        lappend clean_lines $block_line
                    }

                    foreach clean_line $clean_lines {
                        lappend out_lines $clean_line
                    }
                } else {
                    foreach block_line $block_lines {
                        lappend out_lines $block_line
                    }
                }
                set in_block 0
                set block_lines [list]
            }
            continue
        }

        lappend out_lines $line
    }

    if {$in_block} {
        foreach block_line $block_lines {
            lappend out_lines $block_line
        }
    }

    if {!$found} {
        puts "WARNING: ${tag} $name not found while removing $info_tag"
    }

    return [join $out_lines "\n"]
}

proc alkaid_xml_modelparam_dep {name} {
    return "spirit:decode(id(&apos;MODELPARAM_VALUE.${name}&apos;))"
}

proc alkaid_xml_param_dep {name} {
    return "spirit:decode(id(&apos;PARAM_VALUE.${name}&apos;))"
}

proc alkaid_xml_set_value_dependency_by_id {content value_id dependency changed_var} {
    upvar $changed_var changed
    set out_lines [list]

    foreach line [split $content "\n"] {
        if {[string first "spirit:id=\"$value_id\"" $line] >= 0} {
            set old_line $line
            set indent ""
            regexp {^([[:space:]]*)} $line -> indent

            set order 0
            regexp {spirit:order="([^"]+)"} $line -> order

            set minimum 0
            regexp {spirit:minimum="([^"]+)"} $line -> minimum

            set maximum 1
            regexp {spirit:maximum="([^"]+)"} $line -> maximum

            set value 0
            regexp {>([^<]*)</spirit:value>} $line -> value

            set line "${indent}<spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"$value_id\" spirit:dependency=\"$dependency\" spirit:order=\"$order\" spirit:minimum=\"$minimum\" spirit:maximum=\"$maximum\" spirit:rangeType=\"long\">$value</spirit:value>"
            if {$line ne $old_line} {
                set changed 1
            }
        }
        lappend out_lines $line
    }

    return [join $out_lines "\n"]
}

proc ensure_alkaid_perip_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_perip_core_revision 96
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"

    foreach spec [alkaid_perip_parameter_specs] {
        lassign $spec name model_display user_display description default_value order

        if {[string first "MODELPARAM_VALUE.$name" $content] < 0} {
            set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>$name</spirit:name>\n        <spirit:displayName>$model_display</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.$name\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.$name&apos;))\" spirit:order=\"$order\" spirit:minimum=\"0\" spirit:maximum=\"1\" spirit:rangeType=\"long\">$default_value</spirit:value>\n      </spirit:modelParameter>\n"
            set content [insert_text_before_anchor $content $model_anchor $model_param \
                "$name model parameter" $component_xml]
            set changed 1
        }

        if {[string first "spirit:id=\"PARAM_VALUE.$name\"" $content] < 0} {
            set user_param "    <spirit:parameter>\n      <spirit:name>$name</spirit:name>\n      <spirit:displayName>$user_display</spirit:displayName>\n      <spirit:description>$description</spirit:description>\n      <spirit:value spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.$name\" spirit:choiceRef=\"choice_pairs_alkaid_onoff\" spirit:order=\"$order\">$default_value</spirit:value>\n    </spirit:parameter>\n"
            set content [insert_text_before_anchor $content $user_anchor $user_param \
                "$name user parameter" $component_xml]
            set changed 1
        }
    }

    foreach name [alkaid_perip_gpio0_dependent_params] {
        set model_dependency "(([alkaid_xml_param_dep $name] = 1) and ([alkaid_xml_param_dep ENABLE_PERIP_GPIO0] = 1))"
        set content [alkaid_xml_set_value_dependency_by_id \
            $content "MODELPARAM_VALUE.$name" $model_dependency changed]

        set param_dependency "([alkaid_xml_param_dep ENABLE_PERIP_GPIO0] = 1)"
        set content [alkaid_xml_set_named_block_enablement \
            $content parameter $name parameterInfo PARAM_ENABLEMENT $param_dependency true changed]
    }

    foreach spec [alkaid_perip_port_enablement_specs] {
        lassign $spec port feature
        set dependency "([alkaid_xml_modelparam_dep $feature] = 1)"
        set default_enabled [alkaid_perip_enablement_default $feature]
        set content [alkaid_xml_set_named_block_enablement \
            $content port $port portInfo PORT_ENABLEMENT $dependency $default_enabled changed]
    }

    foreach spec [alkaid_perip_bus_enablement_specs] {
        lassign $spec bus_if feature
        set dependency "([alkaid_xml_modelparam_dep $feature] = 1)"
        set default_enabled [alkaid_perip_enablement_default $feature]
        set content [alkaid_xml_set_named_block_enablement \
            $content busInterface $bus_if busInterfaceInfo BUSIF_ENABLEMENT $dependency $default_enabled changed]
    }

    if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
            $content match core_revision]} {
        if {$core_revision < $min_perip_core_revision} {
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$min_perip_core_revision</xilinx:coreRevision>" content
            set changed 1
        } elseif {$changed} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
            set changed 1
        }
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered peripheral IP parameters and dynamic external ports in $component_xml"
    }
}

proc ensure_alkaid_mem_init_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_mem_init_core_revision 77
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"

    foreach spec [alkaid_mem_init_parameter_specs] {
        lassign $spec name model_display user_display description default_value order is_bool

        if {[string first "MODELPARAM_VALUE.$name" $content] < 0} {
            if {$is_bool} {
                set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>$name</spirit:name>\n        <spirit:displayName>$model_display</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.$name\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.$name&apos;))\" spirit:order=\"$order\" spirit:minimum=\"0\" spirit:maximum=\"1\" spirit:rangeType=\"long\">$default_value</spirit:value>\n      </spirit:modelParameter>\n"
            } else {
                set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"string\">\n        <spirit:name>$name</spirit:name>\n        <spirit:displayName>$model_display</spirit:displayName>\n        <spirit:value spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.$name\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.$name&apos;))\" spirit:order=\"$order\">$default_value</spirit:value>\n      </spirit:modelParameter>\n"
            }
            set content [insert_text_before_anchor $content $model_anchor $model_param \
                "$name model parameter" $component_xml]
            set changed 1
        }

        if {[string first "spirit:id=\"PARAM_VALUE.$name\"" $content] < 0} {
            if {$is_bool} {
                set value_attrs "spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.$name\" spirit:choiceRef=\"choice_pairs_alkaid_onoff\" spirit:order=\"$order\""
            } else {
                set value_attrs "spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.$name\" spirit:order=\"$order\""
            }
            set user_param "    <spirit:parameter>\n      <spirit:name>$name</spirit:name>\n      <spirit:displayName>$user_display</spirit:displayName>\n      <spirit:description>$description</spirit:description>\n      <spirit:value $value_attrs>$default_value</spirit:value>\n    </spirit:parameter>\n"
            set content [insert_text_before_anchor $content $user_anchor $user_param \
                "$name user parameter" $component_xml]
            set changed 1
        }
    }

    foreach spec [alkaid_mem_init_parameter_specs] {
        lassign $spec name model_display user_display description default_value order is_bool
        set param_dependency [alkaid_mem_init_param_enable_dependency $name]
        if {$param_dependency ne ""} {
            set content [alkaid_xml_set_named_block_enablement \
                $content parameter $name parameterInfo PARAM_ENABLEMENT $param_dependency false changed]
        }
    }

    if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
            $content match core_revision]} {
        if {$core_revision < $min_mem_init_core_revision} {
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$min_mem_init_core_revision</xilinx:coreRevision>" content
            set changed 1
        } elseif {$changed} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
            set changed 1
        }
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered memory init IP parameters in $component_xml"
    }
}

proc ensure_alkaid_mem_init_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0

    if {[string first "proc update_PARAM_VALUE.INIT_ITCM" $content] < 0} {
        set anchor "proc update_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {}\nproc validate_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  return true\n}\n"
        set insert_text ""
        foreach spec [alkaid_mem_init_parameter_specs] {
            lassign $spec name model_display user_display description default_value order is_bool
            append insert_text "\nproc update_PARAM_VALUE.$name { PARAM_VALUE.$name } {}\nproc validate_PARAM_VALUE.$name { PARAM_VALUE.$name } {\n  return true\n}\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "memory init XGUI parameter procs" $xgui_tcl]
        set changed 1
    }

    set param_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"
    foreach name {ITCM_INIT_FILE DTCM_INIT_FILE} {
        set update_proc [string trimright [alkaid_mem_init_xgui_param_enable_proc $name]]
        if {[string first "proc update_PARAM_ENABLEMENT.$name " $content] < 0} {
            set content [insert_text_before_anchor $content $param_proc_anchor \
                "\n${update_proc}\n" "$name XGUI parameter enablement proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_PARAM_ENABLEMENT.$name" $update_proc changed]
        }
    }

    if {[string first "proc update_MODELPARAM_VALUE.INIT_ITCM" $content] < 0} {
        set anchor "proc update_MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH { MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  set_property value \[get_property value \${PARAM_VALUE.LSU_HOT_CACHE_DEPTH}\] \${MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH}\n}\n"
        set insert_text ""
        foreach spec [alkaid_mem_init_parameter_specs] {
            lassign $spec name model_display user_display description default_value order is_bool
            append insert_text "\nproc update_MODELPARAM_VALUE.$name { MODELPARAM_VALUE.$name PARAM_VALUE.$name } {\n  set_property value \[get_property value \${PARAM_VALUE.$name}\] \${MODELPARAM_VALUE.$name}\n}\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "memory init XGUI model parameter procs" $xgui_tcl]
        set changed 1
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered memory init XGUI parameters in $xgui_tcl"
    }
}

proc alkaid_perip_xgui_bool_proc {} {
    return {proc alkaid_xgui_bool_to_enable {value} {
  set lower [string tolower $value]
  if {$lower eq "1" || $lower eq "true" || $lower eq "yes" || $lower eq "on"} {
    return true
  }
  return false
}
}
}

proc alkaid_perip_xgui_update_param_proc {name} {
    return [format {proc update_PARAM_VALUE.%s { PARAM_VALUE.%s } {}
} $name $name]
}

proc alkaid_perip_xgui_model_param_proc {name} {
    if {$name in [alkaid_perip_gpio0_dependent_params]} {
        return [format {proc update_MODELPARAM_VALUE.%s { MODELPARAM_VALUE.%s PARAM_VALUE.%s PARAM_VALUE.ENABLE_PERIP_GPIO0 } {
  set local_enabled [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.%s}]]
  set gpio0_enabled [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_PERIP_GPIO0}]]
  set_property value [expr {$local_enabled && $gpio0_enabled ? 1 : 0}] ${MODELPARAM_VALUE.%s}
}
} $name $name $name $name $name]
    }

    return [format {proc update_MODELPARAM_VALUE.%s { MODELPARAM_VALUE.%s PARAM_VALUE.%s } {
  set_property value [get_property value ${PARAM_VALUE.%s}] ${MODELPARAM_VALUE.%s}
}
} $name $name $name $name $name]
}

proc alkaid_perip_xgui_param_enable_proc {name} {
    return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.ENABLE_PERIP_GPIO0 } {
  set enabled [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_PERIP_GPIO0}]]
  set_property enabled $enabled ${PARAM_ENABLEMENT.%s}
}
} $name $name $name]
}

proc alkaid_perip_xgui_port_enable_proc {port feature} {
    return [format {proc update_PORT_ENABLEMENT.%s { MODELPARAM_VALUE.%s PORT_ENABLEMENT.%s } {
  set enabled [alkaid_xgui_bool_to_enable [get_property value ${MODELPARAM_VALUE.%s}]]
  set_property value $enabled ${PORT_ENABLEMENT.%s}
}
} $port $feature $port $feature $port]
}

proc alkaid_perip_xgui_bus_enable_proc {bus_if feature} {
    return [format {proc update_BUSIF_ENABLEMENT.%s { MODELPARAM_VALUE.%s BUSIF_ENABLEMENT.%s } {
  set enabled [alkaid_xgui_bool_to_enable [get_property value ${MODELPARAM_VALUE.%s}]]
  set_property value $enabled ${BUSIF_ENABLEMENT.%s}
}
} $bus_if $feature $bus_if $feature $bus_if]
}

proc ensure_alkaid_perip_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set param_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"
    set bool_proc [alkaid_perip_xgui_bool_proc]
    if {[string first "proc alkaid_xgui_bool_to_enable" $content] < 0} {
        set content [insert_text_before_anchor $content $param_proc_anchor "\n$bool_proc\n" \
            "peripheral XGUI bool helper proc" $xgui_tcl]
        set changed 1
    } else {
        set content [replace_tcl_proc $content "alkaid_xgui_bool_to_enable" $bool_proc changed]
    }

    foreach spec [alkaid_perip_parameter_specs] {
        lassign $spec name model_display user_display description default_value order
        if {[string first "proc update_PARAM_VALUE.$name " $content] < 0} {
            set insert_text "\nproc update_PARAM_VALUE.$name { PARAM_VALUE.$name } {}\nproc validate_PARAM_VALUE.$name { PARAM_VALUE.$name } {\n  return true\n}\n"
            set content [insert_text_before_anchor $content $param_proc_anchor $insert_text \
                "$name XGUI parameter proc" $xgui_tcl]
            set changed 1
        }
        if {[string first "proc update_MODELPARAM_VALUE.$name " $content] < 0} {
            set insert_text "\nproc update_MODELPARAM_VALUE.$name { MODELPARAM_VALUE.$name PARAM_VALUE.$name } {\n  set_property value \[get_property value \${PARAM_VALUE.$name}\] \${MODELPARAM_VALUE.$name}\n}\n"
            set content [insert_text_before_anchor $content $param_proc_anchor $insert_text \
                "$name XGUI model parameter proc" $xgui_tcl]
            set changed 1
        }

        set update_proc [alkaid_perip_xgui_update_param_proc $name]
        set content [replace_tcl_proc $content "update_PARAM_VALUE.$name" $update_proc changed]

        set update_proc [alkaid_perip_xgui_model_param_proc $name]
        set content [replace_tcl_proc $content "update_MODELPARAM_VALUE.$name" $update_proc changed]
    }

    foreach name [alkaid_perip_gpio0_dependent_params] {
        set update_proc [alkaid_perip_xgui_param_enable_proc $name]
        if {[string first "proc update_PARAM_ENABLEMENT.$name " $content] < 0} {
            set content [insert_text_before_anchor $content $param_proc_anchor "\n$update_proc" \
                "$name XGUI parameter enablement proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_PARAM_ENABLEMENT.$name" $update_proc changed]
        }
    }

    foreach spec [alkaid_perip_port_enablement_specs] {
        lassign $spec port feature
        set update_proc [alkaid_perip_xgui_port_enable_proc $port $feature]
        if {[string first "proc update_PORT_ENABLEMENT.$port " $content] < 0} {
            set content [insert_text_before_anchor $content $param_proc_anchor "\n$update_proc" \
                "$port XGUI port enablement proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_PORT_ENABLEMENT.$port" $update_proc changed]
        }
    }

    foreach spec [alkaid_perip_bus_enablement_specs] {
        lassign $spec bus_if feature
        set update_proc [alkaid_perip_xgui_bus_enable_proc $bus_if $feature]
        if {[string first "proc update_BUSIF_ENABLEMENT.$bus_if " $content] < 0} {
            set content [insert_text_before_anchor $content $param_proc_anchor "\n$update_proc" \
                "$bus_if XGUI bus enablement proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_BUSIF_ENABLEMENT.$bus_if" $update_proc changed]
        }
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered peripheral XGUI parameters in $xgui_tcl"
    }
}

proc alkaid_bpu_parameter_specs {} {
    return [list \
        [list ENABLE_BPU_ENHANCED "Enable Enhanced Branch Prediction" "启用增强版分支预测" \
            "Enable the PC-indexed BTB plus GShare predictor. The query PC is the instruction PC, so compressed instructions remain compatible." 0 0 1 26 1] \
        [list ENABLE_BPU_TAGE "Enable TAGE Direction Predictor" "启用TAGE方向预测" \
            "Enable the optional TAGE direction predictor. This improves difficult branches but costs noticeably more LUTs." 0 0 1 27 1] \
        [list BPU_BTB_SETS "BTB Sets" "BTB组数" \
            "Enhanced predictor BTB set count. Larger values reduce aliases but add LUT/register pressure." 128 2 512 28 0] \
        [list BPU_GSHARE_ENTRIES "GShare Counter Entries" "GShare计数器表项数" \
            "Enhanced predictor GShare counter table entry count." 256 2 1024 29 0] \
        [list BPU_GHR_BITS "Global History Register Bits" "全局历史寄存器位数" \
            "Global history register width used by GShare. TAGE uses the explicit TAGE history length parameters." 2 1 32 30 0] \
        [list BPU_ENH_RAS_DEPTH "Return Stack Depth" "返回地址栈深度" \
            "Return-address stack depth used by the enhanced predictor." 2 0 16 31 0] \
        [list BPU_TAGE_TABLES "TAGE Tagged Table Count" "TAGE标记表数量" \
            "Number of tagged TAGE tables. Valid RTL range is 2 to 4; higher values cost more LUTs and timing margin." 4 2 4 32 0] \
        [list BPU_TAGE_ENTRIES "TAGE Entries Per Tagged Table" "TAGE每张标记表项数" \
            "Entry count per TAGE tagged table. RTL rounds non-power-of-two values up to the next power of two." 128 2 1024 33 0] \
        [list BPU_TAGE_TAG_WIDTH "TAGE Tag Bits" "TAGE标记位数" \
            "Tag bit width for each TAGE table entry." 7 1 16 34 0] \
        [list BPU_TAGE_HIST0 "TAGE History Length 0" "TAGE历史长度0" \
            "Shortest TAGE history length." 4 1 64 35 0] \
        [list BPU_TAGE_HIST1 "TAGE History Length 1" "TAGE历史长度1" \
            "Second TAGE history length." 8 1 64 36 0] \
        [list BPU_TAGE_HIST2 "TAGE History Length 2" "TAGE历史长度2" \
            "Third TAGE history length. Ignored when BPU_TAGE_TABLES is 2." 12 1 64 37 0] \
        [list BPU_TAGE_HIST3 "TAGE History Length 3" "TAGE历史长度3" \
            "Longest TAGE history length. Ignored when BPU_TAGE_TABLES is below 4." 16 1 64 38 0] \
        [list BPU_BHT_ENTRIES "BHT Entries" "BHT表项数" \
            "Agree BHT entry count. RTL rounds non-power-of-two values up to the next power of two." 32 2 1024 11 0] \
        [list ENABLE_BPU_LOOP_PRED "Enable Loop Predictor" "启用循环预测器" \
            "Enable the lightweight loop counter predictor. It is shared by the base and enhanced predictors." 1 0 1 12 1] \
        [list BPU_LOOP_ENTRIES "Loop Predictor Entries" "循环预测器表项数" \
            "Loop predictor entry count. Default is 8 without C and 4 with C." 8 2 64 13 0] \
        [list BPU_LOOP_TAG_WIDTH "Loop Predictor Tag Bits" "循环预测器Tag位数" \
            "Tag bit width used by each loop predictor entry." 10 1 24 14 0] \
        [list BPU_LOOP_COUNT_WIDTH "Loop Trip Counter Bits" "循环次数计数器位数" \
            "Bit width of the loop trip-count and current-iteration counters." 5 1 16 15 0] \
        [list ENABLE_BPU_CORR_PRED "Enable Two-Level History Predictor" "启用二级历史预测器" \
            "Enable the two-level history predictor that can override the base BHT/loop decision." 1 0 1 16 1] \
        [list BPU_CORR_HISTORY_ENTRIES "Two-Level Local History Entries" "二级历史本地历史表项数" \
            "Per-PC local-history table entry count for the two-level predictor." 32 2 256 17 0] \
        [list BPU_CORR_HISTORY_BITS "Two-Level Local History Bits" "二级历史寄存器位数" \
            "Per-entry local history width used to index the two-level predictor PHT." 2 1 16 18 0] \
        [list BPU_CORR_PHT_ENTRIES "Two-Level PHT Entries" "二级历史PHT表项数" \
            "Two-level predictor counter table entry count." 128 2 1024 19 0] \
        [list BPU_JALR_ENTRIES "JALR Target Cache Entries" "JALR目标缓存表项数" \
            "JALR target cache entry count. Default is 8 without C and 4 with C." 8 2 64 20 0] \
        [list BPU_RAS_DEPTH "Return Stack Depth" "返回地址栈深度" \
            "Return-address stack depth for call/return prediction." 2 1 16 21 0]]
}

proc alkaid_collapse_repeated_text {content text} {
    set doubled "$text $text"
    while {[string first $doubled $content] >= 0} {
        set content [string map [list $doubled $text] $content]
    }
    return $content
}

proc alkaid_bpu_parameter_visibility {name} {
    if {$name in [alkaid_bpu_tage_param_names]} {
        return "tage"
    }
    if {$name in [alkaid_bpu_enhanced_param_names]} {
        return "enhanced"
    }
    if {$name in [alkaid_bpu_loop_param_names]} {
        return "loop"
    }
    if {$name in [alkaid_bpu_corr_param_names]} {
        return "corr"
    }
    if {$name in [alkaid_bpu_base_param_names]} {
        return "base"
    }

    return "common"
}

proc alkaid_bpu_base_param_names {} {
    return [list \
        BPU_BHT_ENTRIES \
        ENABLE_BPU_CORR_PRED \
        BPU_JALR_ENTRIES \
        BPU_RAS_DEPTH]
}

proc alkaid_bpu_loop_param_names {} {
    return [list \
        BPU_LOOP_ENTRIES \
        BPU_LOOP_TAG_WIDTH \
        BPU_LOOP_COUNT_WIDTH]
}

proc alkaid_bpu_corr_param_names {} {
    return [list \
        BPU_CORR_HISTORY_ENTRIES \
        BPU_CORR_HISTORY_BITS \
        BPU_CORR_PHT_ENTRIES]
}

proc alkaid_bpu_enhanced_param_names {} {
    return [list \
        ENABLE_BPU_TAGE \
        BPU_BTB_SETS \
        BPU_GSHARE_ENTRIES \
        BPU_GHR_BITS \
        BPU_ENH_RAS_DEPTH]
}

proc alkaid_bpu_tage_param_names {} {
    return [list \
        BPU_TAGE_TABLES \
        BPU_TAGE_ENTRIES \
        BPU_TAGE_TAG_WIDTH \
        BPU_TAGE_HIST0 \
        BPU_TAGE_HIST1 \
        BPU_TAGE_HIST2 \
        BPU_TAGE_HIST3]
}

proc alkaid_bpu_param_enable_dependency {name} {
    if {$name in [alkaid_bpu_loop_param_names]} {
        return "([alkaid_xml_param_dep ENABLE_BPU_LOOP_PRED] = 1)"
    }
    if {$name in [alkaid_bpu_corr_param_names]} {
        return "(([alkaid_xml_param_dep ENABLE_BPU_ENHANCED] = 0) and ([alkaid_xml_param_dep ENABLE_BPU_CORR_PRED] = 1))"
    }
    if {$name in [alkaid_bpu_base_param_names]} {
        return "([alkaid_xml_param_dep ENABLE_BPU_ENHANCED] = 0)"
    }
    if {$name in [alkaid_bpu_tage_param_names]} {
        return "(([alkaid_xml_param_dep ENABLE_BPU_ENHANCED] = 1) and ([alkaid_xml_param_dep ENABLE_BPU_TAGE] = 1))"
    }
    if {$name in [alkaid_bpu_enhanced_param_names]} {
        return "([alkaid_xml_param_dep ENABLE_BPU_ENHANCED] = 1)"
    }

    return ""
}

proc alkaid_bpu_param_enablement_default {name} {
    set visibility [alkaid_bpu_parameter_visibility $name]
    if {$visibility in {enhanced tage}} {
        return false
    }

    return true
}

proc alkaid_bpu_xgui_update_param_proc {name} {
    return [format {proc update_PARAM_VALUE.%s { PARAM_VALUE.%s } {}
} $name $name]
}

proc alkaid_bpu_xgui_param_enable_proc {name} {
    if {$name in [alkaid_bpu_loop_param_names]} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.ENABLE_BPU_LOOP_PRED } {
  set loop_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_BPU_LOOP_PRED}]]
  alkaid_xgui_set_enabled ${PARAM_ENABLEMENT.%s} $loop_on
}
} $name $name $name]
    }

    if {$name in [alkaid_bpu_corr_param_names]} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.ENABLE_BPU_ENHANCED PARAM_VALUE.ENABLE_BPU_CORR_PRED } {
  set enhanced_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_BPU_ENHANCED}]]
  set corr_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_BPU_CORR_PRED}]]
  alkaid_xgui_set_enabled ${PARAM_ENABLEMENT.%s} [expr {!$enhanced_on && $corr_on}]
}
} $name $name $name]
    }

    if {$name in [alkaid_bpu_base_param_names]} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.ENABLE_BPU_ENHANCED } {
  set enhanced_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_BPU_ENHANCED}]]
  alkaid_xgui_set_enabled ${PARAM_ENABLEMENT.%s} [expr {!$enhanced_on}]
}
} $name $name $name]
    }

    if {$name in [alkaid_bpu_tage_param_names]} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.ENABLE_BPU_ENHANCED PARAM_VALUE.ENABLE_BPU_TAGE } {
  set enhanced_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_BPU_ENHANCED}]]
  set tage_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_BPU_TAGE}]]
  alkaid_xgui_set_enabled ${PARAM_ENABLEMENT.%s} [expr {$enhanced_on && $tage_on}]
}
} $name $name $name]
    }

    if {$name in [alkaid_bpu_enhanced_param_names]} {
        return [format {proc update_PARAM_ENABLEMENT.%s { PARAM_ENABLEMENT.%s PARAM_VALUE.ENABLE_BPU_ENHANCED } {
  set enhanced_on [alkaid_xgui_bool_to_enable [get_property value ${PARAM_VALUE.ENABLE_BPU_ENHANCED}]]
  alkaid_xgui_set_enabled ${PARAM_ENABLEMENT.%s} $enhanced_on
}
} $name $name $name]
    }

    return ""
}

proc alkaid_bpu_xgui_helper_proc_specs {} {
    return [list \
        [list alkaid_xgui_set_enabled {proc alkaid_xgui_set_enabled {param enabled} {
  if {$enabled} {
    set_property enabled true $param
  } else {
    set_property enabled false $param
  }
}}] \
        [list alkaid_set_bpu_guiparam_visible {proc alkaid_set_bpu_guiparam_visible {IPINST name visible} {
}}] \
        [list alkaid_set_bpu_group_visible {proc alkaid_set_bpu_group_visible {IPINST name visible} {
}}] \
        [list alkaid_update_bpu_enhanced_gui_visibility {proc alkaid_update_bpu_enhanced_gui_visibility {IPINST enhanced_param} {
}}] \
        [list alkaid_update_bpu_tage_gui_visibility {proc alkaid_update_bpu_tage_gui_visibility {IPINST enhanced_param tage_param} {
}}] \
        [list alkaid_update_bpu_loop_gui_visibility {proc alkaid_update_bpu_loop_gui_visibility {IPINST loop_param} {
}}] \
        [list alkaid_update_bpu_gui_visibility {proc alkaid_update_bpu_gui_visibility {IPINST enhanced_param tage_param} {
}}]]
}

proc alkaid_bpu_xgui_helper_procs {} {
    set chunks [list]
    foreach spec [alkaid_bpu_xgui_helper_proc_specs] {
        lappend chunks [lindex $spec 1]
    }
    return [join $chunks "\n\n"]
}

proc alkaid_bpu_xgui_update_gui_proc {name} {
    set visibility [alkaid_bpu_parameter_visibility $name]
    if {$name in {ENABLE_BPU_ENHANCED ENABLE_BPU_TAGE} ||
        $visibility in {base enhanced loop corr tage}} {
        return [format {proc update_gui_for_PARAM_VALUE.%s { IPINST PARAM_VALUE.%s } {}
} $name $name]
    }

    return ""
}

proc ensure_alkaid_bpu_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_bpu_core_revision 80
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"
    set bpu_metadata [list \
        "Enable BPU Correlation Predictor" "Enable Two-Level History Predictor" \
        "Enable BPU Two-Level History Predictor" "Enable Two-Level History Predictor" \
        "BPU Correlation History Entries" "Two-Level Local History Entries" \
        "BPU Two-Level Local History Entries" "Two-Level Local History Entries" \
        "BPU Correlation History Bits" "Two-Level Local History Bits" \
        "BPU Two-Level Local History Bits" "Two-Level Local History Bits" \
        "BPU Correlation PHT Entries" "Two-Level PHT Entries" \
        "BPU Two-Level PHT Entries" "Two-Level PHT Entries" \
        "Enable BPU TAGE Predictor" "Enable TAGE Direction Predictor" \
        "Enable BPU TAGE Direction Predictor" "Enable TAGE Direction Predictor" \
        "BPU BTB Sets" "BTB Sets" \
        "Enhanced BPU BTB Sets" "BTB Sets" \
        "BPU GShare Entries" "GShare Counter Entries" \
        "Enhanced BPU GShare Counter Entries" "GShare Counter Entries" \
        "BPU GHR Bits" "Global History Register Bits" \
        "Enhanced BPU Global History Register Bits" "Global History Register Bits" \
        "Enhanced BPU RAS Depth" "Return Stack Depth" \
        "Enhanced BPU Return Stack Depth" "Return Stack Depth" \
        "BPU TAGE Tables" "TAGE Tagged Table Count" \
        "BPU TAGE Tagged Table Count" "TAGE Tagged Table Count" \
        "BPU TAGE Entries Per Table" "TAGE Entries Per Tagged Table" \
        "BPU TAGE Entries Per Tagged Table" "TAGE Entries Per Tagged Table" \
        "BPU TAGE Entries" "TAGE Entries Per Tagged Table" \
        "BPU TAGE Tag Width" "TAGE Tag Bits" \
        "BPU TAGE Tag Bits" "TAGE Tag Bits" \
        "BPU TAGE History 0" "TAGE History Length 0" \
        "BPU TAGE History Length 0" "TAGE History Length 0" \
        "BPU TAGE History 1" "TAGE History Length 1" \
        "BPU TAGE History Length 1" "TAGE History Length 1" \
        "BPU TAGE History 2" "TAGE History Length 2" \
        "BPU TAGE History Length 2" "TAGE History Length 2" \
        "BPU TAGE History 3" "TAGE History Length 3" \
        "BPU TAGE History Length 3" "TAGE History Length 3" \
        "BPU BHT Entries" "BHT Entries" \
        "Base BPU BHT Entries" "BHT Entries" \
        "Enable BPU Loop Predictor" "Enable Loop Predictor" \
        "BPU Loop Entries" "Loop Predictor Entries" \
        "BPU Loop Predictor Entries" "Loop Predictor Entries" \
        "BPU Loop Tag Width" "Loop Predictor Tag Bits" \
        "BPU Loop Predictor Tag Bits" "Loop Predictor Tag Bits" \
        "BPU Loop Count Width" "Loop Trip Counter Bits" \
        "BPU Loop Trip Counter Bits" "Loop Trip Counter Bits" \
        "BPU History Table Entries" "Two-Level Local History Entries" \
        "BPU Two-Level Local History Entries" "Two-Level Local History Entries" \
        "BPU History Bits" "Two-Level Local History Bits" \
        "BPU Two-Level Local History Bits" "Two-Level Local History Bits" \
        "BPU History PHT Entries" "Two-Level PHT Entries" \
        "BPU Two-Level PHT Entries" "Two-Level PHT Entries" \
        "BPU JALR Entries" "JALR Target Cache Entries" \
        "BPU JALR Target Cache Entries" "JALR Target Cache Entries" \
        "BPU RAS Depth" "Return Stack Depth" \
        "BPU Return Stack Depth" "Return Stack Depth" \
        "启用BPU相关预测" "启用二级历史预测器" \
        "启用BPU二级历史预测" "启用二级历史预测器" \
        "启用BPU二级历史预测器" "启用二级历史预测器" \
        "BPU相关历史表项数" "二级历史本地历史表项数" \
        "BPU二级历史本地历史表项数" "二级历史本地历史表项数" \
        "BPU相关历史位数" "二级历史寄存器位数" \
        "BPU二级历史寄存器位数" "二级历史寄存器位数" \
        "BPU相关PHT表项数" "二级历史PHT表项数" \
        "BPU二级历史PHT表项数" "二级历史PHT表项数" \
        "启用BPU TAGE预测" "启用TAGE方向预测" \
        "启用BPU TAGE方向预测" "启用TAGE方向预测" \
        "BPU BTB组数" "BTB组数" \
        "增强BPU BTB组数" "BTB组数" \
        "BPU GShare表项数" "GShare计数器表项数" \
        "增强BPU GShare计数器表项数" "GShare计数器表项数" \
        "BPU全局历史位数" "全局历史寄存器位数" \
        "增强BPU全局历史寄存器位数" "全局历史寄存器位数" \
        "增强BPU RAS深度" "返回地址栈深度" \
        "增强BPU返回地址栈深度" "返回地址栈深度" \
        "BPU TAGE表数量" "TAGE标记表数量" \
        "BPU TAGE标记表数量" "TAGE标记表数量" \
        "BPU TAGE每表表项数" "TAGE每张标记表项数" \
        "BPU TAGE每张标记表项数" "TAGE每张标记表项数" \
        "BPU TAGE表项数" "TAGE每张标记表项数" \
        "BPU TAGE Tag位宽" "TAGE标记位数" \
        "BPU TAGE标记位数" "TAGE标记位数" \
        "BPU TAGE历史0" "TAGE历史长度0" \
        "BPU TAGE历史长度0" "TAGE历史长度0" \
        "BPU TAGE历史1" "TAGE历史长度1" \
        "BPU TAGE历史长度1" "TAGE历史长度1" \
        "BPU TAGE历史2" "TAGE历史长度2" \
        "BPU TAGE历史长度2" "TAGE历史长度2" \
        "BPU TAGE历史3" "TAGE历史长度3" \
        "BPU TAGE历史长度3" "TAGE历史长度3" \
        "BPU BHT表项数" "BHT表项数" \
        "基础BPU BHT表项数" "BHT表项数" \
        "启用BPU循环预测器" "启用循环预测器" \
        "启用BPU循环预测" "启用循环预测器" \
        "BPU循环表项数" "循环预测器表项数" \
        "BPU循环预测器表项数" "循环预测器表项数" \
        "BPU循环Tag位宽" "循环预测器Tag位数" \
        "BPU循环预测器Tag位数" "循环预测器Tag位数" \
        "BPU循环计数位宽" "循环次数计数器位数" \
        "BPU循环次数计数器位数" "循环次数计数器位数" \
        "BPU历史表项数" "二级历史本地历史表项数" \
        "BPU历史位数" "二级历史寄存器位数" \
        "BPU历史PHT表项数" "二级历史PHT表项数" \
        "BPU JALR表项数" "JALR目标缓存表项数" \
        "BPU JALR目标缓存表项数" "JALR目标缓存表项数" \
        "BPU RAS深度" "返回地址栈深度" \
        "BPU返回地址栈深度" "返回地址栈深度" \
        "Enable the correlation predictor that can override the base BHT/loop decision." \
        "Enable the two-level history predictor that can override the base BHT/loop decision." \
        "Per-PC correlation history entry count." \
        "Per-PC local-history table entry count for the two-level predictor." \
        "History bits used to index the correlation PHT." \
        "Per-entry local history width used to index the two-level predictor PHT." \
        "Correlation predictor counter table entry count." \
        "Two-level predictor counter table entry count." \
        "Global branch history width used by GShare and TAGE." \
        "Global history register width used by GShare. TAGE uses the explicit TAGE history length parameters." \
        "Entry count per TAGE tagged table." \
        "Entry count per TAGE tagged table. RTL rounds non-power-of-two values up to the next power of two." \
        "Tag width for each TAGE table entry." \
        "Tag bit width for each TAGE table entry." \
        "Third TAGE history length." \
        "Third TAGE history length. Ignored when BPU_TAGE_TABLES is 2." \
        "Longest TAGE history length." \
        "Longest TAGE history length. Ignored when BPU_TAGE_TABLES is below 4." \
        "Loop predictor tag width in bits." \
        "Tag bit width used by each loop predictor entry." \
        "Loop trip and iteration counter width in bits." \
        "Bit width of the loop trip-count and current-iteration counters." \
        "Per-PC history table entry count for the two-level predictor." \
        "Per-PC local-history table entry count for the two-level predictor." \
        "History bits used to index the two-level predictor PHT." \
        "Per-entry local history width used to index the two-level predictor PHT." \
        "启用循环预测器器" "启用循环预测器" \
        "启用二级历史预测器器" "启用二级历史预测器" \
        "Entry count per TAGE tagged table. RTL rounds non-power-of-two values up to the next power of two. RTL rounds non-power-of-two values up to the next power of two. RTL rounds non-power-of-two values up to the next power of two." \
        "Entry count per TAGE tagged table. RTL rounds non-power-of-two values up to the next power of two." \
        "Entry count per TAGE tagged table. RTL rounds non-power-of-two values up to the next power of two. RTL rounds non-power-of-two values up to the next power of two." \
        "Entry count per TAGE tagged table. RTL rounds non-power-of-two values up to the next power of two." \
        "Third TAGE history length. Ignored when BPU_TAGE_TABLES is 2. Ignored when BPU_TAGE_TABLES is 2. Ignored when BPU_TAGE_TABLES is 2." \
        "Third TAGE history length. Ignored when BPU_TAGE_TABLES is 2." \
        "Third TAGE history length. Ignored when BPU_TAGE_TABLES is 2. Ignored when BPU_TAGE_TABLES is 2." \
        "Third TAGE history length. Ignored when BPU_TAGE_TABLES is 2." \
        "Longest TAGE history length. Ignored when BPU_TAGE_TABLES is below 4. Ignored when BPU_TAGE_TABLES is below 4. Ignored when BPU_TAGE_TABLES is below 4." \
        "Longest TAGE history length. Ignored when BPU_TAGE_TABLES is below 4." \
        "Longest TAGE history length. Ignored when BPU_TAGE_TABLES is below 4. Ignored when BPU_TAGE_TABLES is below 4." \
        "Longest TAGE history length. Ignored when BPU_TAGE_TABLES is below 4."]

    set mapped_content [string map $bpu_metadata $content]
    if {$mapped_content ne $content} {
        set content $mapped_content
        set changed 1
    }

    set collapsed_content $content
    foreach repeated_text [list \
            "RTL rounds non-power-of-two values up to the next power of two." \
            "Ignored when BPU_TAGE_TABLES is 2." \
            "Ignored when BPU_TAGE_TABLES is below 4."] {
        set collapsed_content [alkaid_collapse_repeated_text $collapsed_content $repeated_text]
    }
    if {$collapsed_content ne $content} {
        set content $collapsed_content
        set changed 1
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool

        if {[string first "MODELPARAM_VALUE.$name" $content] < 0} {
            set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>$name</spirit:name>\n        <spirit:displayName>$model_display</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.$name\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.$name&apos;))\" spirit:order=\"$order\" spirit:minimum=\"$minimum\" spirit:maximum=\"$maximum\" spirit:rangeType=\"long\">$default_value</spirit:value>\n      </spirit:modelParameter>\n"
            set content [insert_text_before_anchor $content $model_anchor $model_param \
                "$name model parameter" $component_xml]
            set changed 1
        }

        if {[string first "spirit:id=\"PARAM_VALUE.$name\"" $content] < 0} {
            if {$is_bool} {
                set value_attrs "spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.$name\" spirit:choiceRef=\"choice_pairs_alkaid_onoff\" spirit:order=\"$order\""
            } else {
                set value_attrs "spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.$name\" spirit:order=\"$order\" spirit:minimum=\"$minimum\" spirit:maximum=\"$maximum\" spirit:rangeType=\"long\""
            }
            set user_param "    <spirit:parameter>\n      <spirit:name>$name</spirit:name>\n      <spirit:displayName>$user_display</spirit:displayName>\n      <spirit:description>$description</spirit:description>\n      <spirit:value $value_attrs>$default_value</spirit:value>\n    </spirit:parameter>\n"
            set content [insert_text_before_anchor $content $user_anchor $user_param \
                "$name user parameter" $component_xml]
            set changed 1
        }
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set param_dependency [alkaid_bpu_param_enable_dependency $name]
        if {$param_dependency ne ""} {
            set default_enabled [alkaid_bpu_param_enablement_default $name]
            set content [alkaid_xml_set_named_block_enablement \
                $content parameter $name parameterInfo PARAM_ENABLEMENT $param_dependency $default_enabled changed]
        } else {
            set content [alkaid_xml_remove_named_block_info \
                $content parameter $name parameterInfo changed]
        }
    }

    if {[regexp {<xilinx:coreRevision>([0-9]+)</xilinx:coreRevision>} \
            $content match core_revision]} {
        if {$core_revision < $min_bpu_core_revision} {
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$min_bpu_core_revision</xilinx:coreRevision>" content
            set changed 1
        } elseif {$changed} {
            set next_core_revision [expr {$core_revision + 1}]
            regsub {<xilinx:coreRevision>[0-9]+</xilinx:coreRevision>} \
                $content "<xilinx:coreRevision>$next_core_revision</xilinx:coreRevision>" content
            set changed 1
        }
    }

    if {$changed} {
        set fp [open $component_xml w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered BPU tuning IP parameters in $component_xml"
    }
}

proc ensure_alkaid_bpu_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0
    set gui_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"

    foreach helper_spec [alkaid_bpu_xgui_helper_proc_specs] {
        lassign $helper_spec helper_name helper_proc
        set helper_proc [string trimright $helper_proc]
        if {[string first "proc $helper_name " $content] < 0} {
            set content [insert_text_before_anchor $content $gui_proc_anchor \
                "\n${helper_proc}\n" "$helper_name XGUI helper" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content $helper_name $helper_proc changed]
        }
    }
    foreach obsolete_helper {alkaid_set_bpu_guiparam_enabled alkaid_bpu_gui_param_bool} {
        set content [remove_tcl_proc $content $obsolete_helper changed]
    }

    if {[string first "ipgui::add_param \$IPINST -name \"BPU_BHT_ENTRIES\"" $content] < 0} {
        set anchor "  set LSU_HOT_CACHE_DEPTH \[ipgui::add_param \$IPINST -name \"LSU_HOT_CACHE_DEPTH\" -parent \${feature_page}\]\n  set_property tooltip {Direct-mapped LSU hot-cache entry count. RTL caps values above 64.} \${LSU_HOT_CACHE_DEPTH}\n"
        set insert_text "\n  set bpu_page \[ipgui::add_page \$IPINST -name \"Branch Prediction\"\]\n"
        foreach spec [alkaid_bpu_parameter_specs] {
            lassign $spec name model_display user_display description default_value minimum maximum order is_bool
            set widget [expr {$is_bool ? " -widget comboBox" : ""}]
            append insert_text "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${bpu_page}$widget\]\n"
            append insert_text "  set_property tooltip {$description} \${$name}\n\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "BPU XGUI widgets" $xgui_tcl]
        set changed 1
    }

    if {[string first "proc update_PARAM_VALUE.BPU_BHT_ENTRIES" $content] < 0} {
        set anchor "proc update_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {}\nproc validate_PARAM_VALUE.LSU_HOT_CACHE_DEPTH { PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  return true\n}\n"
        set insert_text ""
        foreach spec [alkaid_bpu_parameter_specs] {
            lassign $spec name model_display user_display description default_value minimum maximum order is_bool
            set update_proc [string trimright [alkaid_bpu_xgui_update_param_proc $name]]
            append insert_text "\n${update_proc}\nproc validate_PARAM_VALUE.$name { PARAM_VALUE.$name } {\n  return true\n}\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "BPU XGUI parameter procs" $xgui_tcl]
        set changed 1
    }

    set param_proc_anchor "proc update_MODELPARAM_VALUE.ENABLE_RV64"
    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {[string first "proc update_PARAM_VALUE.$name " $content] < 0} {
            set update_proc [string trimright [alkaid_bpu_xgui_update_param_proc $name]]
            set insert_text "\n${update_proc}\nproc validate_PARAM_VALUE.$name { PARAM_VALUE.$name } {\n  return true\n}\n"
            set content [insert_text_before_anchor $content $param_proc_anchor $insert_text \
                "$name XGUI parameter procs" $xgui_tcl]
            set changed 1
        }
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set update_proc [string trimright [alkaid_bpu_xgui_update_param_proc $name]]
        set content [replace_tcl_proc $content "update_PARAM_VALUE.$name" $update_proc changed]
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set gui_proc [string trimright [alkaid_bpu_xgui_update_gui_proc $name]]
        if {$gui_proc eq ""} {
            continue
        }
        if {[string first "proc update_gui_for_PARAM_VALUE.$name " $content] < 0} {
            set content [insert_text_before_anchor $content $gui_proc_anchor \
                "\n${gui_proc}\n" "$name XGUI visibility proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_gui_for_PARAM_VALUE.$name" $gui_proc changed]
        }
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set update_proc [string trimright [alkaid_bpu_xgui_param_enable_proc $name]]
        if {$update_proc eq ""} {
            set content [remove_tcl_proc $content "update_PARAM_ENABLEMENT.$name" changed]
            continue
        }
        if {[string first "proc update_PARAM_ENABLEMENT.$name " $content] < 0} {
            set content [insert_text_before_anchor $content $gui_proc_anchor \
                "\n${update_proc}\n" "$name XGUI parameter enablement proc" $xgui_tcl]
            set changed 1
        } else {
            set content [replace_tcl_proc $content "update_PARAM_ENABLEMENT.$name" $update_proc changed]
        }
    }

    if {[string first "proc update_MODELPARAM_VALUE.BPU_BHT_ENTRIES" $content] < 0} {
        set anchor "proc update_MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH { MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  set_property value \[get_property value \${PARAM_VALUE.LSU_HOT_CACHE_DEPTH}\] \${MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH}\n}\n"
        set insert_text ""
        foreach spec [alkaid_bpu_parameter_specs] {
            lassign $spec name model_display user_display description default_value minimum maximum order is_bool
            append insert_text "\nproc update_MODELPARAM_VALUE.$name { MODELPARAM_VALUE.$name PARAM_VALUE.$name } {\n  set_property value \[get_property value \${PARAM_VALUE.$name}\] \${MODELPARAM_VALUE.$name}\n}\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "BPU XGUI model parameter procs" $xgui_tcl]
        set changed 1
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {[string first "proc update_MODELPARAM_VALUE.$name " $content] < 0} {
            set insert_text "\nproc update_MODELPARAM_VALUE.$name { MODELPARAM_VALUE.$name PARAM_VALUE.$name } {\n  set_property value \[get_property value \${PARAM_VALUE.$name}\] \${MODELPARAM_VALUE.$name}\n}\n"
            set content [insert_text_before_anchor $content $param_proc_anchor $insert_text \
                "$name XGUI model parameter proc" $xgui_tcl]
            set changed 1
        }
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered BPU tuning XGUI parameters in $xgui_tcl"
    }
}

proc alkaid_xgui_init_gui_block {} {
    set lbrace [format %c 123]
    set rbrace [format %c 125]
    set lines [list]
    lappend lines "proc init_gui ${lbrace} IPINST ${rbrace} ${lbrace}"
    lappend lines {  ipgui::add_param $IPINST -name "Component_Name"}
    lappend lines {}
    lappend lines {  set architecture_page [ipgui::add_page $IPINST -name "Architecture" -layout vertical]}
    lappend lines {  set architecture_columns [ipgui::add_panel $IPINST -name architecture_columns -parent ${architecture_page} -layout horizontal]}
    lappend lines {  set architecture_core_group [ipgui::add_group $IPINST -name ISA_Core -parent ${architecture_columns} -display_name {Core ISA} -layout vertical]}
    lappend lines {  set architecture_ext_group [ipgui::add_group $IPINST -name ISA_Bitmanip -parent ${architecture_columns} -display_name {Bit-Manip Extensions} -layout vertical]}
    lappend lines {}
    lappend lines {  set XLEN [ipgui::add_param $IPINST -name "XLEN" -parent ${architecture_core_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Select 32-bit or 64-bit core word length.} ${XLEN}}
    lappend lines {}
    lappend lines {  set ENABLE_C [ipgui::add_param $IPINST -name "ENABLE_C" -parent ${architecture_core_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the RISC-V C compressed-instruction extension.} ${ENABLE_C}}
    lappend lines {}
    lappend lines {  set ENABLE_A [ipgui::add_param $IPINST -name "ENABLE_A" -parent ${architecture_core_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the RISC-V A atomic extension.} ${ENABLE_A}}
    lappend lines {}
    lappend lines {  set ENABLE_ZBA [ipgui::add_param $IPINST -name "ENABLE_ZBA" -parent ${architecture_ext_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the Zba address-generation bit-manipulation extension.} ${ENABLE_ZBA}}
    lappend lines {}
    lappend lines {  set ENABLE_ZBB [ipgui::add_param $IPINST -name "ENABLE_ZBB" -parent ${architecture_ext_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the Zbb basic bit-manipulation extension.} ${ENABLE_ZBB}}
    lappend lines {}
    lappend lines {  set ENABLE_ZBS [ipgui::add_param $IPINST -name "ENABLE_ZBS" -parent ${architecture_ext_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the Zbs single-bit bit-manipulation extension.} ${ENABLE_ZBS}}
    lappend lines {}
    lappend lines {  set ENABLE_ZBC [ipgui::add_param $IPINST -name "ENABLE_ZBC" -parent ${architecture_ext_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the Zbc carry-less multiplication extension.} ${ENABLE_ZBC}}
    lappend lines {}

    lappend lines {  set pipeline_page [ipgui::add_page $IPINST -name "Pipeline" -layout vertical]}
    lappend lines {  set pipeline_group [ipgui::add_group $IPINST -name Pipeline_Configuration -parent ${pipeline_page} -display_name {流水线配置} -layout vertical]}
    lappend lines {}
    lappend lines {  set PIPELINE_STAGES [ipgui::add_param $IPINST -name "PIPELINE_STAGES" -parent ${pipeline_group}]}
    lappend lines {  set_property tooltip {Select the 3, 4 or 5 stage implementation profile.} ${PIPELINE_STAGES}}
    lappend lines {}

    lappend lines {  set memory_page [ipgui::add_page $IPINST -name "Memory / LSU" -layout vertical]}
    lappend lines {  set memory_top_row [ipgui::add_panel $IPINST -name memory_top_row -parent ${memory_page} -layout horizontal]}
    lappend lines {  set lsu_group [ipgui::add_group $IPINST -name LSU_Features -parent ${memory_top_row} -display_name {LSU Features} -layout vertical]}
    lappend lines {  set mem_init_group [ipgui::add_group $IPINST -name Memory_Init -parent ${memory_top_row} -display_name {Memory Init} -layout vertical]}
    lappend lines {}
    lappend lines {  set ENABLE_MISALIGNED_DATA [ipgui::add_param $IPINST -name "ENABLE_MISALIGNED_DATA" -parent ${lsu_group} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable hardware handling for misaligned data loads and stores.} ${ENABLE_MISALIGNED_DATA}}
    lappend lines {}
    lappend lines {  set ENABLE_LSU_HOT_CACHE [ipgui::add_param $IPINST -name "ENABLE_LSU_HOT_CACHE" -parent ${lsu_group} -widget comboBox]}
    lappend lines {  set_property tooltip {启用用于 load 依赖分支的轻量 LSU L0 Cache。} ${ENABLE_LSU_HOT_CACHE}}
    lappend lines {}
    lappend lines {  set LSU_HOT_CACHE_DEPTH [ipgui::add_param $IPINST -name "LSU_HOT_CACHE_DEPTH" -parent ${lsu_group}]}
    lappend lines {  set_property tooltip {直接映射 LSU L0 Cache 的条目数。} ${LSU_HOT_CACHE_DEPTH}}
    lappend lines {  set_property enabled false ${LSU_HOT_CACHE_DEPTH}}
    lappend lines {}

    # Keep transport/cache controls on a lower row so the primary LSU and
    # memory-init controls remain compact. Ping-pong depth is a direct numeric
    # setting, independent of the cache controls beside it.
    lappend lines {  set axi_cache_row [ipgui::add_panel $IPINST -name axi_cache_row -parent ${memory_page} -layout horizontal]}
    lappend lines {  set axi_pingpong_group [ipgui::add_group $IPINST -name AXI_Ping_Pong_Buffers -parent ${axi_cache_row} -display_name {AXI乒乓缓存} -layout vertical]}
    lappend lines {  set axi_cache_group [ipgui::add_group $IPINST -name AXI_Cache -parent ${axi_cache_row} -display_name {AXI Cache} -layout vertical]}
    lappend lines {}
    foreach spec [alkaid_axi_pingpong_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${axi_pingpong_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    foreach spec [alkaid_axi_cache_xgui_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${axi_cache_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        if {$name in [alkaid_axi_cache_geometry_param_names]} {
            lappend lines "  set_property enabled false \${$name}"
        }
        lappend lines {}
    }

    foreach spec [alkaid_mem_init_parameter_specs] {
        lassign $spec name model_display user_display description default_value order is_bool
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${mem_init_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        if {$name in {ITCM_INIT_FILE DTCM_INIT_FILE}} {
            lappend lines "  set_property enabled false \${$name}"
        }
        lappend lines {}
    }

    lappend lines {  set perip_page [ipgui::add_page $IPINST -name "Peripherals" -layout vertical]}
    lappend lines {  set perip_columns [ipgui::add_panel $IPINST -name perip_columns -parent ${perip_page} -layout horizontal]}
    lappend lines {  set perip_external_group [ipgui::add_group $IPINST -name External_Peripherals -parent ${perip_columns} -display_name {External Ports} -layout vertical]}
    lappend lines {  set perip_mux_group [ipgui::add_group $IPINST -name Muxed_Peripherals -parent ${perip_columns} -display_name {GPIO0-Muxed Devices} -layout vertical]}
    lappend lines {}

    foreach spec [alkaid_perip_parameter_specs] {
        lassign $spec name model_display user_display description default_value order
        if {$name in {ENABLE_PERIP_TIMER ENABLE_PERIP_SPI ENABLE_PERIP_I2C0 ENABLE_PERIP_I2C1 ENABLE_PERIP_UART1}} {
            set parent "perip_mux_group"
        } else {
            set parent "perip_external_group"
        }
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${$parent} -widget comboBox\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines {  set bpu_page [ipgui::add_page $IPINST -name "Branch Prediction" -layout vertical]}
    lappend lines {  set bpu_columns [ipgui::add_panel $IPINST -name bpu_columns -parent ${bpu_page} -layout horizontal]}
    lappend lines {  set base_bpu_group [ipgui::add_group $IPINST -name Base_BPU -parent ${bpu_columns} -display_name {Base Predictor} -layout vertical]}
    lappend lines {  set enhanced_bpu_group [ipgui::add_group $IPINST -name Enhanced_BPU -parent ${bpu_columns} -display_name {Enhanced Predictor} -layout vertical]}
    lappend lines {}

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ne "BPU_BHT_ENTRIES"} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${base_bpu_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ne "ENABLE_BPU_LOOP_PRED"} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${base_bpu_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines {  set loop_bpu_param_group [ipgui::add_group $IPINST -name Loop_BPU_Parameters -parent ${base_bpu_group} -display_name {Loop Counter Parameters} -layout vertical]}
    lappend lines {}

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ni [alkaid_bpu_loop_param_names]} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${loop_bpu_param_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ne "ENABLE_BPU_CORR_PRED"} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${base_bpu_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines {  set corr_bpu_param_group [ipgui::add_group $IPINST -name Base_Correlation_Parameters -parent ${base_bpu_group} -display_name {Two-Level History Parameters} -layout vertical]}
    lappend lines {}

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ni [alkaid_bpu_corr_param_names]} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${corr_bpu_param_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ni {BPU_JALR_ENTRIES BPU_RAS_DEPTH}} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${base_bpu_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ne "ENABLE_BPU_ENHANCED"} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${enhanced_bpu_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines {  set enhanced_bpu_param_group [ipgui::add_group $IPINST -name Enhanced_BPU_Parameters -parent ${enhanced_bpu_group} -display_name {BTB / GShare Parameters} -layout vertical]}
    lappend lines {  set tage_bpu_group [ipgui::add_group $IPINST -name TAGE_BPU -parent ${enhanced_bpu_group} -display_name {TAGE Predictor} -layout vertical]}
    lappend lines {}

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set visibility [alkaid_bpu_parameter_visibility $name]
        if {$visibility ne "enhanced" || $name eq "ENABLE_BPU_TAGE"} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${enhanced_bpu_param_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ne "ENABLE_BPU_TAGE"} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${tage_bpu_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines {  set tage_bpu_param_group [ipgui::add_group $IPINST -name TAGE_BPU_Parameters -parent ${tage_bpu_group} -display_name {TAGE Parameters} -layout vertical]}
    lappend lines {}

    foreach spec [alkaid_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        if {$name ni [alkaid_bpu_tage_param_names]} {
            continue
        }
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${tage_bpu_param_group}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines $rbrace
    return "[join $lines "\n"]\n"
}

proc ensure_alkaid_xgui_layout {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set lbrace [format %c 123]
    set rbrace [format %c 125]
    set init_anchor "proc init_gui ${lbrace} IPINST ${rbrace} ${lbrace}"
    set start [string first $init_anchor $content]
    if {$start < 0} {
        puts "WARNING: init_gui proc not found in $xgui_tcl; skipped layout update"
        return
    }

    set anchor "\nproc update_PARAM_VALUE.XLEN"
    set anchor_index [string first $anchor $content]
    if {$anchor_index < 0 || $anchor_index <= $start} {
        puts "WARNING: update_PARAM_VALUE.XLEN anchor not found in $xgui_tcl; skipped layout update"
        return
    }

    set prefix [string range $content 0 [expr {$start - 1}]]
    set suffix [string range $content [expr {$anchor_index + 1}] end]
    set new_content "${prefix}[alkaid_xgui_init_gui_block]${suffix}"

    if {$new_content ne $content} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $new_content
        close $fp
        puts "Updated Alkaid SoC XGUI parameter layout in $xgui_tcl"
    }
}

proc ensure_generated_ip_source_file {ip_xml source_leaf anchor_leaf} {
    if {![file exists $ip_xml]} {
        return
    }

    set fp [open $ip_xml r]
    set content [read $fp]
    close $fp

    set out_lines [list]
    set block_lines [list]
    set in_file 0
    set anchors 0

    foreach line [split $content "\n"] {
        if {!$in_file && [string first "<spirit:file>" $line] >= 0} {
            set in_file 1
            set block_lines [list $line]
            continue
        }

        if {$in_file} {
            lappend block_lines $line
            if {[string first "</spirit:file>" $line] >= 0} {
                set block_text [join $block_lines "\n"]
                set file_name ""
                regexp {<spirit:name>([^<]+)</spirit:name>} $block_text match file_name

                if {[file tail $file_name] ne $source_leaf} {
                    foreach block_line $block_lines {
                        lappend out_lines $block_line
                    }
                    if {[file tail $file_name] eq $anchor_leaf} {
                        set source_path "[file dirname $file_name]/$source_leaf"
                        set source_entry "      <spirit:file>\n        <spirit:name>$source_path</spirit:name>\n        <spirit:fileType>systemVerilogSource</spirit:fileType>\n      </spirit:file>\n"
                        incr anchors
                        foreach source_line [split [string trimright $source_entry "\n"] "\n"] {
                            lappend out_lines $source_line
                        }
                    }
                }

                set in_file 0
                set block_lines [list]
            }
            continue
        }

        lappend out_lines $line
    }

    if {$in_file} {
        foreach block_line $block_lines {
            lappend out_lines $block_line
        }
    }

    if {$anchors == 0} {
        puts "WARNING: anchor $anchor_leaf not found in generated IP XML $ip_xml"
        return
    }

    set new_content [join $out_lines "\n"]
    if {$new_content ne $content} {
        set fp [open $ip_xml w]
        puts -nonewline $fp $new_content
        close $fp
        puts "Registered $source_leaf in generated IP XML $ip_xml"
    }
}

proc ensure_generated_ip_source_files {project_path source_leaf anchor_leaf} {
    set project_dir [file dirname $project_path]
    set ip_xml_patterns [list \
        [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ip \
            "alkaid_soc_t1_alkaid_soc_0_0*" "alkaid_soc_t1_alkaid_soc_0_0.xml"]]

    foreach ip_xml_pattern $ip_xml_patterns {
        foreach ip_xml [glob -nocomplain $ip_xml_pattern] {
            ensure_generated_ip_source_file $ip_xml $source_leaf $anchor_leaf
        }
    }
}

proc remove_generated_duplicate_perip_top_sources {project_path} {
    set project_dir [file dirname $project_path]
    set ip_xml_patterns [list \
        [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ip \
            "alkaid_soc_t1_alkaid_soc_0_0*" "alkaid_soc_t1_alkaid_soc_0_0.xml"]]

    foreach ip_xml_pattern $ip_xml_patterns {
        foreach ip_xml [glob -nocomplain $ip_xml_pattern] {
            remove_duplicate_perip_top_sources $ip_xml
        }
    }
}

proc sync_current_ipshared {project_path ip_repo_src} {
    set copied_dirs 0
    set project_dir [file dirname $project_path]
    set bases [list \
        [file join $project_dir rv_test.ip_user_files bd alkaid_soc_t1 ipshared] \
        [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ipshared]]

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

proc mirror_ip_user_shared_to_generated {project_path} {
    set project_dir [file dirname $project_path]
    set user_base [file join $project_dir rv_test.ip_user_files bd alkaid_soc_t1 ipshared]
    set gen_base [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ipshared]
    set mirrored_dirs 0

    foreach user_hash_dir [glob -nocomplain -directory $user_base -types d *] {
        set user_src [file join $user_hash_dir src]
        if {![file isdirectory $user_src]} {
            continue
        }

        set gen_hash_dir [file join $gen_base [file tail $user_hash_dir]]
        set gen_src [file join $gen_hash_dir src]
        file mkdir $gen_src
        copy_tree_force $user_src $gen_src
        puts "Mirrored IP user src into generated ipshared: $gen_src"
        incr mirrored_dirs
    }

    if {$mirrored_dirs == 0} {
        puts "WARNING: no ip_user_files ipshared src directory found to mirror"
    }
}

proc remove_stale_alkaid_soc_ip_cache_dirs {project_path} {
    set project_dir [file dirname $project_path]

    set generated_dir_patterns [list \
        [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ip \
            "alkaid_soc_t1_alkaid_soc_0_0*"] \
        [file join $project_dir rv_test.ip_user_files bd alkaid_soc_t1 ip \
            "alkaid_soc_t1_alkaid_soc_0_0*"] \
        [file join $project_dir rv_test.runs \
            alkaid_soc_t1_alkaid_soc_0_0_synth_1]]

    foreach pattern $generated_dir_patterns {
        foreach item [glob -nocomplain -types d $pattern] {
            puts "Removing stale generated Alkaid SoC IP cache $item"
            file delete -force $item
        }
    }

    set ipshared_bases [list \
        [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ipshared] \
        [file join $project_dir rv_test.ip_user_files bd alkaid_soc_t1 ipshared]]

    foreach base $ipshared_bases {
        foreach hash_dir [glob -nocomplain -directory $base -types d *] {
            if {[file exists [file join $hash_dir src alkaid_soc_top.sv]]} {
                puts "Removing stale generated Alkaid SoC ipshared cache $hash_dir"
                file delete -force $hash_dir
            }
        }
    }

    set project_ip_cache [file join $project_dir rv_test.cache ip]
    if {[file isdirectory $project_ip_cache]} {
        puts "Removing stale project IP synthesis cache $project_ip_cache"
        file delete -force $project_ip_cache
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

proc env_or_default {name default_value} {
    if {[info exists ::env($name)] && $::env($name) ne ""} {
        return $::env($name)
    }
    return $default_value
}

proc require_clock_wizard_output_frequency {} {
    set core_clk_mhz [env_or_default VIVADO_CLOCK_WIZ_OUTPUT_MHZ ""]

    if {![string is double -strict $core_clk_mhz] || $core_clk_mhz <= 0.0} {
        error "VIVADO_CLOCK_WIZ_OUTPUT_MHZ must be a positive number, got '$core_clk_mhz'"
    }
    return $core_clk_mhz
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

proc verilog_define_value {name default_value} {
    set defines [env_or_default VIVADO_VERILOG_DEFINE ""]
    if {$defines eq ""} {
        set defines [env_or_default VIVADO_VERILOG_DEFINES ""]
    }

    foreach item [split $defines] {
        if {$item eq ""} {
            continue
        }
        if {$item eq $name} {
            return 1
        }
        if {[regexp "^${name}=(.*)$" $item match value]} {
            return $value
        }
    }

    return $default_value
}

proc verilog_define_string {name default_value} {
    set value [env_or_default "VIVADO_$name" ""]
    if {$value eq ""} {
        set value [verilog_define_value $name $default_value]
    }

    return [string trim $value "\""]
}

proc verilog_define_bool {name default_value} {
    set value [verilog_define_value $name $default_value]
    set lower [string tolower $value]

    if {$lower eq "true" || $lower eq "yes" || $lower eq "on"} {
        return 1
    }
    if {$lower eq "false" || $lower eq "no" || $lower eq "off"} {
        return 0
    }
    if {[string is integer -strict $value]} {
        return [expr {$value != 0 ? 1 : 0}]
    }

    return $value
}

proc set_bd_config_if_present {cell feature value} {
    set property_name CONFIG.$feature
    if {[lsearch -exact [list_property $cell] $property_name] < 0} {
        puts "WARNING: [get_property NAME $cell] has no $property_name; skipped"
        return
    }

    if {[catch {set_property $property_name $value $cell} msg]} {
        puts "WARNING: could not set [get_property NAME $cell] $property_name = $value: $msg"
        return
    }

    puts "Set [get_property NAME $cell] $property_name = $value"
}

proc remove_retired_tage_shared_write_index_bd_config {} {
    set cell [alkaid_soc_bd_cell]
    if {$cell eq ""} {
        return
    }

    set property_name CONFIG.ENABLE_BPU_TAGE_SHARED_WRITE_INDEX
    if {[lsearch -exact [list_property $cell] $property_name] < 0} {
        return
    }

    if {[catch {reset_property $property_name $cell} msg]} {
        puts "WARNING: could not reset [get_property NAME $cell] $property_name: $msg"
    } else {
        puts "Reset retired [get_property NAME $cell] $property_name"
    }
}

proc remove_retired_axi_data_buffer_bd_config {} {
    set cell [alkaid_soc_bd_cell]
    if {$cell eq ""} {
        return
    }

    foreach feature {ENABLE_IFU_INST_DATA_BUFFER ENABLE_LSU_DATA_BUFFER} {
        set property_name CONFIG.$feature
        if {[lsearch -exact [list_property $cell] $property_name] < 0} {
            continue
        }
        if {[catch {reset_property $property_name $cell} msg]} {
            puts "WARNING: could not reset [get_property NAME $cell] $property_name: $msg"
        } else {
            puts "Reset retired [get_property NAME $cell] $property_name"
        }
    }
}

proc remove_retired_axi_pingpong_bd_config {} {
    set cell [alkaid_soc_bd_cell]
    if {$cell eq ""} {
        return
    }

    foreach feature {M0_AXI_PINGPONG_STAGES M1_AXI_PINGPONG_STAGES M0_AXI_PINGPONG_FALL_THROUGH M1_AXI_PINGPONG_FALL_THROUGH} {
        set property_name CONFIG.$feature
        if {[lsearch -exact [list_property $cell] $property_name] < 0} {
            continue
        }
        if {[catch {reset_property $property_name $cell} msg]} {
            puts "WARNING: could not reset [get_property NAME $cell] $property_name: $msg"
        } else {
            puts "Reset retired [get_property NAME $cell] $property_name"
        }
    }
}

proc set_run_property_if_present {run_obj prop_name prop_value} {
    if {[llength $run_obj] == 0 || $prop_value eq ""} {
        return
    }

    if {[catch {set_property -dict [list $prop_name $prop_value] $run_obj} msg]} {
        puts "WARNING: failed to set $prop_name on [get_property NAME $run_obj]: $msg"
    } else {
        puts "Set [get_property NAME $run_obj] $prop_name = $prop_value"
    }
}

# Project runs retain optional properties across invocations.  When an
# experiment supplies a synthesis directive without a matching project
# strategy, explicitly clear the old strategy instead of inheriting it.
proc reset_run_property_if_present {run_obj prop_name} {
    if {[llength $run_obj] == 0} {
        return
    }

    if {[catch {reset_property $prop_name $run_obj} msg]} {
        puts "WARNING: failed to reset $prop_name on [get_property NAME $run_obj]: $msg"
    } else {
        puts "Reset [get_property NAME $run_obj] $prop_name"
    }
}

proc bd_config_value {cell feature default_value} {
    set property_name CONFIG.$feature
    if {[lsearch -exact [list_property $cell] $property_name] < 0} {
        return $default_value
    }

    set value [get_property $property_name $cell]
    if {$value eq ""} {
        return $default_value
    }
    return $value
}

proc alkaid_soc_bd_cells {} {
    set cells [list]
    set searches [list \
        [get_bd_cells -quiet -hier -filter {VLNV =~ "xilinx.com:user:alkaid_soc:*"}] \
        [get_bd_cells -quiet alkaid_soc_0]]

    foreach group $searches {
        foreach cell $group {
            if {$cell ne "" && [lsearch -exact $cells $cell] < 0} {
                lappend cells $cell
            }
        }
    }

    return $cells
}

proc alkaid_soc_bd_cell {} {
    set cells [alkaid_soc_bd_cells]
    if {[llength $cells] == 0} {
        return ""
    }
    return [lindex $cells 0]
}

proc alkaid_selected_synth_directive {} {
    set env_directive [env_or_default VIVADO_SYN_DIRECTIVE ""]
    if {$env_directive ne ""} {
        return $env_directive
    }
    return [alkaid_synth_strategy_default]
}

proc configure_alkaid_synth_runs {} {
    set directive [alkaid_selected_synth_directive]
    set strategy [env_or_default VIVADO_SYN_STRATEGY ""]
    if {$strategy eq ""} {
        set strategy [alkaid_synth_run_strategy_from_directive $directive]
    }
    set control_set_threshold [alkaid_synth_control_set_threshold_from_directive $directive]

    foreach run_name {synth_1 alkaid_soc_t1_alkaid_soc_0_0_synth_1} {
        set run_obj [get_runs -quiet $run_name]
        if {[llength $run_obj] == 0} {
            continue
        }
        if {$strategy ne ""} {
            set_run_property_if_present $run_obj strategy $strategy
        } else {
            reset_run_property_if_present $run_obj strategy
        }
        set_run_property_if_present $run_obj STEPS.SYNTH_DESIGN.ARGS.DIRECTIVE $directive
        if {$control_set_threshold ne ""} {
            set_run_property_if_present $run_obj \
                STEPS.SYNTH_DESIGN.ARGS.CONTROL_SET_OPT_THRESHOLD $control_set_threshold
        } else {
            reset_run_property_if_present $run_obj \
                STEPS.SYNTH_DESIGN.ARGS.CONTROL_SET_OPT_THRESHOLD
        }
    }
}

proc configure_alkaid_profile_clock {} {
    set pipeline_stages [verilog_define_value PIPELINE_STAGES 5]
    if {$pipeline_stages ni {3 4 5}} {
        error "Unsupported PIPELINE_STAGES '$pipeline_stages'; use 3, 4 or 5"
    }
    set core_clk_mhz [require_clock_wizard_output_frequency]
    set clk_period [expr {1000.0 / double($core_clk_mhz)}]

    set clk_wizards [get_bd_cells -quiet -hier \
        -filter {VLNV =~ "xilinx.com:ip:clk_wiz:*"}]
    if {[llength $clk_wizards] != 1} {
        error "Alkaid block design must contain exactly one clk_wiz IP, found [llength $clk_wizards]"
    }
    set clk_wiz [lindex $clk_wizards 0]
    if {[get_property NAME $clk_wiz] ne "clk_wiz_0"} {
        error "Alkaid clock wizard must be named clk_wiz_0, found [get_property NAME $clk_wiz]"
    }

    set output_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ
    if {[lsearch -exact [list_property $clk_wiz] $output_property] < 0} {
        error "Required clock property $output_property is missing on clk_wiz_0"
    }
    set_property $output_property $core_clk_mhz $clk_wiz
    set actual_output [get_property $output_property $clk_wiz]
    if {![string is double -strict $actual_output] ||
            abs(double($actual_output) - double($core_clk_mhz)) > 1.0e-9} {
        error "Clock property $output_property readback mismatch on clk_wiz_0: requested $core_clk_mhz, got $actual_output"
    }

    set sys_clk_ports [get_bd_ports -quiet sys_clk]
    if {[llength $sys_clk_ports] != 1} {
        error "Alkaid block design must contain exactly one sys_clk port, found [llength $sys_clk_ports]"
    }
    set sys_clk_port [lindex $sys_clk_ports 0]
    if {[lsearch -exact [list_property $sys_clk_port] CONFIG.FREQ_HZ] < 0} {
        error "sys_clk is missing required CONFIG.FREQ_HZ"
    }
    set sys_clk_hz [get_property CONFIG.FREQ_HZ $sys_clk_port]
    if {![string is integer -strict $sys_clk_hz] || $sys_clk_hz <= 0} {
        error "sys_clk CONFIG.FREQ_HZ must be a positive integer, got '$sys_clk_hz'"
    }

    puts "Applied PIPELINE_STAGES=$pipeline_stages clock profile: [expr {$sys_clk_hz / 1000000.0}] MHz input -> ${actual_output} MHz core (${clk_period} ns)"
}

proc configure_alkaid_feature_parameters {} {
    set cell [alkaid_soc_bd_cell]
    if {$cell eq ""} {
        error "Alkaid SoC BD cell not found; cannot configure feature parameters"
    }

    set xlen [verilog_define_value XLEN 32]
    set enable_perip_gpio0 [verilog_define_bool ENABLE_PERIP_GPIO0 1]
    set enable_perip_timer [verilog_define_bool ENABLE_PERIP_TIMER 0]
    set enable_perip_spi [verilog_define_bool ENABLE_PERIP_SPI 0]
    set enable_perip_i2c0 [verilog_define_bool ENABLE_PERIP_I2C0 0]
    set enable_perip_i2c1 [verilog_define_bool ENABLE_PERIP_I2C1 0]
    set enable_perip_uart1 [verilog_define_bool ENABLE_PERIP_UART1 0]
    set enable_lsu_hot_cache [verilog_define_bool ENABLE_LSU_HOT_CACHE 0]
    set init_itcm [verilog_define_bool INIT_ITCM 0]
    set init_dtcm [verilog_define_bool INIT_DTCM 0]
    set dtcm_register_rdata [verilog_define_bool DTCM_REGISTER_RDATA 0]
    set enable_bpu_enhanced [verilog_define_bool ENABLE_BPU_ENHANCED 0]
    set enable_bpu_loop_pred [verilog_define_bool ENABLE_BPU_LOOP_PRED 1]
    set enable_bpu_corr_pred [verilog_define_bool ENABLE_BPU_CORR_PRED 1]
    set enable_bpu_tage [verilog_define_bool ENABLE_BPU_TAGE 0]
    set pipeline_stages [verilog_define_value PIPELINE_STAGES 5]
    set axi_pingpong_master_stages [verilog_define_value AXI_PINGPONG_MASTER_STAGES 0]
    set axi_pingpong_slave_stages [verilog_define_value AXI_PINGPONG_SLAVE_STAGES 0]
    set enable_icache [verilog_define_bool ENABLE_ICACHE 0]
    set icache_entries [verilog_define_value ICACHE_ENTRIES 64]
    set icache_ways [verilog_define_value ICACHE_WAYS 1]
    set icache_outstanding_depth [verilog_define_value ICACHE_OUTSTANDING_DEPTH 2]
    set icache_prefetch [verilog_define_bool ICACHE_PREFETCH 1]
    set enable_dcache [verilog_define_bool ENABLE_DCACHE 0]
    set dcache_entries [verilog_define_value DCACHE_ENTRIES 64]
    set dcache_ways [verilog_define_value DCACHE_WAYS 2]
    set dcache_outstanding_depth [verilog_define_value DCACHE_OUTSTANDING_DEPTH 2]

    if {$pipeline_stages ni {3 4 5}} {
        error "Unsupported PIPELINE_STAGES '$pipeline_stages'; use 3, 4 or 5"
    }

    foreach {name value} [list \
            AXI_PINGPONG_MASTER_STAGES $axi_pingpong_master_stages \
            AXI_PINGPONG_SLAVE_STAGES $axi_pingpong_slave_stages] {
        if {![string is integer -strict $value] || $value < 0 || $value > 2} {
            error "Unsupported $name '$value'; use an integer from 0 through 2"
        }
    }

    foreach {name value} [list DTCM_REGISTER_RDATA $dtcm_register_rdata] {
        if {$value ni {0 1}} {
            error "Unsupported $name '$value'; use 0 or 1"
        }
    }

    if {$enable_icache ni {0 1}} {
        error "Unsupported ENABLE_ICACHE '$enable_icache'; use 0 or 1"
    }
    if {$enable_icache} {
        if {$icache_ways ni {1 2}} {
            error "Unsupported ICACHE_WAYS '$icache_ways'; use 1 or 2"
        }
        if {![string is integer -strict $icache_outstanding_depth] ||
                $icache_outstanding_depth < 1 || $icache_outstanding_depth > 4} {
            error "Unsupported ICACHE_OUTSTANDING_DEPTH '$icache_outstanding_depth'; use an integer from 1 through 4"
        }
        if {$icache_prefetch ni {0 1}} {
            error "Unsupported ICACHE_PREFETCH '$icache_prefetch'; use 0 or 1"
        }
        if {![string is integer -strict $icache_entries] ||
                $icache_entries < (2 * $icache_ways) ||
                $icache_entries > 2048 ||
                ($icache_entries & ($icache_entries - 1)) != 0} {
            error "Unsupported ICACHE_ENTRIES '$icache_entries'; use a total power-of-two capacity from twice ICACHE_WAYS through 2048"
        }
    }
    if {$enable_dcache ni {0 1}} {
        error "Unsupported ENABLE_DCACHE '$enable_dcache'; use 0 or 1"
    }
    if {$enable_dcache} {
        if {$dcache_ways ni {1 2}} {
            error "Unsupported DCACHE_WAYS '$dcache_ways'; use 1 or 2"
        }
        if {![string is integer -strict $dcache_outstanding_depth] ||
                $dcache_outstanding_depth < 1 || $dcache_outstanding_depth > 4} {
            error "Unsupported DCACHE_OUTSTANDING_DEPTH '$dcache_outstanding_depth'; use an integer from 1 through 4"
        }
        if {![string is integer -strict $dcache_entries] ||
                $dcache_entries < (2 * $dcache_ways) ||
                $dcache_entries > 8192 ||
                ($dcache_entries & ($dcache_entries - 1)) != 0} {
            error "Unsupported DCACHE_ENTRIES '$dcache_entries'; use a total power-of-two capacity from twice DCACHE_WAYS through 8192"
        }
    }

    if {!$enable_perip_gpio0} {
        set enable_perip_timer 0
        set enable_perip_spi 0
        set enable_perip_i2c0 0
        set enable_perip_i2c1 0
        set enable_perip_uart1 0
    }

    set_bd_config_if_present $cell XLEN $xlen

    set feature_values [list \
        PIPELINE_STAGES $pipeline_stages \
        ENABLE_ZBA [verilog_define_bool ENABLE_ZBA 0] \
        ENABLE_ZBB [verilog_define_bool ENABLE_ZBB 0] \
        ENABLE_ZBS [verilog_define_bool ENABLE_ZBS 0] \
        ENABLE_ZBC [verilog_define_bool ENABLE_ZBC 0] \
        ENABLE_C [verilog_define_bool ENABLE_C 0] \
        ENABLE_A [verilog_define_bool ENABLE_A 0] \
        ENABLE_MISALIGNED_DATA [verilog_define_bool ENABLE_MISALIGNED_DATA 0] \
        ENABLE_LSU_HOT_CACHE $enable_lsu_hot_cache \
        LSU_HOT_CACHE_DEPTH [verilog_define_value LSU_HOT_CACHE_DEPTH 2] \
        AXI_PINGPONG_MASTER_STAGES $axi_pingpong_master_stages \
        AXI_PINGPONG_SLAVE_STAGES $axi_pingpong_slave_stages \
        ENABLE_NPU_AXI [verilog_define_bool ENABLE_NPU_AXI 0] \
        ENABLE_ICACHE $enable_icache \
        ICACHE_ENTRIES $icache_entries \
        ICACHE_WAYS $icache_ways \
        ICACHE_OUTSTANDING_DEPTH $icache_outstanding_depth \
        ICACHE_PREFETCH $icache_prefetch \
        ENABLE_DCACHE $enable_dcache \
        DCACHE_ENTRIES $dcache_entries \
        DCACHE_WAYS $dcache_ways \
        DCACHE_OUTSTANDING_DEPTH $dcache_outstanding_depth \
        INIT_ITCM $init_itcm \
        ITCM_INIT_FILE [verilog_define_string ITCM_INIT_FILE main_itcm.mem] \
        INIT_DTCM $init_dtcm \
        DTCM_INIT_FILE [verilog_define_string DTCM_INIT_FILE main_dtcm.mem] \
        DTCM_REGISTER_RDATA $dtcm_register_rdata \
        ENABLE_BPU_ENHANCED $enable_bpu_enhanced \
        ENABLE_BPU_LOOP_PRED $enable_bpu_loop_pred \
        ENABLE_BPU_CORR_PRED $enable_bpu_corr_pred \
        ENABLE_BPU_TAGE $enable_bpu_tage \
        BPU_BHT_ENTRIES [verilog_define_value BPU_BHT_ENTRIES 32] \
        BPU_LOOP_ENTRIES [verilog_define_value BPU_LOOP_ENTRIES 8] \
        BPU_LOOP_TAG_WIDTH [verilog_define_value BPU_LOOP_TAG_WIDTH 10] \
        BPU_LOOP_COUNT_WIDTH [verilog_define_value BPU_LOOP_COUNT_WIDTH 5] \
        BPU_CORR_HISTORY_ENTRIES [verilog_define_value BPU_CORR_HISTORY_ENTRIES 32] \
        BPU_CORR_HISTORY_BITS [verilog_define_value BPU_CORR_HISTORY_BITS 2] \
        BPU_CORR_PHT_ENTRIES [verilog_define_value BPU_CORR_PHT_ENTRIES 128] \
        BPU_JALR_ENTRIES [verilog_define_value BPU_JALR_ENTRIES 8] \
        BPU_RAS_DEPTH [verilog_define_value BPU_RAS_DEPTH 2] \
        BPU_BTB_SETS [verilog_define_value BPU_BTB_SETS 128] \
        BPU_GSHARE_ENTRIES [verilog_define_value BPU_GSHARE_ENTRIES 256] \
        BPU_GHR_BITS [verilog_define_value BPU_GHR_BITS 2] \
        BPU_ENH_RAS_DEPTH [verilog_define_value BPU_ENH_RAS_DEPTH 2] \
        BPU_TAGE_TABLES [verilog_define_value BPU_TAGE_TABLES 4] \
        BPU_TAGE_ENTRIES [verilog_define_value BPU_TAGE_ENTRIES 128] \
        BPU_TAGE_TAG_WIDTH [verilog_define_value BPU_TAGE_TAG_WIDTH 7] \
        BPU_TAGE_HIST0 [verilog_define_value BPU_TAGE_HIST0 4] \
        BPU_TAGE_HIST1 [verilog_define_value BPU_TAGE_HIST1 8] \
        BPU_TAGE_HIST2 [verilog_define_value BPU_TAGE_HIST2 12] \
        BPU_TAGE_HIST3 [verilog_define_value BPU_TAGE_HIST3 16] \
        ENABLE_PERIP_TIMER $enable_perip_timer \
        ENABLE_PERIP_SPI $enable_perip_spi \
        ENABLE_PERIP_I2C0 $enable_perip_i2c0 \
        ENABLE_PERIP_I2C1 $enable_perip_i2c1 \
        ENABLE_PERIP_UART0 [verilog_define_bool ENABLE_PERIP_UART0 1] \
        ENABLE_PERIP_UART1 $enable_perip_uart1 \
        ENABLE_PERIP_GPIO0 $enable_perip_gpio0 \
        ENABLE_PERIP_GPIO1 [verilog_define_bool ENABLE_PERIP_GPIO1 0]]

    foreach {feature value} $feature_values {
        if {$feature eq "LSU_HOT_CACHE_DEPTH" && !$enable_lsu_hot_cache} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; ENABLE_LSU_HOT_CACHE is disabled"
            continue
        }
        if {$feature in {ICACHE_ENTRIES ICACHE_WAYS ICACHE_OUTSTANDING_DEPTH ICACHE_PREFETCH} && !$enable_icache} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; ENABLE_ICACHE is disabled"
            continue
        }
        if {$feature in {DCACHE_ENTRIES DCACHE_WAYS DCACHE_OUTSTANDING_DEPTH} && !$enable_dcache} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; ENABLE_DCACHE is disabled"
            continue
        }
        if {$feature eq "ITCM_INIT_FILE" && !$init_itcm} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; INIT_ITCM is disabled"
            continue
        }
        if {$feature eq "DTCM_INIT_FILE" && !$init_dtcm} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; INIT_DTCM is disabled"
            continue
        }
        if {$feature in [alkaid_bpu_base_param_names] && $enable_bpu_enhanced} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; ENABLE_BPU_ENHANCED is enabled"
            continue
        }
        if {$feature in [alkaid_bpu_loop_param_names] && !$enable_bpu_loop_pred} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; ENABLE_BPU_LOOP_PRED is disabled"
            continue
        }
        if {$feature in [alkaid_bpu_corr_param_names] &&
                ($enable_bpu_enhanced || !$enable_bpu_corr_pred)} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; two-level history predictor is disabled"
            continue
        }
        if {$feature in [alkaid_bpu_enhanced_param_names] && !$enable_bpu_enhanced} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; ENABLE_BPU_ENHANCED is disabled"
            continue
        }
        if {$feature in [alkaid_bpu_tage_param_names] &&
                (!$enable_bpu_enhanced || !$enable_bpu_tage)} {
            puts "Skip [get_property NAME $cell] CONFIG.$feature; TAGE predictor is disabled"
            continue
        }
        set_bd_config_if_present $cell $feature $value
    }

}

proc bd_config_bool {cell feature default_value} {
    set property_name CONFIG.$feature
    if {[lsearch -exact [list_property $cell] $property_name] < 0} {
        return $default_value
    }

    set value [get_property $property_name $cell]
    if {[string is integer -strict $value]} {
        return [expr {$value != 0}]
    }

    set lower [string tolower $value]
    return [expr {$lower in {true yes on}}]
}

proc alkaid_soc_cell_needs_port_refresh {cell} {
    set cell_path [get_property PATH $cell]
    if {$cell_path eq ""} {
        set cell_path /[get_property NAME $cell]
    }

    set needs_refresh 0
    if {[bd_config_bool $cell ENABLE_NPU_AXI 0] &&
        [llength [get_bd_intf_pins -quiet ${cell_path}/NPU_DMA_AXI]] == 0} {
        set needs_refresh 1
    }
    set enable_uart0 [bd_config_bool $cell ENABLE_PERIP_UART0 1]
    set enable_gpio0 [bd_config_bool $cell ENABLE_PERIP_GPIO0 1]
    set enable_gpio1 [bd_config_bool $cell ENABLE_PERIP_GPIO1 0]
    set enable_timer [bd_config_bool $cell ENABLE_PERIP_TIMER 0]

    if {$enable_uart0 && (
        [llength [get_bd_intf_pins -quiet ${cell_path}/UART]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/uart0_rxd_i]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/uart0_txd_o]] == 0)} {
        set needs_refresh 1
    }

    if {$enable_gpio0 && (
        [llength [get_bd_intf_pins -quiet ${cell_path}/GPIO0]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/gpio0_in_i]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/gpio0_out_o]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/gpio0_dir_o]] == 0)} {
        set needs_refresh 1
    }

    if {$enable_gpio1 && (
        [llength [get_bd_intf_pins -quiet ${cell_path}/GPIO1]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/gpio1_in_i]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/gpio1_out_o]] == 0 ||
        [llength [get_bd_pins -quiet ${cell_path}/gpio1_dir_o]] == 0)} {
        set needs_refresh 1
    }

    if {$enable_timer &&
        [llength [get_bd_pins -quiet ${cell_path}/low_speed_clk_i]] == 0} {
        set needs_refresh 1
    }

    return $needs_refresh
}

proc refresh_alkaid_soc_cell_ports_if_needed {} {
    set cells [alkaid_soc_bd_cells]
    if {[llength $cells] == 0} {
        return
    }
    set cell [lindex $cells 0]

    if {![alkaid_soc_cell_needs_port_refresh $cell]} {
        return
    }

    set vlnv [get_property VLNV $cell]
    set temp_name [get_property NAME $cell]_port_refresh
    set old_pattern /[get_property NAME $cell]_old*
    puts "Refreshing [get_property NAME $cell] BD ports for conditional peripheral interfaces"
    set temp_cell [create_bd_cell -type ip -vlnv $vlnv $temp_name]

    if {[catch {replace_bd_cell -preserve_name -preserve_configuration $cell $temp_cell} msg]} {
        puts "WARNING: Alkaid SoC BD port refresh failed: $msg"
        catch {delete_bd_objs $temp_cell}
        return
    }

    set old_cells [get_bd_cells -quiet $old_pattern]
    if {[llength $old_cells] > 0} {
        delete_bd_objs $old_cells
    }
}

proc remove_stale_alkaid_soc_refresh_ips {} {
    set refresh_cells [get_bd_cells -quiet -hier *refresh*]
    if {[llength $refresh_cells] > 0} {
        puts "Removing stale Alkaid SoC refresh BD cells: $refresh_cells"
        delete_bd_objs $refresh_cells
    }

    set refresh_ips [get_ips -quiet *refresh*]
    foreach ip $refresh_ips {
        set files [get_files -quiet -of_objects $ip]
        if {[llength $files] > 0} {
            puts "Removing stale Alkaid SoC refresh IP files: $files"
            remove_files -quiet $files
        }
    }
}

proc upgrade_alkaid_bd_cells {} {
    set cells [alkaid_soc_bd_cells]

    foreach cell $cells {
        if {[catch {upgrade_bd_cells $cell} msg]} {
            puts "WARNING: upgrade_bd_cells [get_property NAME $cell] skipped or failed: $msg"
        } else {
            puts "Upgraded BD cell [get_property NAME $cell]"
        }
    }
}

proc remove_stale_alkaid_soc_products {project_path} {
    set project_dir [file dirname $project_path]
    set ooc_run_dir [file join $project_dir rv_test.runs alkaid_soc_t1_alkaid_soc_0_0_synth_1]
    set wrapper_run_dir [file join $project_dir rv_test.runs synth_1]
    set gen_ip_dir [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ip alkaid_soc_t1_alkaid_soc_0_0]
    set gen_ip_dir_alt [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 ip alkaid_soc_t1_alkaid_soc_0_0_1]
    set user_ip_dir [file join $project_dir rv_test.ip_user_files bd alkaid_soc_t1 ip alkaid_soc_t1_alkaid_soc_0_0]
    set user_ip_dir_alt [file join $project_dir rv_test.ip_user_files bd alkaid_soc_t1 ip alkaid_soc_t1_alkaid_soc_0_0_1]

    set product_patterns [list \
        [file join $ooc_run_dir alkaid_soc_t1_alkaid_soc_0_0.dcp] \
        [file join $ooc_run_dir alkaid_soc_t1_alkaid_soc_0_0_utilization_synth.rpt] \
        [file join $ooc_run_dir alkaid_soc_t1_alkaid_soc_0_0_utilization_synth.pb] \
        [file join $ooc_run_dir alkaid_soc_t1_alkaid_soc_0_0.vds] \
        [file join $ooc_run_dir __synthesis_is_complete__] \
        [file join $ooc_run_dir .vivado.begin.rst] \
        [file join $ooc_run_dir .vivado.end.rst] \
        [file join $wrapper_run_dir alkaid_soc_t1_wrapper.dcp] \
        [file join $wrapper_run_dir alkaid_soc_t1_wrapper_utilization_synth.rpt] \
        [file join $wrapper_run_dir alkaid_soc_t1_wrapper_utilization_synth.pb] \
        [file join $gen_ip_dir alkaid_soc_t1_alkaid_soc_0_0.dcp] \
        [file join $gen_ip_dir alkaid_soc_t1_alkaid_soc_0_0_stub.v] \
        [file join $gen_ip_dir alkaid_soc_t1_alkaid_soc_0_0_stub.vhdl] \
        [file join $gen_ip_dir alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.v] \
        [file join $gen_ip_dir alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.vhdl] \
        [file join $gen_ip_dir_alt alkaid_soc_t1_alkaid_soc_0_0.dcp] \
        [file join $gen_ip_dir_alt alkaid_soc_t1_alkaid_soc_0_0_stub.v] \
        [file join $gen_ip_dir_alt alkaid_soc_t1_alkaid_soc_0_0_stub.vhdl] \
        [file join $gen_ip_dir_alt alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.v] \
        [file join $gen_ip_dir_alt alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.vhdl] \
        [file join $user_ip_dir alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.v] \
        [file join $user_ip_dir alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.vhdl] \
        [file join $user_ip_dir_alt alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.v] \
        [file join $user_ip_dir_alt alkaid_soc_t1_alkaid_soc_0_0_sim_netlist.vhdl]]

    foreach pattern $product_patterns {
        foreach item [glob -nocomplain $pattern] {
            puts "Removing stale generated Alkaid SoC product $item"
            file delete -force $item
        }
    }
}

set ip_repo_dir [file dirname $ip_repo_src]
require_clock_wizard_output_frequency
set ip_component_xml [file join $ip_repo_dir component.xml]
set ip_xgui_tcl [alkaid_xgui_tcl_path $ip_repo_dir]
ensure_alkaid_component_identity $ip_component_xml
ensure_alkaid_onoff_choice $ip_component_xml
remove_duplicate_perip_top_sources $ip_component_xml
remove_stale_ooo_component_sources $ip_component_xml $ip_repo_src
remove_stale_ooo_component_parameters $ip_component_xml
remove_stale_ooo_xgui_parameters $ip_xgui_tcl
remove_retired_tage_shared_write_index_component_parameters $ip_component_xml
remove_retired_tage_shared_write_index_xgui_parameters $ip_xgui_tcl
migrate_retired_p6_cache_component_parameters $ip_component_xml
migrate_retired_p6_cache_xgui_parameters $ip_xgui_tcl
remove_retired_axi_data_buffer_component_parameters $ip_component_xml
remove_retired_axi_data_buffer_xgui_parameters $ip_xgui_tcl
remove_retired_axi_pingpong_component_parameters $ip_component_xml
remove_retired_axi_pingpong_xgui_parameters $ip_xgui_tcl
ensure_alkaid_pipeline_component_parameters $ip_component_xml
ensure_alkaid_zbc_component_parameters $ip_component_xml
ensure_alkaid_hot_cache_component_parameters $ip_component_xml
ensure_alkaid_axi_cache_component_parameters $ip_component_xml
ensure_alkaid_mem_init_component_parameters $ip_component_xml
ensure_alkaid_perip_component_parameters $ip_component_xml
ensure_alkaid_bpu_component_parameters $ip_component_xml
ensure_alkaid_build_component_parameters $ip_component_xml
ensure_alkaid_npu_component_ports $ip_component_xml
ensure_alkaid_pipeline_xgui_parameters $ip_xgui_tcl
ensure_alkaid_zbc_xgui_parameters $ip_xgui_tcl
ensure_alkaid_hot_cache_xgui_parameters $ip_xgui_tcl
ensure_alkaid_axi_cache_xgui_parameters $ip_xgui_tcl
ensure_alkaid_mem_init_xgui_parameters $ip_xgui_tcl
ensure_alkaid_perip_xgui_parameters $ip_xgui_tcl
ensure_alkaid_bpu_xgui_parameters $ip_xgui_tcl
ensure_alkaid_build_xgui_parameters $ip_xgui_tcl
ensure_alkaid_xgui_layout $ip_xgui_tcl
foreach stale_file {
    axi_lite_cache_rw.sv
    axi_lite_cache_rw_ctrl.sv
    axi_lite_cache_rw_ram.sv
    axi_lite_cache_rw_tag_valid_ram.sv
    axi_lite_dcache.sv
    axi_lite_read_cache.sv
    axi_lite_read_cache_ctrl.sv
    axi_lite_read_cache_ram.sv
    axi_lite_read_cache_single.sv
    axi_lite_read_cache_overlap.sv
    axi_lite_read_cache_tag_valid_ram.sv
} {
    remove_xml_file_entry_by_suffix $ip_component_xml "src/$stale_file"
    set stale_path [file join $ip_repo_src src $stale_file]
    if {[file exists $stale_path]} {
        file delete -force $stale_path
        puts "Removed inactive Cache source $stale_path"
    }
}
ensure_component_source_file $ip_component_xml \
    "src/exu_bypass_bank.sv" "src/exu_bru.sv"
ensure_component_source_file $ip_component_xml \
    "src/rvc_decompressor.sv" "src/ifu.sv"
ensure_component_source_file $ip_component_xml \
    "src/ifu_c_stream.sv" "src/rvc_decompressor.sv"
ensure_component_source_file $ip_component_xml \
    "src/gnrl_ram_1r1w_async.sv" "src/sbpu.sv"
ensure_component_source_file $ip_component_xml \
    "src/gnrl_ram_2r1w_async.sv" "src/gnrl_ram_1r1w_async.sv"
ensure_component_source_file $ip_component_xml \
    "src/gnrl_ram_4r1w_async.sv" "src/gnrl_ram_2r1w_async.sv"
ensure_component_source_file $ip_component_xml \
    "src/enhanced_bpu.sv" "src/gnrl_ram_4r1w_async.sv"
ensure_component_source_file $ip_component_xml \
    "src/hot_cache_pending_match.sv" "src/dispatch.sv"
ensure_component_source_file $ip_component_xml \
    "src/gnrl_ram.sv" "src/hot_cache_pending_match.sv"
ensure_component_source_file $ip_component_xml \
    "src/pdram_axi_controller.sv" "src/gnrl_ram.sv"
ensure_component_source_file $ip_component_xml \
    "src/ddr_sim_axi_controller.sv" "src/pdram_axi_controller.sv"
ensure_component_source_file $ip_component_xml \
    "src/gnrl_ram_pseudo_dual_axi.sv" "src/pdram_axi_controller.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_full_pingpong.sv" "src/axi_interconnect.sv"
ensure_component_source_file $ip_component_xml \
    "src/npu_axi_master_boundary.sv" "src/axi_full_pingpong.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_rw_cache_tag_valid_ram.sv" "src/axi_full_pingpong.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_rw_cache_ram.sv" "src/axi_lite_rw_cache_tag_valid_ram.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_cache_outstanding_fifo.sv" "src/axi_lite_rw_cache_ram.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_rw_cache_ctrl.sv" "src/axi_lite_cache_outstanding_fifo.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_rw_cache.sv" "src/axi_lite_rw_cache_ctrl.sv"
ensure_component_source_file $ip_component_xml \
    "src/tag_ram_sync.sv" "src/axi_lite_rw_cache.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_ro_cache_tag_valid_ram.sv" "src/tag_ram_sync.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_ro_cache_ram.sv" "src/axi_lite_ro_cache_tag_valid_ram.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_ro_cache_ctrl.sv" "src/axi_lite_ro_cache_ram.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_ro_cache.sv" "src/axi_lite_ro_cache_ctrl.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_lite_cache.sv" "src/axi_lite_ro_cache.sv"
ensure_component_source_file $ip_component_xml \
    "src/bootrom_axi_slave.sv" "src/alkaid_soc_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/itcm_wrapper.sv" "src/alkaid_soc_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/dtcm_wrapper.sv" "src/alkaid_soc_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/axi_m1_dbg_mux.sv" "src/core_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/jtag_dtm.sv" "src/core_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/jtag_dm.sv" "src/core_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/jtag_dm_top.sv" "src/core_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/ifu_tcm_router.sv" "src/core_top.sv"
ensure_component_source_file $ip_component_xml \
    "src/lsu_dtcm_router.sv" "src/core_top.sv"
remove_stale_alkaid_soc_ip_cache_dirs $project_path

remove_duplicate_project_msg_rules $project_path "17-179"
configure_preproject_sync_notice_policy
open_project $project_path
configure_verilog_defines
set_property ip_repo_paths [list $ip_repo_dir] [current_project]
puts "Set project IP repository path to $ip_repo_dir"
update_ip_catalog -rebuild

set bd_file [get_files -quiet */alkaid_soc_t1.bd]
if {[llength $bd_file] == 0} {
    set bd_file [get_files -quiet *alkaid_soc_t1.bd]
}
if {[llength $bd_file] == 0} {
    error "alkaid_soc_t1.bd not found in project"
}
set bd_file [lindex $bd_file 0]

open_bd_design $bd_file
update_ip_catalog -rebuild
remove_stale_alkaid_soc_refresh_ips

set alkaid_ips [concat \
    [get_ips -quiet alkaid_soc_t1_alkaid_soc_0_0]]
if {[llength $alkaid_ips] > 0} {
    if {[catch {upgrade_ip -quiet $alkaid_ips} msg]} {
        puts "WARNING: upgrade_ip skipped or failed: $msg"
    }
}

upgrade_alkaid_bd_cells
remove_retired_tage_shared_write_index_bd_config
remove_retired_axi_data_buffer_bd_config
remove_retired_axi_pingpong_bd_config
configure_alkaid_feature_parameters
refresh_alkaid_soc_cell_ports_if_needed
configure_alkaid_feature_parameters
configure_alkaid_profile_clock
externalize_alkaid_npu_interfaces [lindex [get_bd_cells -hier -filter {VLNV =~ *:alkaid_soc:*}] 0] [require_clock_wizard_output_frequency]
assign_alkaid_npu_interface_addresses [lindex [get_bd_cells -hier -filter {VLNV =~ *:alkaid_soc:*}] 0]
constrain_alkaid_npu_interfaces $project_path [lindex [get_bd_cells -hier -filter {VLNV =~ *:alkaid_soc:*}] 0]
validate_bd_design
save_bd_design
# Keep the Alkaid SoC custom IP as an out-of-context checkpoint. CORE area is
# measured from this DCP; Singular BD synthesis drops the per-IP synth run and
# can leave stale generated IP DCPs in place.
set_property synth_checkpoint_mode Hierarchical $bd_file
generate_target all $bd_file

set project_dir [file dirname $project_path]
set wrapper_file [file join $project_dir rv_test.gen sources_1 bd alkaid_soc_t1 hdl alkaid_soc_t1_wrapper.v]
if {[file exists $wrapper_file]} {
    if {[llength [get_files -quiet $wrapper_file]] == 0} {
        add_files -norecurse -fileset sources_1 $wrapper_file
        puts "Registered generated BD wrapper in sources_1: $wrapper_file"
    }
    set_property used_in_synthesis true [get_files $wrapper_file]
    set_property used_in_implementation true [get_files $wrapper_file]
    set_property top alkaid_soc_t1_wrapper [get_filesets sources_1]
    update_compile_order -fileset sources_1
} else {
    puts "WARNING: generated BD wrapper not found after generate_target: $wrapper_file"
}

export_ip_user_files -of_objects $bd_file -no_script -sync -force -quiet
mirror_ip_user_shared_to_generated $project_path
ensure_generated_ip_source_files $project_path "exu_bypass_bank.sv" "exu_bru.sv"
ensure_generated_ip_source_files $project_path "rvc_decompressor.sv" "ifu.sv"
ensure_generated_ip_source_files $project_path "ifu_c_stream.sv" "rvc_decompressor.sv"
ensure_generated_ip_source_files $project_path "gnrl_ram_1r1w_async.sv" "sbpu.sv"
ensure_generated_ip_source_files $project_path "gnrl_ram_2r1w_async.sv" "gnrl_ram_1r1w_async.sv"
ensure_generated_ip_source_files $project_path "gnrl_ram_4r1w_async.sv" "gnrl_ram_2r1w_async.sv"
ensure_generated_ip_source_files $project_path "enhanced_bpu.sv" "gnrl_ram_4r1w_async.sv"
ensure_generated_ip_source_files $project_path "ddr_sim_axi_controller.sv" "pdram_axi_controller.sv"
ensure_generated_ip_source_files $project_path "axi_full_pingpong.sv" "axi_interconnect.sv"
ensure_generated_ip_source_files $project_path "axi_lite_rw_cache_tag_valid_ram.sv" "axi_full_pingpong.sv"
ensure_generated_ip_source_files $project_path "axi_lite_rw_cache_ram.sv" "axi_lite_rw_cache_tag_valid_ram.sv"
ensure_generated_ip_source_files $project_path "axi_lite_cache_outstanding_fifo.sv" "axi_lite_rw_cache_ram.sv"
ensure_generated_ip_source_files $project_path "axi_lite_rw_cache_ctrl.sv" "axi_lite_cache_outstanding_fifo.sv"
ensure_generated_ip_source_files $project_path "axi_lite_rw_cache.sv" "axi_lite_rw_cache_ctrl.sv"
ensure_generated_ip_source_files $project_path "tag_ram_sync.sv" "axi_lite_rw_cache.sv"
ensure_generated_ip_source_files $project_path "axi_lite_ro_cache_tag_valid_ram.sv" "tag_ram_sync.sv"
ensure_generated_ip_source_files $project_path "axi_lite_ro_cache_ram.sv" "axi_lite_ro_cache_tag_valid_ram.sv"
ensure_generated_ip_source_files $project_path "axi_lite_ro_cache_ctrl.sv" "axi_lite_ro_cache_ram.sv"
ensure_generated_ip_source_files $project_path "axi_lite_ro_cache.sv" "axi_lite_ro_cache_ctrl.sv"
ensure_generated_ip_source_files $project_path "axi_lite_cache.sv" "axi_lite_ro_cache.sv"
remove_generated_duplicate_perip_top_sources $project_path
sync_current_ipshared $project_path $ip_repo_src
remove_stale_alkaid_soc_products $project_path

reset_run_if_present alkaid_soc_t1_alkaid_soc_0_0_synth_1
reset_run_if_present synth_1
reset_run_if_present impl_1
configure_alkaid_synth_runs

close_project
