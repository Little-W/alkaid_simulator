OUTPUT_ARCH( "riscv" )
ENTRY(_start)

MEMORY
{
  itcm (rxai!w) : ORIGIN = 0x08000000, LENGTH = 128K
  dtcm (wxa!ri) : ORIGIN = 0x09000000, LENGTH = 64K
  sram (rwx)    : ORIGIN = 0x80000000, LENGTH = 256K
}

SECTIONS
{
  __stack_size = DEFINED(__stack_size) ? __stack_size : 4K;

  .init :
  {
    KEEP (*(SORT_NONE(.init)))
  } >itcm AT>itcm

  .text :
  {
    *(.itcm.text .itcm.text.*)
    *(.text.unlikely .text.unlikely.*)
    *(.text.startup .text.startup.*)
    *(EXCLUDE_FILE(*xprintf*.o) .text EXCLUDE_FILE(*xprintf*.o) .text.*)
    *(.gnu.linkonce.t.*)

    /* section information for utest */
    . = ALIGN(8);
    PROVIDE(__rt_utest_tc_tab_start = .);
    KEEP(*(UtestTcTab))
    PROVIDE(__rt_utest_tc_tab_end = .);

    /* section information for finsh shell */
    . = ALIGN(8);
    __fsymtab_start = .;
    KEEP(*(FSymTab))
    __fsymtab_end = .;
    . = ALIGN(8);
    __vsymtab_start = .;
    KEEP(*(VSymTab))
    __vsymtab_end = .;
    . = ALIGN(8);

    /* section information for initial. */
    . = ALIGN(8);
    __rt_init_start = .;
    KEEP(*(SORT(.rti_fn*)))
    __rt_init_end = .;
    . = ALIGN(8);

    /* section information for modules */
    . = ALIGN(8);
    __rtmsymtab_start = .;
    KEEP(*(RTMSymTab))
    __rtmsymtab_end = .;
  } >itcm AT>itcm

  .itcm.rodata :
  {
    . = ALIGN(8);
    *(.itcm.rodata .itcm.rodata.*)
    . = ALIGN(8);
  } >itcm AT>itcm

  . = ALIGN(8);

  PROVIDE (__etext = .);
  PROVIDE (_etext = .);
  PROVIDE (etext = .);

  .preinit_array :
  {
    PROVIDE_HIDDEN (__preinit_array_start = .);
    KEEP (*(.preinit_array))
    PROVIDE_HIDDEN (__preinit_array_end = .);
  } >itcm AT>itcm

  .init_array :
  {
    PROVIDE_HIDDEN (__init_array_start = .);
    KEEP (*(SORT_BY_INIT_PRIORITY(.init_array.*) SORT_BY_INIT_PRIORITY(.ctors.*)))
    KEEP (*(.init_array EXCLUDE_FILE (*crtbegin.o *crtbegin?.o *crtend.o *crtend?.o ) .ctors))
    PROVIDE_HIDDEN (__init_array_end = .);
  } >itcm AT>itcm

  .fini_array :
  {
    PROVIDE_HIDDEN (__fini_array_start = .);
    KEEP (*(SORT_BY_INIT_PRIORITY(.fini_array.*) SORT_BY_INIT_PRIORITY(.dtors.*)))
    KEEP (*(.fini_array EXCLUDE_FILE (*crtbegin.o *crtbegin?.o *crtend.o *crtend?.o ) .dtors))
    PROVIDE_HIDDEN (__fini_array_end = .);
  } >itcm AT>itcm

  .ctors :
  {
    KEEP (*crtbegin.o(.ctors))
    KEEP (*crtbegin?.o(.ctors))
    KEEP (*(EXCLUDE_FILE (*crtend.o *crtend?.o ) .ctors))
    KEEP (*(SORT(.ctors.*)))
    KEEP (*(.ctors))
  } >itcm AT>itcm

  .dtors :
  {
    KEEP (*crtbegin.o(.dtors))
    KEEP (*crtbegin?.o(.dtors))
    KEEP (*(EXCLUDE_FILE (*crtend.o *crtend?.o ) .dtors))
    KEEP (*(SORT(.dtors.*)))
    KEEP (*(.dtors))
  } >itcm AT>itcm

  .dalign :
  {
    . = ALIGN(8);
    PROVIDE( _data = . );
  } >dtcm AT>dtcm

  .data :
  {
    *(.rdata)
    *(.rodata .rodata.*)
    *(.gnu.linkonce.r.*)
    *(.dtcm.data .dtcm.data.*)
    *(.data .data.*)
    *(.gnu.linkonce.d.*)
    . = ALIGN(8);
    PROVIDE( __global_pointer$ = . + 0x800 );
    *(.sdata .sdata.*)
    *(.gnu.linkonce.s.*)
    . = ALIGN(8);
    *(.srodata.cst16)
    *(.srodata.cst8)
    *(.srodata.cst4)
    *(.srodata.cst2)
    *(.srodata .srodata.*)
    . = ALIGN(8);
  } >dtcm AT>dtcm

  PROVIDE( _data_lma = LOADADDR(.data) );
  PROVIDE( _edata = . );
  PROVIDE( edata = . );

  PROVIDE( _fbss = . );
  PROVIDE( __bss_start = . );
  .bss (NOLOAD) :
  {
    *(.dtcm.bss .dtcm.bss.*)
    *(.sbss*)
    *(.gnu.linkonce.sb.*)
    *(.bss .bss.*)
    *(.gnu.linkonce.b.*)
    *(COMMON)
    . = ALIGN(8);
  } >dtcm

  . = ALIGN(8);
  PROVIDE( _end = . );
  PROVIDE( end = . );

  .stack (NOLOAD) :
  {
    . = ALIGN(16);
    PROVIDE( __stack_bottom = . );
    . = . + __stack_size;
    PROVIDE( _sp = ORIGIN(dtcm) + LENGTH(dtcm) );
    __stack_top = _sp;
    PROVIDE( __rt_rvstack = _sp );
  } >dtcm

  /* ---- On-Chip Main SRAM (0x80000000, 256KB) ---- */
  .sram.text :
  {
    . = ALIGN(8);
    *(.sram.text .sram.text.*)
    *xprintf*.o(.text .text.*)
    . = ALIGN(8);
  } >sram AT>sram

  .sram.rodata :
  {
    . = ALIGN(8);
    *(.sram.rodata .sram.rodata.*)
    . = ALIGN(8);
  } >sram AT>sram

  .tohost (NOLOAD) :
  {
    . = ALIGN(64);
    KEEP(*(.tohost .tohost.*))
    KEEP(*(.fromhost .fromhost.*))
    . = ALIGN(64);
  } >sram

  .sram.data :
  {
    . = ALIGN(8);
    *(.sram.data .sram.data.*)
    . = ALIGN(8);
  } >sram AT>sram

  .sram.bss (NOLOAD) :
  {
    . = ALIGN(8);
    PROVIDE( __sram_bss_start = . );
    *(.sram.bss .sram.bss.*)
    . = ALIGN(8);
    PROVIDE( _sram_bss_end = . );
  } >sram

  .heap (NOLOAD) :
  {
    . = ALIGN(8);
    PROVIDE( _heap_start = . );
    . = . + 16K;
    PROVIDE( _heap_end = . );
  } >sram
}
