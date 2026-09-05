# Shared IP-XACT/BD support for the optional external NPU AXI interfaces.
# No accelerator RTL is instantiated here.  Both buses are live top-level
# interfaces in enabled synthesis, not tied-off placeholders.
proc alkaid_npu_axi_signals {} {
    return {
        {AWID 8 req}
        {AWADDR 64 req}
        {AWLEN 8 req}
        {AWSIZE 3 req}
        {AWBURST 2 req}
        {AWLOCK 1 req}
        {AWCACHE 4 req}
        {AWPROT 3 req}
        {AWQOS 4 req}
        {AWVALID 1 req}
        {AWREADY 1 rsp}
        {WDATA 64 req}
        {WSTRB 8 req}
        {WLAST 1 req}
        {WVALID 1 req}
        {WREADY 1 rsp}
        {BID 8 rsp}
        {BRESP 2 rsp}
        {BVALID 1 rsp}
        {BREADY 1 req}
        {ARID 8 req}
        {ARADDR 64 req}
        {ARLEN 8 req}
        {ARSIZE 3 req}
        {ARBURST 2 req}
        {ARLOCK 1 req}
        {ARCACHE 4 req}
        {ARPROT 3 req}
        {ARQOS 4 req}
        {ARVALID 1 req}
        {ARREADY 1 rsp}
        {RID 8 rsp}
        {RDATA 64 rsp}
        {RRESP 2 rsp}
        {RLAST 1 rsp}
        {RVALID 1 rsp}
        {RREADY 1 req}
    }
}

proc ensure_alkaid_npu_component_ports {component_xml} {
    set core [ipx::open_core $component_xml]
    set dependency {spirit:decode(id('MODELPARAM_VALUE.ENABLE_NPU_AXI')) = 1}
    foreach {name mode} {NPU_DMA_AXI slave NPU_CTRL_AXI master} {
        set bus [ipx::get_bus_interfaces $name -of_objects $core]
        if {[llength $bus] == 0} { set bus [ipx::add_bus_interface $name $core] }
        set_property bus_type_vlnv xilinx.com:interface:aximm:1.0 $bus
        set_property abstraction_type_vlnv xilinx.com:interface:aximm_rtl:1.0 $bus
        set_property interface_mode $mode $bus
        set_property enablement_dependency $dependency $bus
        foreach spec [alkaid_npu_axi_signals] {
            lassign $spec signal bits flow
            set physical ${name}_${signal}
            set port [ipx::get_ports $physical -of_objects $core]
            if {[llength $port] == 0} { set port [ipx::add_port $physical $core] }
            set direction out
            if {($mode eq "slave" && $flow eq "req") ||
                ($mode eq "master" && $flow eq "rsp")} { set direction in }
            set_property direction $direction $port
            if {$bits > 1} {
                set_property size_left [expr {$bits - 1}] $port
                set_property size_right 0 $port
            }
            set_property enablement_dependency $dependency $port
            set mapping [ipx::get_port_maps $signal -of_objects $bus]
            if {[llength $mapping] == 0} { set mapping [ipx::add_port_map $signal $bus] }
            set_property physical_name $physical $mapping
        }
        foreach {key value} {PROTOCOL AXI4 DATA_WIDTH 64 ADDR_WIDTH 64 ID_WIDTH 8} {
            set parameter [ipx::get_bus_parameters $key -of_objects $bus]
            if {[llength $parameter] == 0} { set parameter [ipx::add_bus_parameter $key $bus] }
            set_property value $value $parameter
        }
    }
    set dma_map [ipx::get_memory_maps NPU_DMA_DTCM -of_objects $core]
    if {[llength $dma_map] == 0} { set dma_map [ipx::add_memory_map NPU_DMA_DTCM $core] }
    set block [ipx::get_address_blocks DTCM -of_objects $dma_map]
    if {[llength $block] == 0} { set block [ipx::add_address_block DTCM $dma_map] }
    # This advertises the existing DTCM DMA target only.  The fabric does not
    # offer external DDR or arbitrary-target routing on M2.
    set_property base_address 2148532224 $block
    set_property range 65536 $block
    set_property width 64 $block
    set_property usage memory $block
    set_property slave_memory_map_ref NPU_DMA_DTCM [ipx::get_bus_interfaces NPU_DMA_AXI -of_objects $core]
    set ctrl_space [ipx::get_address_spaces NPU_CTRL -of_objects $core]
    if {[llength $ctrl_space] == 0} { set ctrl_space [ipx::add_address_space NPU_CTRL $core] }
    set_property range 18446744073709551616 $ctrl_space
    set_property width 64 $ctrl_space
    set_property master_address_space_ref NPU_CTRL [ipx::get_bus_interfaces NPU_CTRL_AXI -of_objects $core]
    foreach bus [ipx::get_bus_interfaces -of_objects $core] {
        if {[get_property bus_type_vlnv $bus] ne "xilinx.com:signal:clock:1.0"} { continue }
        set association [ipx::get_bus_parameters ASSOCIATED_BUSIF -of_objects $bus]
        if {[llength $association] == 0} { set association [ipx::add_bus_parameter ASSOCIATED_BUSIF $bus] }
        set names [split [get_property value $association] :]
        foreach name {NPU_DMA_AXI NPU_CTRL_AXI} {
            if {$name ni $names} { lappend names $name }
        }
        set_property value [join $names :] $association
    }
    ipx::save_core $core
    ipx::unload_core $core
}

proc externalize_alkaid_npu_interfaces {cell core_clk_mhz} {
    if {![get_property CONFIG.ENABLE_NPU_AXI $cell]} { return }
    foreach name {NPU_DMA_AXI NPU_CTRL_AXI} {
        set pin [get_bd_intf_pins -quiet ${cell}/${name}]
        if {[llength $pin] != 1} { error "Enabled NPU interface missing: ${cell}/${name}" }
        if {[llength [get_bd_intf_ports -quiet $name]] == 0} {
            # Vivado returns a status value from make_bd_intf_pins_external,
            # rather than the newly-created interface object.  Discover the
            # single new object after the call before renaming it.
            set old_ports [get_bd_intf_ports -quiet *]
            make_bd_intf_pins_external $pin
            set port {}
            foreach candidate [get_bd_intf_ports -quiet *] {
                if {[lsearch -exact $old_ports $candidate] < 0} {
                    lappend port $candidate
                }
            }
            if {[llength $port] != 1} {
                error "Could not identify external NPU interface created for ${cell}/${name}: $port"
            }
            set_property name $name $port
        }
        # `FREQ_HZ` on an external AXI interface is derived from its
        # associated clock and is read-only in Vivado.  The association below
        # supplies the frequency without attempting to override it.
    }
    foreach {name type pin} {npu_axi_clk clk clk npu_axi_resetn rst rst_n} {
        if {[llength [get_bd_ports -quiet $name]] == 0} {
            set port [create_bd_port -dir O -type $type $name]
            connect_bd_net $port [get_bd_pins ${cell}/${pin}]
        }
    }
    set_property CONFIG.ASSOCIATED_BUSIF {NPU_DMA_AXI:NPU_CTRL_AXI} [get_bd_ports npu_axi_clk]
    set_property CONFIG.ASSOCIATED_RESET npu_axi_resetn [get_bd_ports npu_axi_clk]
    set_property CONFIG.FREQ_HZ [expr {int(round($core_clk_mhz * 1000000.0))}] [get_bd_ports npu_axi_clk]
    set_property CONFIG.POLARITY ACTIVE_LOW [get_bd_ports npu_axi_resetn]
}

proc assign_alkaid_npu_interface_addresses {cell} {
    if {![get_property CONFIG.ENABLE_NPU_AXI $cell]} { return }

    # The attachment exposes only these two pre-existing apertures.  Register
    # them in Address Editor even while the external NPU RTL is absent, so an
    # exported interface has a deterministic DMA and control address contract.
    set cell_name [get_property NAME $cell]
    foreach spec [list \
        [list NPU_DMA_AXI ${cell_name}/NPU_DMA_DTCM/DTCM 0x80100000 0x00010000] \
        [list ${cell_name}/NPU_CTRL NPU_CTRL_AXI/Reg 0x90000000 0x01000000]] {
        lassign $spec space_name target_name offset range
        set space [get_bd_addr_spaces -quiet $space_name]
        set target [get_bd_addr_segs -quiet $target_name]
        if {[llength $space] != 1 || [llength $target] != 1} {
            error "NPU address assignment requires one space '$space_name' and target '$target_name'"
        }
        set assignment [get_bd_addr_segs -quiet -of_objects $space]
        if {[llength $assignment] == 0} {
            assign_bd_address -offset $offset -range $range \
                -target_address_space $space $target
        } elseif {[llength $assignment] == 1} {
            set_property offset $offset $assignment
            set_property range $range $assignment
        } else {
            error "NPU address space '$space_name' has unexpected assignments: $assignment"
        }
    }
}

proc constrain_alkaid_npu_interfaces {project_path cell} {
    if {![get_property CONFIG.ENABLE_NPU_AXI $cell]} { return }
    set xdc_dir [file join [file dirname $project_path] rv_test.srcs constrs_1 new]
    file mkdir $xdc_dir
    set xdc_path [file join $xdc_dir alkaid_npu_boundary.xdc]
    set fp [open $xdc_path w]
    puts $fp {# External synchronous NPU interface timing budget: 0.5 ns each side.}
    puts $fp {# The exported clock is the SoC clock; no second/false clock domain.}
    puts $fp {set npu_clock [get_clocks -of_objects [get_ports npu_axi_clk]]}
    puts $fp {set npu_inputs [get_ports -filter {DIRECTION == IN} {NPU_DMA_AXI_* NPU_CTRL_AXI_*}]}
    puts $fp {set npu_outputs [get_ports -filter {DIRECTION == OUT} {NPU_DMA_AXI_* NPU_CTRL_AXI_*}]}
    puts $fp {set_input_delay -clock $npu_clock -max 0.5 $npu_inputs}
    puts $fp {set_input_delay -clock $npu_clock -min 0.0 $npu_inputs}
    puts $fp {set_output_delay -clock $npu_clock -max 0.5 $npu_outputs}
    puts $fp {set_output_delay -clock $npu_clock -min 0.0 $npu_outputs}
    close $fp
    if {[llength [get_files -quiet $xdc_path]] == 0} {
        add_files -fileset constrs_1 -norecurse $xdc_path
    }
    set_property PROCESSING_ORDER LATE [get_files $xdc_path]
}
