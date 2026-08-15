# Marginal-timing high-fanout helper shared by the implementation run hooks.
#
# A Vivado project executes the pre-route and post-route hooks in the impl run
# directory.  Use a marker in that directory to couple the two hooks without
# introducing a design/profile-specific setting.
namespace eval ::alkaid_marginal_fanout {
    variable marker_name .alkaid_marginal_fanout_selected.tcl
    variable min_global_wns 0.0
    variable max_global_wns 0.050
    variable min_fanout 64
    variable max_fanout 256
    variable min_driver_slack 0.0
    variable max_driver_slack 0.250
}

proc ::alkaid_marginal_fanout::marker_path {} {
    variable marker_name
    return [file normalize [file join [pwd] $marker_name]]
}

proc ::alkaid_marginal_fanout::is_truthy_property {object property_name} {
    if {[lsearch -exact [list_property $object] $property_name] < 0} {
        return 0
    }
    if {[catch {set value [get_property $property_name $object]}]} {
        return 0
    }
    return [expr {[string tolower $value] in {1 true yes}}]
}

proc ::alkaid_marginal_fanout::is_protected {net cell} {
    foreach property_name {DONT_TOUCH MARK_DEBUG} {
        if {[is_truthy_property $net $property_name] ||
                [is_truthy_property $cell $property_name]} {
            return 1
        }
    }
    return 0
}

proc ::alkaid_marginal_fanout::worst_setup_slack {} {
    set paths [get_timing_paths -quiet -setup -max_paths 1]
    if {[llength $paths] != 1} {
        return ""
    }
    set slack [get_property SLACK [lindex $paths 0]]
    if {![string is double -strict $slack]} {
        return ""
    }
    return [expr {double($slack)}]
}

proc ::alkaid_marginal_fanout::all_leaf_loads_are_ram {net} {
    set loads [get_pins -quiet -leaf -of_objects $net -filter {DIRECTION == IN}]
    if {[llength $loads] == 0} {
        return 0
    }

    foreach load $loads {
        set load_cells [get_cells -quiet -of_objects $load]
        if {[llength $load_cells] != 1} {
            return 0
        }
        set ref_name [get_property REF_NAME [lindex $load_cells 0]]
        if {![regexp {^RAM} $ref_name]} {
            return 0
        }
    }
    return 1
}

proc ::alkaid_marginal_fanout::select_candidate {} {
    variable min_fanout
    variable max_fanout
    variable min_driver_slack
    variable max_driver_slack

    # Vivado reports one hierarchical alias for every RAM leaf.  Group by the
    # one output driver first, then use the driver's canonical direct net so a
    # replicated RAM array cannot bias candidate selection.
    array set seen_drivers {}
    set best_net ""
    set best_driver ""
    set best_fanout -1
    set best_driver_slack -1.0
    set best_net_name ""

    set net_filter [format {(FLAT_PIN_COUNT >= %d) && (FLAT_PIN_COUNT <= %d) && (TYPE == SIGNAL)} \
        $min_fanout $max_fanout]
    foreach alias_net [get_nets -quiet -hierarchical -filter $net_filter] {
        set drivers [get_pins -quiet -leaf -of_objects $alias_net \
            -filter {DIRECTION == OUT}]
        if {[llength $drivers] != 1} {
            continue
        }
        set driver [lindex $drivers 0]
        set driver_name [get_property NAME $driver]
        if {[info exists seen_drivers($driver_name)]} {
            continue
        }

        set driver_cells [get_cells -quiet -of_objects $driver]
        if {[llength $driver_cells] != 1} {
            continue
        }
        set driver_cell [lindex $driver_cells 0]

        # Restrict this bounded fallback to combinational RAM-address cones.
        # Register fanout is deliberately left to Vivado's normal physopt;
        # forcing a register replication can change control-set packing much
        # more broadly than a single LUT address decode.
        set ref_name [get_property REF_NAME $driver_cell]
        if {![regexp {^LUT} $ref_name]} {
            continue
        }

        set direct_nets [get_nets -quiet -of_objects $driver]
        if {[llength $direct_nets] != 1} {
            continue
        }
        set net [lindex $direct_nets 0]
        set net_name [get_property NAME $net]
        set fanout [get_property FLAT_PIN_COUNT $net]
        if {![string is integer -strict $fanout] ||
                $fanout < $min_fanout || $fanout > $max_fanout} {
            continue
        }
        if {[is_protected $net $driver_cell] || ![all_leaf_loads_are_ram $net]} {
            continue
        }

        set driver_slack [get_property SETUP_SLACK $driver]
        if {![string is double -strict $driver_slack]} {
            continue
        }
        set driver_slack [expr {double($driver_slack)}]
        if {$driver_slack < $min_driver_slack ||
                $driver_slack > $max_driver_slack} {
            continue
        }
        set seen_drivers($driver_name) 1

        # Select exactly one deterministically.  In a bounded marginal cone,
        # larger fanout offers more physical leverage; then prefer the less
        # locally critical of otherwise equal address branches so the normal
        # AggressiveExplore pass can use the newly replicated topology.
        if {$best_net eq "" || $fanout > $best_fanout ||
                ($fanout == $best_fanout && $driver_slack > $best_driver_slack) ||
                ($fanout == $best_fanout && $driver_slack == $best_driver_slack &&
                 [string compare $net_name $best_net_name] < 0)} {
            set best_net $net
            set best_driver $driver
            set best_fanout $fanout
            set best_driver_slack $driver_slack
            set best_net_name $net_name
        }
    }

    if {$best_net eq ""} {
        return ""
    }
    return [list $best_net $best_driver $best_fanout $best_driver_slack]
}

proc ::alkaid_marginal_fanout::write_marker {net driver fanout driver_slack global_wns} {
    set marker [marker_path]
    if {[catch {set channel [open $marker w]} message]} {
        puts "WARNING: marginal fanout optimization could not create $marker: $message"
        return 0
    }
    puts $channel "# Generated by vivado_alkaid_soc_marginal_fanout_pre.tcl"
    puts $channel [list set selected 1]
    puts $channel [list set net_name [get_property NAME $net]]
    puts $channel [list set driver_name [get_property NAME $driver]]
    puts $channel [list set fanout $fanout]
    puts $channel [list set driver_slack $driver_slack]
    puts $channel [list set global_wns $global_wns]
    close $channel
    return 1
}

proc ::alkaid_marginal_fanout::clear_marker {} {
    set marker [marker_path]
    if {[file exists $marker] && [catch {file delete -force $marker} message]} {
        puts "WARNING: marginal fanout optimization could not clear stale $marker: $message"
        return 0
    }
    return 1
}

proc ::alkaid_marginal_fanout::post_route_pass_count {} {
    # The managed hook stays conservative by default.  An explicit second
    # pass is useful only when a caller asks for it as part of a documented
    # implementation strategy; reject other values instead of silently
    # changing physical synthesis effort.
    if {![info exists ::env(VIVADO_MARGINAL_FANOUT_POST_PASSES)] ||
            $::env(VIVADO_MARGINAL_FANOUT_POST_PASSES) eq ""} {
        return 1
    }
    set value $::env(VIVADO_MARGINAL_FANOUT_POST_PASSES)
    if {![string is integer -strict $value] || $value < 1 || $value > 2} {
        error "VIVADO_MARGINAL_FANOUT_POST_PASSES must be an integer in 1..2 (got '$value')"
    }
    return $value
}

proc ::alkaid_marginal_fanout::run_pre_route_hook {} {
    variable min_global_wns
    variable max_global_wns

    if {![clear_marker]} {
        return
    }
    set global_wns [worst_setup_slack]
    if {$global_wns eq "" || $global_wns < $min_global_wns ||
            $global_wns > $max_global_wns} {
        puts "Marginal fanout optimization: skip pre-route replication (placed WNS=$global_wns)"
        return
    }

    set candidate [select_candidate]
    if {$candidate eq ""} {
        puts "Marginal fanout optimization: no bounded RAM-address candidate at placed WNS=$global_wns"
        return
    }
    lassign $candidate net driver fanout driver_slack

    if {[catch {phys_opt_design -force_replication_on_nets $net} message]} {
        puts "WARNING: marginal fanout optimization skipped [get_property NAME $net]: $message"
        return
    }
    if {![write_marker $net $driver $fanout $driver_slack $global_wns]} {
        return
    }
    puts "Marginal fanout optimization: replicated [get_property NAME $net] (fanout=$fanout, driver_slack=$driver_slack, placed_WNS=$global_wns)"
}

proc ::alkaid_marginal_fanout::run_post_route_hook {} {
    set marker [marker_path]
    if {![file exists $marker]} {
        puts "Marginal fanout optimization: skip post-route AggressiveFanoutOpt (no pre-route replication marker)"
        return
    }

    if {[catch {namespace eval ::alkaid_marginal_fanout [list source $marker]} message]} {
        puts "WARNING: marginal fanout optimization ignored unreadable marker $marker: $message"
        return
    }
    if {![info exists ::alkaid_marginal_fanout::selected] ||
            !$::alkaid_marginal_fanout::selected} {
        puts "Marginal fanout optimization: skip post-route AggressiveFanoutOpt (marker is not selected)"
        return
    }

    set pass_count [post_route_pass_count]
    for {set pass 1} {$pass <= $pass_count} {incr pass} {
        if {[catch {phys_opt_design -directive AggressiveFanoutOpt} message]} {
            puts "WARNING: marginal fanout optimization post-route pass $pass/$pass_count failed: $message"
            return
        }
        puts "Marginal fanout optimization: completed post-route AggressiveFanoutOpt pass $pass/$pass_count for $::alkaid_marginal_fanout::net_name"
    }
}
