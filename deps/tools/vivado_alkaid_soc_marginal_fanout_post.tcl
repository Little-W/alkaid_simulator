# Post-route hook: only run the extra fanout pass when the matching pre-route
# hook actually replicated a bounded high-fanout RAM-address net.
set alkaid_marginal_fanout_common [file join [file dirname [file normalize [info script]]] \
    vivado_alkaid_soc_marginal_fanout_common.tcl]
if {[catch {source $alkaid_marginal_fanout_common} message]} {
    puts "WARNING: marginal fanout optimization disabled: could not source $alkaid_marginal_fanout_common: $message"
    return
}
if {[catch {::alkaid_marginal_fanout::run_post_route_hook} message]} {
    puts "WARNING: marginal fanout optimization post-route hook failed safely: $message"
}
