/*
 * Minimal M-mode bare-metal startup (crt0.S) for Alkaid P8 RV64IMAC verification
 *
 * Memory Map:
 *   RAM:     0x8000_0000 .. 0x801F_FFFF (2 MB, reset PC = 0x8000_0000)
 *   Stack:   sp = 0x801F_0000
 *   UART TX: 0x1000_0000
 *   tohost:  0x1000_0008 (1 = PASS; (code << 1) | 1 = FAIL)
 */

    .section .text.init, "ax", @progbits
    .global _start
    .global _default_trap_handler
    .global _exit_tohost

_start:
    /* Disable machine interrupts */
    csrw    mie, zero
    csrw    mstatus, zero

    /* Initialize global pointer (disable relaxation around gp load) */
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop

    /* Set stack pointer to 0x801F_0000 */
    li      sp, 0x801F0000

    /* Install default trap handler in mtvec (Direct mode, 4-byte aligned) */
    la      t0, _default_trap_handler
    csrw    mtvec, t0

    /* Zero .bss section (8-byte aligned by link.ld) */
    la      t0, __bss_start
    la      t1, __bss_end
1:
    bgeu    t0, t1, 2f
    sd      zero, 0(t0)
    addi    t0, t0, 8
    j       1b
2:

    /* Call main(argc=0, argv=NULL) */
    li      a0, 0
    li      a1, 0
    call    main

    /* Encode main() return value into tohost protocol:
     *   a0 == 0 -> write 1 (PASS)
     *   a0 != 0 -> write (a0 << 1) | 1 (FAIL)
     */
    slli    a0, a0, 1
    ori     a0, a0, 1

_exit_tohost:
    li      t0, 0x10000008
    sd      a0, 0(t0)
3:
    j       3b

    .balign 4
_default_trap_handler:
    li      t0, 0x10000008
    li      t1, 0xDEAD
    sd      t1, 0(t0)
4:
    j       4b
