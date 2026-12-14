OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  RAM (rwx) : ORIGIN = 0x80200000, LENGTH = 16M
}

SECTIONS
{
  . = 0x80200000;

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

  .data : ALIGN(16)
  {
    *(.data .data.*)
    *(.sdata .sdata.*)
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
  . += 0x4000;
  __stack_top = .;
  _end = .;
}
