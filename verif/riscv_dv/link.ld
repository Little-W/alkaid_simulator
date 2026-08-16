OUTPUT_ARCH("riscv")
ENTRY(_start)

/*
 * Alkaid has physically separate instruction and data TCMs.  Keeping the
 * sections separated here makes one ELF usable by Spike and by the RTL memory
 * splitter without copying data through a startup routine.
 */
MEMORY
{
  ITCM (rx)  : ORIGIN = 0x80000000, LENGTH = 128K
  DTCM (rwx) : ORIGIN = 0x80100000, LENGTH = 64K
}

SECTIONS
{
  .text : ALIGN(4)
  {
    *(.text.init)
    *(.text .text.*)
  } > ITCM

  .tohost : ALIGN(64)
  {
    *(.tohost)
  } > DTCM

  .page_table : ALIGN(4096)
  {
    *(.page_table)
  } > DTCM

  .data : ALIGN(16)
  {
    *(.rodata .rodata.*)
    *(.srodata .srodata.*)
    *(.data .data.*)
    *(.sdata .sdata.*)
  } > DTCM

  .user_stack : ALIGN(16)
  {
    *(.user_stack)
  } > DTCM

  .kernel_data : ALIGN(16)
  {
    *(.kernel_data)
  } > DTCM

  .kernel_stack : ALIGN(16)
  {
    *(.kernel_stack)
  } > DTCM

  .bss (NOLOAD) : ALIGN(16)
  {
    __bss_start = .;
    *(.sbss .sbss.*)
    *(.bss .bss.*)
    *(COMMON)
    __bss_end = .;
  } > DTCM

  _end = .;
  __stack_top = ORIGIN(DTCM) + LENGTH(DTCM) - 16;

  ASSERT(SIZEOF(.text) <= LENGTH(ITCM), "riscv-dv program exceeds ITCM")
  ASSERT((_end - ORIGIN(DTCM)) <= LENGTH(DTCM),
         "riscv-dv data exceeds DTCM")
}
