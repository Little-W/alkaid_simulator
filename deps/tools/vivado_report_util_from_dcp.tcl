set dcp_path [lindex $argv 0]
if {$dcp_path eq ""} {
    error "DCP path is required"
}

set report_path [lindex $argv 1]
if {$report_path eq ""} {
    set report_path "[file rootname $dcp_path]_util_hier.rpt"
}

open_checkpoint $dcp_path
report_utilization -hierarchical -file $report_path
puts "Hierarchical utilization report: $report_path"
close_project
