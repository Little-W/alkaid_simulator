# Pre-route hook: make a single bounded high-fanout RAM-address topology
# available to the project's existing AggressiveExplore physical optimization.
set alkaid_marginal_fanout_common [file join [file dirname [file normalize [info script]]] \
    vivado_alkaid_soc_marginal_fanout_common.tcl]
if {[catch {source $alkaid_marginal_fanout_common} message]} {
    puts "WARNING: marginal fanout optimization disabled: could not source $alkaid_marginal_fanout_common: $message"
    return
}
if {[catch {::alkaid_marginal_fanout::run_pre_route_hook} message]} {
    puts "WARNING: marginal fanout optimization pre-route hook failed safely: $message"
}
