OUTPUT_ARCH( "riscv" )
ENTRY( _bootrom_start )

MEMORY
{
    rom (rx) : ORIGIN = 0x00010000, LENGTH = 4K
}

SECTIONS
{
    .text :
    {
        KEEP(*(.text.init))
        *(.text .text.*)
        *(.rodata .rodata.* .srodata .srodata.*)
        . = ALIGN(4);
    } > rom

    ASSERT(. <= ORIGIN(rom) + LENGTH(rom), "BootROM exceeds 4KB limit!")

    /DISCARD/ :
    {
        *(.eh_frame*)
        *(.comment)
        *(.note*)
        *(.riscv.attributes)
    }
}
