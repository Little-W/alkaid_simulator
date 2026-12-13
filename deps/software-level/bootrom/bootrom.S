.section .text.init, "ax"
.globl _bootrom_start
.type _bootrom_start, @function

_bootrom_start:
    /* Set stack pointer to top of 16KB DTCM (0x0900_0000 + 16K = 0x0900_4000) */
    li      sp, 0x09004000
    call    bootrom_main

_bootrom_halt:
    j       _bootrom_halt

/* ============================================================================
 * BootROM 尾部 JTAG Flash 下载模式固定入口 (0x0001_0F80)
 * 堆栈设置在 DTCM 邮箱区 (0x0900_3F00) 下方，执行完成后通过 ebreak 回到 JTAG 暂停态
 * ============================================================================ */
.section .download_entry, "ax"
.globl _bootrom_download_entry
.type _bootrom_download_entry, @function

_bootrom_download_entry:
    li      sp, 0x09003F00
    call    bootrom_download_main
_bootrom_download_done:
    ebreak
    j       _bootrom_download_done
