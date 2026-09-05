#!/usr/bin/env tclsh
# Static validation for custom-IP metadata migrations.  It deliberately avoids
# Vivado so it can run before an expensive project refresh.

set tool_dir [file dirname [file normalize [info script]]]
set repo_root [file dirname [file dirname $tool_dir]]
set sync_tcl [file join $tool_dir vivado_alkaid_soc_sync_ip.tcl]

set fp [open $sync_tcl r]
set sync_source [read $fp]
close $fp

# The packaging helpers are independent of Vivado.  Evaluate only the proc
# definitions before the script enters its Vivado-only project flow.
set entrypoint_marker {
set ip_repo_dir [file dirname $ip_repo_src]
}
set entrypoint_at [string first $entrypoint_marker $sync_source]
if {$entrypoint_at < 0} {
    error "Could not locate Vivado-only entrypoint in $sync_tcl"
}
uplevel #0 [string range $sync_source 0 [expr {$entrypoint_at - 1}]]

foreach spec [alkaid_axi_cache_parameter_specs] {
    lassign $spec name
    if {$name in {M0_AXI_PINGPONG_STAGES M1_AXI_PINGPONG_STAGES M0_AXI_PINGPONG_FALL_THROUGH M1_AXI_PINGPONG_FALL_THROUGH}} {
        error "Retired AXI ping-pong field remains in the GUI/IP-XACT spec list: $name"
    }
}
foreach name {AXI_PINGPONG_MASTER_STAGES AXI_PINGPONG_SLAVE_STAGES} {
    if {[string first $name [alkaid_axi_pingpong_parameter_specs]] < 0} {
        error "Crossbar-side FIFO parameter is missing from the GUI/IP-XACT spec list: $name"
    }
}

set dtcm_register_spec_found 0
foreach spec [alkaid_mem_init_parameter_specs] {
    lassign $spec name model_display user_display description default_value order is_bool
    if {$name eq "DTCM_REGISTER_RDATA"} {
        if {$default_value != 0 || $order != 26 || !$is_bool} {
            error "DTCM_REGISTER_RDATA 参数定义必须是默认关闭的布尔参数，显示顺序必须为 26"
        }
        set dtcm_register_spec_found 1
    }
}
if {!$dtcm_register_spec_found} {
    error "存储器参数定义缺少 DTCM_REGISTER_RDATA"
}

set layout [alkaid_xgui_init_gui_block]
foreach name {M0_AXI_PINGPONG_STAGES M1_AXI_PINGPONG_STAGES M0_AXI_PINGPONG_FALL_THROUGH M1_AXI_PINGPONG_FALL_THROUGH} {
    if {[string first $name $layout] >= 0} {
        error "Retired AXI ping-pong field remains in the generated XGUI layout: $name"
    }
}

# Pipeline depth is an implementation choice, not an ISA feature.  Keep its
# control on a dedicated page, while retaining the remaining ISA controls on
# the renamed Architecture page.
set architecture_page_line {  set architecture_page [ipgui::add_page $IPINST -name "Architecture" -layout vertical]}
set pipeline_page_line {  set pipeline_page [ipgui::add_page $IPINST -name "Pipeline" -layout vertical]}
set memory_page_line {  set memory_page [ipgui::add_page $IPINST -name "Memory / LSU" -layout vertical]}
set pipeline_param_line {  set PIPELINE_STAGES [ipgui::add_param $IPINST -name "PIPELINE_STAGES" -parent ${pipeline_group}]}
foreach line [list $architecture_page_line $pipeline_page_line $memory_page_line $pipeline_param_line] {
    if {[string first $line $layout] < 0} {
        error "Generated XGUI layout is missing expected Architecture/Pipeline structure: $line"
    }
}
set dtcm_register_layout_line {  set DTCM_REGISTER_RDATA [ipgui::add_param $IPINST -name "DTCM_REGISTER_RDATA" -parent ${mem_init_group} -widget comboBox]}
if {[string first $dtcm_register_layout_line $layout] < 0} {
    error "生成的图形配置界面缺少 DTCM_REGISTER_RDATA"
}
if {[string first {ISA Features} $layout] >= 0} {
    error "Generated XGUI layout still exposes the retired ISA Features title"
}
set architecture_at [string first $architecture_page_line $layout]
set pipeline_at [string first $pipeline_page_line $layout]
set memory_at [string first $memory_page_line $layout]
if {!($architecture_at >= 0 && $architecture_at < $pipeline_at && $pipeline_at < $memory_at)} {
    error "Generated XGUI pages are not ordered Architecture, Pipeline, Memory / LSU"
}
if {[string first {PIPELINE_STAGES" -parent ${architecture_core_group}} $layout] >= 0} {
    error "Generated XGUI layout leaves PIPELINE_STAGES in the Architecture page"
}

set feature_proc [info body configure_alkaid_feature_parameters]
set config_list_start [string first "set feature_values" $feature_proc]
set config_list_end [string first "foreach {feature value}" $feature_proc $config_list_start]
if {$config_list_start < 0 || $config_list_end < 0} {
    error "Could not isolate feature CONFIG assignment list"
}
set config_list [string range $feature_proc $config_list_start [expr {$config_list_end - 1}]]
if {[string first {DTCM_REGISTER_RDATA $dtcm_register_rdata} $config_list] < 0} {
    error "Vivado 配置列表缺少 DTCM_REGISTER_RDATA"
}
foreach {name lane} {
    AXI_PINGPONG_MASTER_STAGES master
    AXI_PINGPONG_SLAVE_STAGES slave
} {
    set config_token [format {%s $axi_pingpong_%s_stages} $name $lane]
    if {[string first $config_token $config_list] < 0} {
        error "Crossbar-side FIFO field is not written as a BD CONFIG property: $name"
    }
}

# Exercise the actual file migrations using tiny IP-XACT/XGUI fixtures, and
# ensure unrelated metadata survives intact.
set tmp_chan [file tempfile tmp_path alkaid_ip_gui_metadata_XXXXXX]
close $tmp_chan
file delete -force $tmp_path
file mkdir $tmp_path

try {
    set component_xml [file join $tmp_path component.xml]
    set fp [open $component_xml w]
    puts -nonewline $fp {<component>
  <xilinx:coreRevision>42</xilinx:coreRevision>
  <spirit:modelParameter><spirit:name>M0_AXI_PINGPONG_STAGES</spirit:name></spirit:modelParameter>
  <spirit:modelParameter><spirit:name>M1_AXI_PINGPONG_STAGES</spirit:name></spirit:modelParameter>
  <spirit:modelParameter><spirit:name>M0_AXI_PINGPONG_FALL_THROUGH</spirit:name></spirit:modelParameter>
  <spirit:modelParameter><spirit:name>M1_AXI_PINGPONG_FALL_THROUGH</spirit:name></spirit:modelParameter>
  <spirit:modelParameter>
    <spirit:name>KEEP_MODEL</spirit:name>
  </spirit:modelParameter>
  <spirit:parameter><spirit:name>M0_AXI_PINGPONG_STAGES</spirit:name></spirit:parameter>
  <spirit:parameter><spirit:name>M1_AXI_PINGPONG_STAGES</spirit:name></spirit:parameter>
  <spirit:parameter><spirit:name>M0_AXI_PINGPONG_FALL_THROUGH</spirit:name></spirit:parameter>
  <spirit:parameter><spirit:name>M1_AXI_PINGPONG_FALL_THROUGH</spirit:name></spirit:parameter>
  <spirit:parameter>
    <spirit:name>KEEP_PARAM</spirit:name>
  </spirit:parameter>
</component>}
    close $fp

    set xgui_tcl [file join $tmp_path alkaid_soc_v1_0.tcl]
    set fp [open $xgui_tcl w]
    puts -nonewline $fp {proc update_PARAM_VALUE.M0_AXI_PINGPONG_FALL_THROUGH { PARAM_VALUE.M0_AXI_PINGPONG_FALL_THROUGH } {}
proc validate_PARAM_VALUE.M0_AXI_PINGPONG_FALL_THROUGH { PARAM_VALUE.M0_AXI_PINGPONG_FALL_THROUGH } { return true }
proc update_MODELPARAM_VALUE.M0_AXI_PINGPONG_FALL_THROUGH { MODELPARAM_VALUE.M0_AXI_PINGPONG_FALL_THROUGH PARAM_VALUE.M0_AXI_PINGPONG_FALL_THROUGH } {}
proc update_PARAM_VALUE.M1_AXI_PINGPONG_FALL_THROUGH { PARAM_VALUE.M1_AXI_PINGPONG_FALL_THROUGH } {}
proc validate_PARAM_VALUE.M1_AXI_PINGPONG_FALL_THROUGH { PARAM_VALUE.M1_AXI_PINGPONG_FALL_THROUGH } { return true }
proc update_MODELPARAM_VALUE.M1_AXI_PINGPONG_FALL_THROUGH { MODELPARAM_VALUE.M1_AXI_PINGPONG_FALL_THROUGH PARAM_VALUE.M1_AXI_PINGPONG_FALL_THROUGH } {}
proc update_PARAM_VALUE.KEEP_PARAM { PARAM_VALUE.KEEP_PARAM } {}}
    close $fp

    remove_retired_axi_pingpong_component_parameters $component_xml
    remove_retired_axi_pingpong_xgui_parameters $xgui_tcl

    set fp [open $component_xml r]
    set component_text [read $fp]
    close $fp
    set fp [open $xgui_tcl r]
    set xgui_text [read $fp]
    close $fp

    foreach name {M0_AXI_PINGPONG_STAGES M1_AXI_PINGPONG_STAGES M0_AXI_PINGPONG_FALL_THROUGH M1_AXI_PINGPONG_FALL_THROUGH} {
        if {[string first $name $component_text] >= 0 || [string first $name $xgui_text] >= 0} {
            error "Migration left stale IP-XACT or XGUI metadata for $name"
        }
    }
    foreach keep {KEEP_MODEL KEEP_PARAM} {
        if {[string first $keep $component_text] < 0} {
            error "Migration removed unrelated IP-XACT metadata: $keep"
        }
    }
    if {[string first "<xilinx:coreRevision>43</xilinx:coreRevision>" $component_text] < 0} {
        error "Migration did not advance component coreRevision"
    }
    if {[string first "KEEP_PARAM" $xgui_text] < 0} {
        error "Migration removed unrelated XGUI callback"
    }

    # Existing packaged IPs carry an old init_gui proc.  Exercise the same
    # in-place layout migration used by sync_ip so a refresh updates those
    # projects too, rather than only validating the newly generated layout.
    set legacy_layout_tcl [file join $tmp_path legacy_layout.tcl]
    set fp [open $legacy_layout_tcl w]
    puts -nonewline $fp {proc init_gui { IPINST } {
  set isa_page [ipgui::add_page $IPINST -name "ISA Features" -layout vertical]
  set PIPELINE_STAGES [ipgui::add_param $IPINST -name "PIPELINE_STAGES" -parent ${isa_page}]
}
proc update_PARAM_VALUE.XLEN { PARAM_VALUE.XLEN } {}
proc update_PARAM_VALUE.KEEP_PARAM { PARAM_VALUE.KEEP_PARAM } {}}
    close $fp

    ensure_alkaid_xgui_layout $legacy_layout_tcl
    set fp [open $legacy_layout_tcl r]
    set migrated_layout [read $fp]
    close $fp

    foreach line [list $architecture_page_line $pipeline_page_line $pipeline_param_line] {
        if {[string first $line $migrated_layout] < 0} {
            error "Existing XGUI layout migration omitted expected line: $line"
        }
    }
    foreach retired_text {{ISA Features} {${isa_page}}} {
        if {[string first $retired_text $migrated_layout] >= 0} {
            error "Existing XGUI layout migration retained obsolete ISA/Pipeline placement: $retired_text"
        }
    }
    if {[string first "proc update_PARAM_VALUE.KEEP_PARAM" $migrated_layout] < 0} {
        error "Existing XGUI layout migration removed an unrelated callback"
    }
} finally {
    file delete -force $tmp_path
}

# Crossbar 边界深度由两个独立参数控制；旧的 per-master 与 fall-through
# 参数不得再渗入 RTL、Make 或 GUI 集成路径。
foreach file {
    Makefile
    make.conf
    deps/hardware-level/src/alkaid/rtl/core/config.svh
    deps/hardware-level/src/alkaid/rtl/soc/alkaid_soc_top.sv
    deps/hardware-level/src/alkaid/rtl/subsys/axi_interconnect.sv
} {
    set fp [open [file join $repo_root $file] r]
    set text [read $fp]
    close $fp
    foreach retired {M0_AXI_PINGPONG_STAGES M1_AXI_PINGPONG_STAGES M0_AXI_PINGPONG_FALL_THROUGH M1_AXI_PINGPONG_FALL_THROUGH} {
        if {[string first $retired $text] >= 0} {
            error "Retired AXI ping-pong integration field remains in $file: $retired"
        }
    }
    foreach active {AXI_PINGPONG_MASTER_STAGES AXI_PINGPONG_SLAVE_STAGES} {
        if {[string first $active $text] < 0} {
            error "Crossbar-side FIFO integration field is missing from $file: $active"
        }
    }
}

foreach file {
    Makefile
    make.conf
    deps/hardware-level/Makefile
    deps/hardware-level/src/alkaid/rtl/core/config.svh
    deps/hardware-level/src/alkaid/rtl/soc/alkaid_soc_top.sv
} {
    set fp [open [file join $repo_root $file] r]
    set text [read $fp]
    close $fp
    if {[string first DTCM_REGISTER_RDATA $text] < 0} {
        error "DTCM_REGISTER_RDATA 未接入 $file"
    }
}

puts "PASS: custom-IP exposes only complete master/slave crossbar FIFO depths"
