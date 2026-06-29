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
        set dst [file join $dst_dir [file tail $item]]
        if {[file isdirectory $item]} {
            file mkdir $dst
            copy_tree_force $item $dst
        } else {
            file copy -force $item $dst_dir
        }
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

proc ensure_component_source_file {component_xml source_name anchor_name} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set anchor_entry "      <spirit:file>\n        <spirit:name>$anchor_name</spirit:name>\n        <spirit:fileType>systemVerilogSource</spirit:fileType>\n        <spirit:userFileType>IMPORTED_FILE</spirit:userFileType>\n      </spirit:file>\n"
    if {[string first $anchor_entry $content] < 0} {
        error "Could not insert $source_name into $component_xml; anchor $anchor_name not found"
    }

    set source_entry "      <spirit:file>\n        <spirit:name>$source_name</spirit:name>\n        <spirit:fileType>systemVerilogSource</spirit:fileType>\n        <spirit:userFileType>IMPORTED_FILE</spirit:userFileType>\n      </spirit:file>\n"
    set content [string map [list $source_entry ""] $content]
    set content [string map [list $anchor_entry "${anchor_entry}${source_entry}"] $content]

    set fp [open $component_xml w]
    puts -nonewline $fp $content
    close $fp
    puts "Registered $source_name in $component_xml"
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

proc ensure_alioth_hot_cache_component_parameters {component_xml} {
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
        set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>ENABLE_LSU_HOT_CACHE</spirit:name>\n        <spirit:displayName>Enable LSU Hot Cache</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.ENABLE_LSU_HOT_CACHE&apos;))\" spirit:order=\"9\" spirit:minimum=\"0\" spirit:maximum=\"1\" spirit:rangeType=\"long\">0</spirit:value>\n      </spirit:modelParameter>\n"
        set content [insert_text_before_anchor $content $model_anchor $model_param \
            "ENABLE_LSU_HOT_CACHE model parameter" $component_xml]
        set changed 1
    }

    if {[string first "MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH" $content] < 0} {
        set model_param "      <spirit:modelParameter xsi:type=\"spirit:nameValueTypeType\" spirit:dataType=\"integer\">\n        <spirit:name>LSU_HOT_CACHE_DEPTH</spirit:name>\n        <spirit:displayName>LSU Hot Cache Depth</spirit:displayName>\n        <spirit:value spirit:format=\"long\" spirit:resolve=\"generated\" spirit:id=\"MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH\" spirit:dependency=\"spirit:decode(id(&apos;PARAM_VALUE.LSU_HOT_CACHE_DEPTH&apos;))\" spirit:order=\"10\" spirit:minimum=\"1\" spirit:maximum=\"64\" spirit:rangeType=\"long\">2</spirit:value>\n      </spirit:modelParameter>\n"
        set content [insert_text_before_anchor $content $model_anchor $model_param \
            "LSU_HOT_CACHE_DEPTH model parameter" $component_xml]
        set changed 1
    }

    if {[string first "spirit:id=\"PARAM_VALUE.ENABLE_LSU_HOT_CACHE\"" $content] < 0} {
        set user_param "    <spirit:parameter>\n      <spirit:name>ENABLE_LSU_HOT_CACHE</spirit:name>\n      <spirit:displayName>LSU热点缓存</spirit:displayName>\n      <spirit:description>Enable the lightweight LSU hot cache for load-dependent branches.</spirit:description>\n      <spirit:value spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.ENABLE_LSU_HOT_CACHE\" spirit:choiceRef=\"choice_pairs_alkaid_onoff\" spirit:order=\"9\">0</spirit:value>\n    </spirit:parameter>\n"
        set content [insert_text_before_anchor $content $user_anchor $user_param \
            "ENABLE_LSU_HOT_CACHE user parameter" $component_xml]
        set changed 1
    }

    if {[string first "spirit:id=\"PARAM_VALUE.LSU_HOT_CACHE_DEPTH\"" $content] < 0} {
        set user_param "    <spirit:parameter>\n      <spirit:name>LSU_HOT_CACHE_DEPTH</spirit:name>\n      <spirit:displayName>LSU热点缓存深度</spirit:displayName>\n      <spirit:description>Direct-mapped hot-cache entry count. RTL caps values above 64.</spirit:description>\n      <spirit:value spirit:format=\"long\" spirit:resolve=\"user\" spirit:id=\"PARAM_VALUE.LSU_HOT_CACHE_DEPTH\" spirit:order=\"10\" spirit:minimum=\"1\" spirit:maximum=\"64\" spirit:rangeType=\"long\">2</spirit:value>\n    </spirit:parameter>\n"
        set content [insert_text_before_anchor $content $user_anchor $user_param \
            "LSU_HOT_CACHE_DEPTH user parameter" $component_xml]
        set changed 1
    }

    set content [set_xml_value_by_id $content "PARAM_VALUE.ENABLE_MISALIGNED_DATA" 0 changed]
    set content [set_xml_value_by_id $content "MODELPARAM_VALUE.ENABLE_MISALIGNED_DATA" 0 changed]
    set content [set_xml_value_by_id $content "PARAM_VALUE.ENABLE_LSU_HOT_CACHE" 0 changed]
    set content [set_xml_value_by_id $content "MODELPARAM_VALUE.ENABLE_LSU_HOT_CACHE" 0 changed]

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

proc ensure_alioth_hot_cache_xgui_parameters {xgui_tcl} {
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
        set insert_text "  set ENABLE_LSU_HOT_CACHE \[ipgui::add_param \$IPINST -name \"ENABLE_LSU_HOT_CACHE\" -parent \${feature_page} -widget comboBox\]\n  set_property tooltip {Enable or disable the lightweight LSU hot cache for load-dependent branches.} \${ENABLE_LSU_HOT_CACHE}\n\n  set LSU_HOT_CACHE_DEPTH \[ipgui::add_param \$IPINST -name \"LSU_HOT_CACHE_DEPTH\" -parent \${feature_page}\]\n  set_property tooltip {Direct-mapped LSU hot-cache entry count. RTL caps values above 64.} \${LSU_HOT_CACHE_DEPTH}\n"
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

proc alioth_mem_init_parameter_specs {} {
    return [list \
        [list INIT_ITCM "Enable ITCM Init" "初始化ITCM" \
            "Initialize ITCM contents from the configured memory file." 0 22 1] \
        [list ITCM_INIT_FILE "ITCM Init File" "ITCM初始化文件" \
            "ITCM memory initialization file used when INIT_ITCM is enabled." main_itcm.mem 23 0] \
        [list INIT_DTCM "Enable DTCM Init" "初始化DTCM" \
            "Initialize DTCM contents from the configured memory file." 0 24 1] \
        [list DTCM_INIT_FILE "DTCM Init File" "DTCM初始化文件" \
            "DTCM memory initialization file used when INIT_DTCM is enabled." main_dtcm.mem 25 0]]
}

proc ensure_alioth_mem_init_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_mem_init_core_revision 76
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"

    foreach spec [alioth_mem_init_parameter_specs] {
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

proc ensure_alioth_mem_init_xgui_parameters {xgui_tcl} {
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
        foreach spec [alioth_mem_init_parameter_specs] {
            lassign $spec name model_display user_display description default_value order is_bool
            append insert_text "\nproc update_PARAM_VALUE.$name { PARAM_VALUE.$name } {}\nproc validate_PARAM_VALUE.$name { PARAM_VALUE.$name } {\n  return true\n}\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "memory init XGUI parameter procs" $xgui_tcl]
        set changed 1
    }

    if {[string first "proc update_MODELPARAM_VALUE.INIT_ITCM" $content] < 0} {
        set anchor "proc update_MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH { MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  set_property value \[get_property value \${PARAM_VALUE.LSU_HOT_CACHE_DEPTH}\] \${MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH}\n}\n"
        set insert_text ""
        foreach spec [alioth_mem_init_parameter_specs] {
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

proc alioth_bpu_parameter_specs {} {
    return [list \
        [list ENABLE_BPU_ENHANCED "Enable Enhanced Branch Prediction" "启用增强版分支预测" \
            "Enable the PC-indexed BTB plus GShare predictor. The query PC is the instruction PC, so compressed instructions remain compatible." 0 0 1 26 1] \
        [list ENABLE_BPU_TAGE "Enable BPU TAGE Predictor" "启用BPU TAGE预测" \
            "Enable the optional TAGE direction predictor. This improves difficult branches but costs noticeably more LUTs." 0 0 1 27 1] \
        [list BPU_BTB_SETS "BPU BTB Sets" "BPU BTB组数" \
            "Enhanced predictor BTB set count. Larger values reduce aliases but add LUT/register pressure." 128 2 512 28 0] \
        [list BPU_GSHARE_ENTRIES "BPU GShare Entries" "BPU GShare表项数" \
            "Enhanced predictor GShare counter table entry count." 256 2 1024 29 0] \
        [list BPU_GHR_BITS "BPU GHR Bits" "BPU全局历史位数" \
            "Global branch history width used by GShare and TAGE." 2 1 32 30 0] \
        [list BPU_ENH_RAS_DEPTH "Enhanced BPU RAS Depth" "增强BPU RAS深度" \
            "Return-address stack depth used by the enhanced predictor." 2 0 16 31 0] \
        [list BPU_TAGE_ENTRIES "BPU TAGE Entries" "BPU TAGE表项数" \
            "Entry count per TAGE tagged table." 64 2 1024 32 0] \
        [list BPU_TAGE_TAG_WIDTH "BPU TAGE Tag Width" "BPU TAGE Tag位宽" \
            "Tag width for each TAGE table entry." 7 1 16 33 0] \
        [list BPU_TAGE_HIST0 "BPU TAGE History 0" "BPU TAGE历史0" \
            "Shortest TAGE history length." 4 1 64 34 0] \
        [list BPU_TAGE_HIST1 "BPU TAGE History 1" "BPU TAGE历史1" \
            "Second TAGE history length." 8 1 64 35 0] \
        [list BPU_TAGE_HIST2 "BPU TAGE History 2" "BPU TAGE历史2" \
            "Third TAGE history length." 12 1 64 36 0] \
        [list BPU_TAGE_HIST3 "BPU TAGE History 3" "BPU TAGE历史3" \
            "Longest TAGE history length." 16 1 64 37 0] \
        [list BPU_BHT_ENTRIES "BPU BHT Entries" "BPU BHT表项数" \
            "Agree BHT entry count. RTL rounds non-power-of-two values up to the next power of two." 32 2 1024 11 0] \
        [list ENABLE_BPU_LOOP_PRED "Enable BPU Loop Predictor" "启用BPU循环预测" \
            "Enable the lightweight loop predictor over the base agree BHT." 1 0 1 12 1] \
        [list BPU_LOOP_ENTRIES "BPU Loop Entries" "BPU循环表项数" \
            "Loop predictor entry count. Default is 8 without C and 4 with C." 8 2 64 13 0] \
        [list BPU_LOOP_TAG_WIDTH "BPU Loop Tag Width" "BPU循环Tag位宽" \
            "Loop predictor tag width in bits." 10 1 24 14 0] \
        [list BPU_LOOP_COUNT_WIDTH "BPU Loop Count Width" "BPU循环计数位宽" \
            "Loop trip and iteration counter width in bits." 5 1 16 15 0] \
        [list ENABLE_BPU_CORR_PRED "Enable BPU Two-Level History Predictor" "启用BPU二级历史预测" \
            "Enable the two-level history predictor that can override the base BHT/loop decision." 1 0 1 16 1] \
        [list BPU_CORR_HISTORY_ENTRIES "BPU History Table Entries" "BPU历史表项数" \
            "Per-PC history table entry count for the two-level predictor." 32 2 256 17 0] \
        [list BPU_CORR_HISTORY_BITS "BPU History Bits" "BPU历史位数" \
            "History bits used to index the two-level predictor PHT." 2 1 16 18 0] \
        [list BPU_CORR_PHT_ENTRIES "BPU History PHT Entries" "BPU历史PHT表项数" \
            "Two-level predictor counter table entry count." 128 2 1024 19 0] \
        [list BPU_JALR_ENTRIES "BPU JALR Entries" "BPU JALR表项数" \
            "JALR target cache entry count. Default is 8 without C and 4 with C." 8 2 64 20 0] \
        [list BPU_RAS_DEPTH "BPU RAS Depth" "BPU RAS深度" \
            "Return-address stack depth for call/return prediction." 2 1 16 21 0]]
}

proc ensure_alioth_bpu_component_parameters {component_xml} {
    if {![file exists $component_xml]} {
        puts "WARNING: IP component.xml not found: $component_xml"
        return
    }

    set fp [open $component_xml r]
    set content [read $fp]
    close $fp

    set changed 0
    set min_bpu_core_revision 77
    set model_anchor "    </spirit:modelParameters>\n  </spirit:model>\n"
    set user_anchor "  </spirit:parameters>\n  <spirit:vendorExtensions>\n"
    set bpu_metadata [list \
        "Enable BPU Correlation Predictor" "Enable BPU Two-Level History Predictor" \
        "BPU Correlation History Entries" "BPU History Table Entries" \
        "BPU Correlation History Bits" "BPU History Bits" \
        "BPU Correlation PHT Entries" "BPU History PHT Entries" \
        "启用BPU相关预测" "启用BPU二级历史预测" \
        "BPU相关历史表项数" "BPU历史表项数" \
        "BPU相关历史位数" "BPU历史位数" \
        "BPU相关PHT表项数" "BPU历史PHT表项数" \
        "Enable the correlation predictor that can override the base BHT/loop decision." \
        "Enable the two-level history predictor that can override the base BHT/loop decision." \
        "Per-PC correlation history entry count." \
        "Per-PC history table entry count for the two-level predictor." \
        "History bits used to index the correlation PHT." \
        "History bits used to index the two-level predictor PHT." \
        "Correlation predictor counter table entry count." \
        "Two-level predictor counter table entry count."]

    set mapped_content [string map $bpu_metadata $content]
    if {$mapped_content ne $content} {
        set content $mapped_content
        set changed 1
    }

    foreach spec [alioth_bpu_parameter_specs] {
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

proc ensure_alioth_bpu_xgui_parameters {xgui_tcl} {
    if {![file exists $xgui_tcl]} {
        puts "WARNING: IP XGUI Tcl not found: $xgui_tcl"
        return
    }

    set fp [open $xgui_tcl r]
    set content [read $fp]
    close $fp

    set changed 0

    if {[string first "ipgui::add_param \$IPINST -name \"BPU_BHT_ENTRIES\"" $content] < 0} {
        set anchor "  set LSU_HOT_CACHE_DEPTH \[ipgui::add_param \$IPINST -name \"LSU_HOT_CACHE_DEPTH\" -parent \${feature_page}\]\n  set_property tooltip {Direct-mapped LSU hot-cache entry count. RTL caps values above 64.} \${LSU_HOT_CACHE_DEPTH}\n"
        set insert_text "\n  set bpu_page \[ipgui::add_page \$IPINST -name \"Branch Prediction\"\]\n"
        foreach spec [alioth_bpu_parameter_specs] {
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
        foreach spec [alioth_bpu_parameter_specs] {
            lassign $spec name model_display user_display description default_value minimum maximum order is_bool
            append insert_text "\nproc update_PARAM_VALUE.$name { PARAM_VALUE.$name } {}\nproc validate_PARAM_VALUE.$name { PARAM_VALUE.$name } {\n  return true\n}\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "BPU XGUI parameter procs" $xgui_tcl]
        set changed 1
    }

    if {[string first "proc update_MODELPARAM_VALUE.BPU_BHT_ENTRIES" $content] < 0} {
        set anchor "proc update_MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH { MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH PARAM_VALUE.LSU_HOT_CACHE_DEPTH } {\n  set_property value \[get_property value \${PARAM_VALUE.LSU_HOT_CACHE_DEPTH}\] \${MODELPARAM_VALUE.LSU_HOT_CACHE_DEPTH}\n}\n"
        set insert_text ""
        foreach spec [alioth_bpu_parameter_specs] {
            lassign $spec name model_display user_display description default_value minimum maximum order is_bool
            append insert_text "\nproc update_MODELPARAM_VALUE.$name { MODELPARAM_VALUE.$name PARAM_VALUE.$name } {\n  set_property value \[get_property value \${PARAM_VALUE.$name}\] \${MODELPARAM_VALUE.$name}\n}\n"
        }
        set content [insert_text_after_anchor $content $anchor $insert_text \
            "BPU XGUI model parameter procs" $xgui_tcl]
        set changed 1
    }

    if {$changed} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $content
        close $fp
        puts "Registered BPU tuning XGUI parameters in $xgui_tcl"
    }
}

proc alioth_xgui_init_gui_block {} {
    set lbrace [format %c 123]
    set rbrace [format %c 125]
    set lines [list]
    lappend lines "proc init_gui ${lbrace} IPINST ${rbrace} ${lbrace}"
    lappend lines {  ipgui::add_param $IPINST -name "Component_Name"}
    lappend lines {}
    lappend lines {  set isa_page [ipgui::add_page $IPINST -name "ISA Features"]}
    lappend lines {}
    lappend lines {  set XLEN [ipgui::add_param $IPINST -name "XLEN" -parent ${isa_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Select 32-bit or 64-bit core word length.} ${XLEN}}
    lappend lines {}
    lappend lines {  set ENABLE_ZBA [ipgui::add_param $IPINST -name "ENABLE_ZBA" -parent ${isa_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the Zba address-generation bit-manipulation extension.} ${ENABLE_ZBA}}
    lappend lines {}
    lappend lines {  set ENABLE_ZBB [ipgui::add_param $IPINST -name "ENABLE_ZBB" -parent ${isa_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the Zbb basic bit-manipulation extension.} ${ENABLE_ZBB}}
    lappend lines {}
    lappend lines {  set ENABLE_ZBS [ipgui::add_param $IPINST -name "ENABLE_ZBS" -parent ${isa_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the Zbs single-bit bit-manipulation extension.} ${ENABLE_ZBS}}
    lappend lines {}
    lappend lines {  set ENABLE_C [ipgui::add_param $IPINST -name "ENABLE_C" -parent ${isa_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the RISC-V C compressed-instruction extension.} ${ENABLE_C}}
    lappend lines {}
    lappend lines {  set ENABLE_A [ipgui::add_param $IPINST -name "ENABLE_A" -parent ${isa_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the RISC-V A atomic extension.} ${ENABLE_A}}
    lappend lines {}
    lappend lines {  set memory_page [ipgui::add_page $IPINST -name "Memory / LSU"]}
    lappend lines {}
    lappend lines {  set ENABLE_MISALIGNED_DATA [ipgui::add_param $IPINST -name "ENABLE_MISALIGNED_DATA" -parent ${memory_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable hardware handling for misaligned data loads and stores.} ${ENABLE_MISALIGNED_DATA}}
    lappend lines {}
    lappend lines {  set ENABLE_LSU_HOT_CACHE [ipgui::add_param $IPINST -name "ENABLE_LSU_HOT_CACHE" -parent ${memory_page} -widget comboBox]}
    lappend lines {  set_property tooltip {Enable or disable the lightweight LSU hot cache for load-dependent branches.} ${ENABLE_LSU_HOT_CACHE}}
    lappend lines {}
    lappend lines {  set LSU_HOT_CACHE_DEPTH [ipgui::add_param $IPINST -name "LSU_HOT_CACHE_DEPTH" -parent ${memory_page}]}
    lappend lines {  set_property tooltip {Direct-mapped LSU hot-cache entry count. RTL caps values above 64.} ${LSU_HOT_CACHE_DEPTH}}
    lappend lines {}

    foreach spec [alioth_mem_init_parameter_specs] {
        lassign $spec name model_display user_display description default_value order is_bool
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${memory_page}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines {  set bpu_page [ipgui::add_page $IPINST -name "Branch Prediction"]}
    lappend lines {}

    foreach spec [alioth_bpu_parameter_specs] {
        lassign $spec name model_display user_display description default_value minimum maximum order is_bool
        set widget [expr {$is_bool ? " -widget comboBox" : ""}]
        lappend lines "  set $name \[ipgui::add_param \$IPINST -name \"$name\" -parent \${bpu_page}$widget\]"
        lappend lines "  set_property tooltip {$description} \${$name}"
        lappend lines {}
    }

    lappend lines $rbrace
    return "[join $lines "\n"]\n"
}

proc ensure_alioth_xgui_layout {xgui_tcl} {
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
    set new_content "${prefix}[alioth_xgui_init_gui_block]${suffix}"

    if {$new_content ne $content} {
        set fp [open $xgui_tcl w]
        puts -nonewline $fp $new_content
        close $fp
        puts "Updated alioth_soc XGUI parameter layout in $xgui_tcl"
    }
}

proc ensure_generated_ip_source_file {ip_xml source_leaf anchor_leaf} {
    if {![file exists $ip_xml]} {
        return
    }

    set fp [open $ip_xml r]
    set content [read $fp]
    close $fp

    set anchor_pattern "      <spirit:file>\n        <spirit:name>(\[^<\]*/$anchor_leaf)</spirit:name>\n        <spirit:fileType>systemVerilogSource</spirit:fileType>\n      </spirit:file>\n"
    set matches [regexp -all -inline $anchor_pattern $content]
    if {[llength $matches] == 0} {
        puts "WARNING: anchor $anchor_leaf not found in generated IP XML $ip_xml"
        return
    }

    set removals [list]
    set replacements [list]
    array unset seen_source
    array unset seen_anchor

    for {set idx 0} {$idx < [llength $matches]} {incr idx 2} {
        set anchor_entry [lindex $matches $idx]
        set anchor_path [lindex $matches [expr {$idx + 1}]]
        set source_path "[file dirname $anchor_path]/$source_leaf"
        set source_entry "      <spirit:file>\n        <spirit:name>$source_path</spirit:name>\n        <spirit:fileType>systemVerilogSource</spirit:fileType>\n      </spirit:file>\n"

        if {![info exists seen_source($source_entry)]} {
            lappend removals $source_entry ""
            set seen_source($source_entry) 1
        }
        if {![info exists seen_anchor($anchor_entry)]} {
            lappend replacements $anchor_entry "${anchor_entry}${source_entry}"
            set seen_anchor($anchor_entry) 1
        }
    }

    set content [string map $removals $content]
    set content [string map $replacements $content]

    set fp [open $ip_xml w]
    puts -nonewline $fp $content
    close $fp
    puts "Registered $source_leaf in generated IP XML $ip_xml"
}

proc ensure_generated_ip_source_files {project_path source_leaf anchor_leaf} {
    set project_dir [file dirname $project_path]
    set ip_xml_pattern [file join $project_dir rv_test.gen sources_1 bd alioth_soc_t1 ip \
        "alioth_soc_t1_alioth_soc_0_0*" "alioth_soc_t1_alioth_soc_0_0.xml"]

    foreach ip_xml [glob -nocomplain $ip_xml_pattern] {
        ensure_generated_ip_source_file $ip_xml $source_leaf $anchor_leaf
    }
}

proc remove_generated_duplicate_perip_top_sources {project_path} {
    set project_dir [file dirname $project_path]
    set ip_xml_pattern [file join $project_dir rv_test.gen sources_1 bd alioth_soc_t1 ip \
        "alioth_soc_t1_alioth_soc_0_0*" "alioth_soc_t1_alioth_soc_0_0.xml"]

    foreach ip_xml [glob -nocomplain $ip_xml_pattern] {
        remove_duplicate_perip_top_sources $ip_xml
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

proc mirror_ip_user_shared_to_generated {project_path} {
    set project_dir [file dirname $project_path]
    set user_base [file join $project_dir rv_test.ip_user_files bd alioth_soc_t1 ipshared]
    set gen_base [file join $project_dir rv_test.gen sources_1 bd alioth_soc_t1 ipshared]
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

proc configure_alioth_feature_parameters {} {
    set cells [get_bd_cells -quiet -hier -filter {VLNV =~ "xilinx.com:user:alioth_soc:*"}]
    if {[llength $cells] == 0} {
        set cells [get_bd_cells -quiet alioth_soc_0]
    }
    if {[llength $cells] == 0} {
        error "alioth_soc BD cell not found; cannot configure feature parameters"
    }

    set cell [lindex $cells 0]
    set xlen [verilog_define_value XLEN 32]
    set enable_rv64 [expr {$xlen eq "64" ? 1 : 0}]

    set_bd_config_if_present $cell XLEN $xlen

    set feature_values [list \
        ENABLE_RV64 $enable_rv64 \
        ENABLE_ZBA [verilog_define_bool ENABLE_ZBA 0] \
        ENABLE_ZBB [verilog_define_bool ENABLE_ZBB 0] \
        ENABLE_ZBS [verilog_define_bool ENABLE_ZBS 0] \
        ENABLE_C [verilog_define_bool ENABLE_C 0] \
        ENABLE_A [verilog_define_bool ENABLE_A 0] \
        ENABLE_MISALIGNED_DATA [verilog_define_bool ENABLE_MISALIGNED_DATA 0] \
        ENABLE_LSU_HOT_CACHE [verilog_define_bool ENABLE_LSU_HOT_CACHE 0] \
        LSU_HOT_CACHE_DEPTH [verilog_define_value LSU_HOT_CACHE_DEPTH 2] \
        INIT_ITCM [verilog_define_bool INIT_ITCM 0] \
        ITCM_INIT_FILE [verilog_define_string ITCM_INIT_FILE main_itcm.mem] \
        INIT_DTCM [verilog_define_bool INIT_DTCM 0] \
        DTCM_INIT_FILE [verilog_define_string DTCM_INIT_FILE main_dtcm.mem] \
        BPU_BHT_ENTRIES [verilog_define_value BPU_BHT_ENTRIES 32] \
        ENABLE_BPU_LOOP_PRED [verilog_define_bool ENABLE_BPU_LOOP_PRED 1] \
        BPU_LOOP_ENTRIES [verilog_define_value BPU_LOOP_ENTRIES 8] \
        BPU_LOOP_TAG_WIDTH [verilog_define_value BPU_LOOP_TAG_WIDTH 10] \
        BPU_LOOP_COUNT_WIDTH [verilog_define_value BPU_LOOP_COUNT_WIDTH 5] \
        ENABLE_BPU_CORR_PRED [verilog_define_bool ENABLE_BPU_CORR_PRED 1] \
        BPU_CORR_HISTORY_ENTRIES [verilog_define_value BPU_CORR_HISTORY_ENTRIES 32] \
        BPU_CORR_HISTORY_BITS [verilog_define_value BPU_CORR_HISTORY_BITS 2] \
        BPU_CORR_PHT_ENTRIES [verilog_define_value BPU_CORR_PHT_ENTRIES 128] \
        BPU_JALR_ENTRIES [verilog_define_value BPU_JALR_ENTRIES 8] \
        BPU_RAS_DEPTH [verilog_define_value BPU_RAS_DEPTH 2] \
        ENABLE_BPU_ENHANCED [verilog_define_bool ENABLE_BPU_ENHANCED 0] \
        ENABLE_BPU_TAGE [verilog_define_bool ENABLE_BPU_TAGE 0] \
        BPU_BTB_SETS [verilog_define_value BPU_BTB_SETS 128] \
        BPU_GSHARE_ENTRIES [verilog_define_value BPU_GSHARE_ENTRIES 256] \
        BPU_GHR_BITS [verilog_define_value BPU_GHR_BITS 2] \
        BPU_ENH_RAS_DEPTH [verilog_define_value BPU_ENH_RAS_DEPTH 2] \
        BPU_TAGE_ENTRIES [verilog_define_value BPU_TAGE_ENTRIES 128] \
        BPU_TAGE_TAG_WIDTH [verilog_define_value BPU_TAGE_TAG_WIDTH 7] \
        BPU_TAGE_HIST0 [verilog_define_value BPU_TAGE_HIST0 4] \
        BPU_TAGE_HIST1 [verilog_define_value BPU_TAGE_HIST1 8] \
        BPU_TAGE_HIST2 [verilog_define_value BPU_TAGE_HIST2 12] \
        BPU_TAGE_HIST3 [verilog_define_value BPU_TAGE_HIST3 16]]

    foreach {feature value} $feature_values {
        set_bd_config_if_present $cell $feature $value
    }
}

proc upgrade_alioth_bd_cells {} {
    set cells [get_bd_cells -quiet -hier -filter {VLNV =~ "xilinx.com:user:alioth_soc:*"}]
    if {[llength $cells] == 0} {
        set cells [get_bd_cells -quiet alioth_soc_0]
    }

    foreach cell $cells {
        if {[catch {upgrade_bd_cells $cell} msg]} {
            puts "WARNING: upgrade_bd_cells [get_property NAME $cell] skipped or failed: $msg"
        } else {
            puts "Upgraded BD cell [get_property NAME $cell]"
        }
    }
}

proc remove_stale_alioth_soc_products {project_path} {
    set project_dir [file dirname $project_path]
    set ooc_run_dir [file join $project_dir rv_test.runs alioth_soc_t1_alioth_soc_0_0_synth_1]
    set wrapper_run_dir [file join $project_dir rv_test.runs synth_1]
    set gen_ip_dir [file join $project_dir rv_test.gen sources_1 bd alioth_soc_t1 ip alioth_soc_t1_alioth_soc_0_0]
    set gen_ip_dir_alt [file join $project_dir rv_test.gen sources_1 bd alioth_soc_t1 ip alioth_soc_t1_alioth_soc_0_0_1]
    set user_ip_dir [file join $project_dir rv_test.ip_user_files bd alioth_soc_t1 ip alioth_soc_t1_alioth_soc_0_0]
    set user_ip_dir_alt [file join $project_dir rv_test.ip_user_files bd alioth_soc_t1 ip alioth_soc_t1_alioth_soc_0_0_1]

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
        [file join $gen_ip_dir_alt alioth_soc_t1_alioth_soc_0_0.dcp] \
        [file join $gen_ip_dir_alt alioth_soc_t1_alioth_soc_0_0_stub.v] \
        [file join $gen_ip_dir_alt alioth_soc_t1_alioth_soc_0_0_stub.vhdl] \
        [file join $gen_ip_dir_alt alioth_soc_t1_alioth_soc_0_0_sim_netlist.v] \
        [file join $gen_ip_dir_alt alioth_soc_t1_alioth_soc_0_0_sim_netlist.vhdl] \
        [file join $user_ip_dir alioth_soc_t1_alioth_soc_0_0_sim_netlist.v] \
        [file join $user_ip_dir alioth_soc_t1_alioth_soc_0_0_sim_netlist.vhdl] \
        [file join $user_ip_dir_alt alioth_soc_t1_alioth_soc_0_0_sim_netlist.v] \
        [file join $user_ip_dir_alt alioth_soc_t1_alioth_soc_0_0_sim_netlist.vhdl]]

    foreach pattern $product_patterns {
        foreach item [glob -nocomplain $pattern] {
            puts "Removing stale generated alioth_soc product $item"
            file delete -force $item
        }
    }
}

set ip_repo_dir [file dirname $ip_repo_src]
remove_duplicate_perip_top_sources [file join $ip_repo_dir component.xml]
ensure_alioth_hot_cache_component_parameters [file join $ip_repo_dir component.xml]
ensure_alioth_mem_init_component_parameters [file join $ip_repo_dir component.xml]
ensure_alioth_bpu_component_parameters [file join $ip_repo_dir component.xml]
ensure_alioth_hot_cache_xgui_parameters [file join $ip_repo_dir xgui alioth_soc_v1_0.tcl]
ensure_alioth_mem_init_xgui_parameters [file join $ip_repo_dir xgui alioth_soc_v1_0.tcl]
ensure_alioth_bpu_xgui_parameters [file join $ip_repo_dir xgui alioth_soc_v1_0.tcl]
ensure_alioth_xgui_layout [file join $ip_repo_dir xgui alioth_soc_v1_0.tcl]
ensure_component_source_file [file join $ip_repo_dir component.xml] \
    "src/exu_bypass_bank.sv" "src/exu_bru.sv"
ensure_component_source_file [file join $ip_repo_dir component.xml] \
    "src/rvc_decompressor.sv" "src/ifu.sv"
ensure_component_source_file [file join $ip_repo_dir component.xml] \
    "src/ifu_c_stream.sv" "src/rvc_decompressor.sv"
ensure_component_source_file [file join $ip_repo_dir component.xml] \
    "src/enhanced_bpu.sv" "src/sbpu.sv"

open_project $project_path
configure_verilog_defines

set bd_file [get_files -quiet */alioth_soc_t1.bd]
if {[llength $bd_file] == 0} {
    set bd_file [get_files -quiet *alioth_soc_t1.bd]
}
if {[llength $bd_file] == 0} {
    error "alioth_soc_t1.bd not found in project"
}
set bd_file [lindex $bd_file 0]

open_bd_design $bd_file
update_ip_catalog -rebuild

set alioth_ips [get_ips -quiet alioth_soc_t1_alioth_soc_0_0]
if {[llength $alioth_ips] > 0} {
    if {[catch {upgrade_ip -quiet $alioth_ips} msg]} {
        puts "WARNING: upgrade_ip skipped or failed: $msg"
    }
}

upgrade_alioth_bd_cells
configure_alioth_feature_parameters
validate_bd_design
save_bd_design
# Keep the alioth_soc custom IP as an out-of-context checkpoint. CORE area is
# measured from this DCP; Singular BD synthesis drops the per-IP synth run and
# can leave stale generated IP DCPs in place.
set_property synth_checkpoint_mode Hierarchical $bd_file
generate_target all $bd_file
export_ip_user_files -of_objects $bd_file -no_script -sync -force -quiet
mirror_ip_user_shared_to_generated $project_path
ensure_generated_ip_source_files $project_path "exu_bypass_bank.sv" "exu_bru.sv"
ensure_generated_ip_source_files $project_path "rvc_decompressor.sv" "ifu.sv"
ensure_generated_ip_source_files $project_path "ifu_c_stream.sv" "rvc_decompressor.sv"
ensure_generated_ip_source_files $project_path "enhanced_bpu.sv" "sbpu.sv"
remove_generated_duplicate_perip_top_sources $project_path
sync_current_ipshared $project_path $ip_repo_src
remove_stale_alioth_soc_products $project_path

reset_run_if_present alioth_soc_t1_alioth_soc_0_0_synth_1
reset_run_if_present synth_1
reset_run_if_present impl_1

close_project
