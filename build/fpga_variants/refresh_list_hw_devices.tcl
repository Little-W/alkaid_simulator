catch {close_hw_target}
catch {disconnect_hw_server}
open_hw_manager
connect_hw_server -url localhost:3121
puts "Hardware targets:"
foreach target [get_hw_targets] {
    puts "  $target"
}
set targets [get_hw_targets]
if {[llength $targets] == 0} {
    error "No hardware targets found"
}
current_hw_target [lindex $targets 0]
open_hw_target
refresh_hw_device [get_hw_devices]
puts "Connected hardware devices:"
foreach dev [get_hw_devices] {
    puts "  $dev PART=[get_property PART $dev]"
}
