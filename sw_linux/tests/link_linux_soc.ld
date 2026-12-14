OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 128M
}

SECTIONS
{
  . = 0x80000000;

  .text.init : ALIGN(4)
  {
    *(.text.init)
  } > RAM

  .text : ALIGN(4)
  {
    *(.text .text.*)
  } > RAM

  .rodata : ALIGN(16)
  {
    *(.rodata .rodata.*)
    *(.srodata .srodata.*)
  } > RAM

  .tohost : ALIGN(0x1000)
  {
    *(.tohost)
  } > RAM

  .data : ALIGN(0x1000)
  {
    *(.data .data.*)
    *(.sdata .sdata.*)
  } > RAM

  .page_table (NOLOAD) : ALIGN(0x1000)
  {
    __pt_start = .;
    *(.page_table)
    __pt_end = .;
  } > RAM

  .test_pages (NOLOAD) : ALIGN(0x4000)
  {
    __test_pages_start = .;
    *(.test_pages)
    __test_pages_end = .;
  } > RAM

  .bss (NOLOAD) : ALIGN(16)
  {
    __bss_start = .;
    *(.sbss .sbss.*)
    *(.bss .bss.*)
    *(COMMON)
    __bss_end = .;
  } > RAM

  . = ALIGN(16);
  . += 0x10000;
  __stack_top = .;
  _end = .;
}
