.section .text.init, "ax"
.globl _bootrom_start
.type _bootrom_start, @function

_bootrom_start:
    /* Set stack pointer to top of 16KB DTCM (0x0900_0000 + 16K = 0x0900_4000) */
    li      sp, 0x09004000
    call    bootrom_main

_bootrom_halt:
    j       _bootrom_halt
