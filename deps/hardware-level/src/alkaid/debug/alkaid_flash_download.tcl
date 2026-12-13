# ============================================================================
# OpenOCD Tcl Helper: Alkaid BootROM Tail (0x0001_0F80) Flash Download Mode
#
# Uses DTCM Mailbox at 0x0900_3F00 (magic 0x444C4D42 'DLMB'):
#   +0x00 magic      = 0x444C4D42
#   +0x04 cmd        = 1:ERASE_4K, 2:PROGRAM, 3:VERIFY, 4:READ_JEDEC, 5:REBOOT
#   +0x08 flash_addr = 24-bit Flash byte address
#   +0x0C mem_addr   = SRAM/DTCM staging buffer address (default 0x8000_1000)
#   +0x10 length     = transfer/erase length in bytes
#   +0x14 status     = 0:IDLE, 1:BUSY, 2:OK, 0xE1/0xE2/0xE3:ERROR
#   +0x18 result     = JEDEC ID or completed byte count
#
# Example (one-shot OpenOCD invocation):
#   openocd -f alkaid_openocd.cfg -f alkaid_flash_download.tcl \
#           -c "alkaid_flash_download build/app_alkb.bin 0x0 0x80001000 16384 1 1; shutdown"
# ============================================================================

set _ALKAID_DL_ENTRY   0x00010F80
set _ALKAID_MBOX_BASE  0x09003F00
set _ALKAID_MBOX_MAGIC 0x444C4D42
if { [info exists ::env(SOC_FLASH_APP_OFFSET)] && $::env(SOC_FLASH_APP_OFFSET) ne "" } {
    set _ALKAID_FLASH_APP_OFFSET [expr {$::env(SOC_FLASH_APP_OFFSET)}]
} else {
    set _ALKAID_FLASH_APP_OFFSET 0x00E00000
}

proc _alkaid_read_u32 {addr} {
    set val [read_memory $addr 32 1]
    return [expr {$val & 0xFFFFFFFF}]
}

proc alkaid_dl_exec {cmd flash_addr mem_addr length {timeout_ms 30000}} {
    global _ALKAID_DL_ENTRY _ALKAID_MBOX_BASE _ALKAID_MBOX_MAGIC

    halt
    mww [expr {$_ALKAID_MBOX_BASE + 0x00}] $_ALKAID_MBOX_MAGIC
    mww [expr {$_ALKAID_MBOX_BASE + 0x04}] $cmd
    mww [expr {$_ALKAID_MBOX_BASE + 0x08}] $flash_addr
    mww [expr {$_ALKAID_MBOX_BASE + 0x0C}] $mem_addr
    mww [expr {$_ALKAID_MBOX_BASE + 0x10}] $length
    mww [expr {$_ALKAID_MBOX_BASE + 0x14}] 0
    mww [expr {$_ALKAID_MBOX_BASE + 0x18}] 0

    # Ensure dcsr.ebreakm=1 (bit 15) and dcsr.step=0 (bit 2), set pc = 0x0001_0F80
    reg dcsr [expr {([lindex [reg dcsr] 2] | 0x8000) & ~0x4}]
    reg pc $_ALKAID_DL_ENTRY

    resume
    wait_halt $timeout_ms

    set status [_alkaid_read_u32 [expr {$_ALKAID_MBOX_BASE + 0x14}]]
    set result [_alkaid_read_u32 [expr {$_ALKAID_MBOX_BASE + 0x18}]]
    if {$status != 2} {
        error [format "Alkaid BootROM download cmd=%d failed: status=0x%x result=0x%08x" $cmd $status $result]
    }
    return $result
}

proc alkaid_flash_read_jedec {} {
    set jedec [alkaid_dl_exec 4 0 0 0]
    echo [format {[ALKAID-FLASH] JEDEC ID = 0x%08x} $jedec]
    return $jedec
}

proc alkaid_flash_erase_4k {flash_addr length} {
    set erase_len [expr {(($length + 4095) / 4096) * 4096}]
    if {$erase_len == 0} { set erase_len 4096 }
    echo [format {[ALKAID-FLASH] Erasing 4KB sectors: addr=0x%06x len=%d bytes} $flash_addr $erase_len]
    set res [alkaid_dl_exec 1 $flash_addr 0 $erase_len 60000]
    echo [format {[ALKAID-FLASH] Erase done (%d bytes)} $res]
    return $res
}

proc alkaid_flash_reboot {} {
    echo {[ALKAID-FLASH] Triggering ndmreset for QSPI Flash cold boot...}
    # dmcontrol (0x10): ndmreset=1, dmactive=1 -> then ndmreset=0, dmactive=1
    riscv dmi_write 0x10 0x00000003
    sleep 10
    riscv dmi_write 0x10 0x00000001
}

proc alkaid_flash_download {bin_path {flash_addr ""} {sram_buf 0x80001000} {chunk_size 16384} {verify 1} {reboot 1}} {
    global _ALKAID_FLASH_APP_OFFSET
    if {$flash_addr eq ""} { set flash_addr $_ALKAID_FLASH_APP_OFFSET }
    if {![file exists $bin_path]} {
        error "Binary file not found: $bin_path"
    }
    set total_size [file size $bin_path]
    if {$total_size <= 0} {
        error "Binary file is empty: $bin_path"
    }

    echo [format {[ALKAID-FLASH] Downloading %s (%d bytes) -> Flash 0x%06x (chunk=%d B)} \
        $bin_path $total_size $flash_addr $chunk_size]

    alkaid_flash_read_jedec
    alkaid_flash_erase_4k $flash_addr $total_size

    set fp [open $bin_path rb]
    set tmp_chunk "/tmp/alkaid_flash_chunk.bin"
    set offset 0
    while {$offset < $total_size} {
        set n [expr {$total_size - $offset}]
        if {$n > $chunk_size} { set n $chunk_size }
        set data [read $fp $n]

        set out [open $tmp_chunk wb]
        puts -nonewline $out $data
        close $out

        set cur_flash [expr {$flash_addr + $offset}]
        load_image $tmp_chunk $sram_buf bin
        set prog_res [alkaid_dl_exec 2 $cur_flash $sram_buf $n 60000]
        echo [format {[ALKAID-FLASH] Programmed 0x%06x (%d / %d bytes)} \
            $cur_flash [expr {$offset + $prog_res}] $total_size]

        if {$verify} {
            set ver_res [alkaid_dl_exec 3 $cur_flash $sram_buf $n 60000]
            if {$ver_res != $n} {
                close $fp
                file delete -force $tmp_chunk
                error [format "Verify length mismatch at 0x%06x: got %d expected %d" $cur_flash $ver_res $n]
            }
        }
        set offset [expr {$offset + $n}]
    }
    close $fp
    file delete -force $tmp_chunk

    if {$verify} {
        echo [format {[ALKAID-FLASH] Verified %d bytes bit-exact OK.} $total_size]
    }
    if {$reboot} {
        alkaid_flash_reboot
    }
    echo {[ALKAID-FLASH] Flash download complete.}
}
