open_hw_manager
connect_hw_server
open_hw_target
puts "Connected hardware devices:"
foreach dev [get_hw_devices] {
    puts "  $dev PART=[get_property PART $dev]"
}
