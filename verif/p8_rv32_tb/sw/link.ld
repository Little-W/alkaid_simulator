OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 2M
}

/* Memory-mapped I/O addresses (matching verif/p8_tb/sw/link.ld) */
PROVIDE(_uart_tx_addr = 0x10000000);
PROVIDE(_tohost_addr  = 0x10000008);

/* Stack top inside 2 MB RAM (0x8000_0000 .. 0x801F_FFFF) */
PROVIDE(_stack_top    = 0x801F0000);

SECTIONS
{
    . = ORIGIN(RAM);

    .text.init : ALIGN(4)
    {
        KEEP(*(.text.init))
        KEEP(*(.text.init.*))
    } > RAM

    .text : ALIGN(4)
    {
        *(.text .text.*)
        *(.gnu.linkonce.t.*)
    } > RAM

    .rodata : ALIGN(4)
    {
        *(.rodata .rodata.*)
        *(.gnu.linkonce.r.*)
    } > RAM

    .srodata : ALIGN(4)
    {
        *(.srodata .srodata.*)
    } > RAM

    .data : ALIGN(4)
    {
        __data_start = .;
        *(.data .data.*)
        *(.gnu.linkonce.d.*)
    } > RAM

    .sdata : ALIGN(4)
    {
        PROVIDE(__global_pointer$ = . + 0x800);
        *(.sdata .sdata.*)
        *(.gnu.linkonce.s.*)
        __data_end = .;
    } > RAM

    .bss (NOLOAD) : ALIGN(4)
    {
        __bss_start = .;
        *(.sbss .sbss.*)
        *(.gnu.linkonce.sb.*)
        *(.bss .bss.*)
        *(.gnu.linkonce.b.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > RAM

    _end = .;
    PROVIDE(end = .);

    /DISCARD/ :
    {
        *(.eh_frame*)
        *(.comment)
        *(.note*)
    }
}
