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

    ASSERT(. <= ORIGIN(rom) + 0x0F80, "BootROM .text overlaps tail download entry (0x00010F80)!")

    /* 固定尾部下载模式入口地址：0x0001_0F80（供 JTAG 调试器直接跳转进入 Flash 烧录模式） */
    .download_entry 0x00010F80 :
    {
        KEEP(*(.download_entry))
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
