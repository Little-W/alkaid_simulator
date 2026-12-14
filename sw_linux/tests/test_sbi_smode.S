/*
 * Phase 3 Minimal S-Mode SBI Verification Payload (loaded at 0x8020_0000)
 *
 * OpenSBI (FW_JUMP_ADDR=0x80200000) jumps here in S-mode with:
 *   a0 = hartid
 *   a1 = FDT/DTB physical address
 *
 * Verifies:
 *  1. SBI DBCN console putchar (eid=0x4442434E, fid=2) printing "ALKAID S-MODE SBI PASS\n"
 *     (with automatic fallback to legacy eid=0x01 if DBCN is unavailable)
 *  2. SBI Legacy console putchar probe (eid=0x01)
 *  3. Reading `time` CSR in S-mode
 *  4. SBI TIME extension `sbi_set_timer` (eid=0x54494D45, fid=0) + Supervisor Timer IRQ
 *  5. Clean exit via tohost=1 and SBI SRST shutdown (eid=0x53525354, fid=0)
 */

#include "test_macros.h"

#define SBI_EXT_LEGACY_PUTCHAR  0x01
#define SBI_EXT_BASE            0x10
#define SBI_EXT_TIME            0x54494D45
#define SBI_EXT_SRST            0x53525354
#define SBI_EXT_DBCN            0x4442434E
#define SBI_FID_DBCN_WRITE_BYTE 2

    .section .text.init, "ax", @progbits
    .option norvc
    .align 2
    .globl _start
_start:
    mv s0, a0                      /* save hartid */
    mv s1, a1                      /* save dtb_addr */
    la sp, __stack_top

    /* 1. Print banner via SBI DBCN (with legacy fallback) */
    la a0, msg_banner
    call sbi_puts

    /* 2. Probe & test SBI Legacy putchar (eid=0x01) if supported */
    li a7, SBI_EXT_BASE
    li a6, 3                       /* sbi_probe_extension */
    li a0, SBI_EXT_LEGACY_PUTCHAR
    ecall
    bnez a0, skip_legacy           /* error */
    beqz a1, skip_legacy           /* not available */
    la a0, msg_legacy
    call sbi_puts_legacy
skip_legacy:

    /* 3. Read time CSR and verify it is readable in S-mode */
    csrr s2, time

    /* 4. Test sbi_set_timer + Supervisor Timer Interrupt */
    li s3, 0                       /* timer IRQ received flag */
    la t0, s_timer_handler
    csrw stvec, t0

    /* Enable STIE in sie and SIE in sstatus */
    li t0, MIP_STIP
    csrs sie, t0
    li t0, MSTATUS_SIE
    csrs sstatus, t0

    /* Schedule timer interrupt at time + 10000 ticks */
    csrr a0, time
    li t1, 10000
    add a0, a0, t1
    li a7, SBI_EXT_TIME
    li a6, 0                       /* sbi_set_timer */
    ecall
    bnez a0, sbi_fail

    /* Wait for Supervisor Timer Interrupt */
wait_timer:
    beqz s3, wait_timer

    /* Disable interrupts */
    li t0, MSTATUS_SIE
    csrc sstatus, t0

    la a0, msg_timer_ok
    call sbi_puts

    /* 5. Clean completion: write tohost=1 and invoke SBI SRST shutdown */
    li t0, 1
    la t1, tohost
    sd t0, 0(t1)

    li a7, SBI_EXT_SRST
    li a6, 0                       /* sbi_system_reset */
    li a0, 0                       /* SHUTDOWN */
    li a1, 0                       /* NO_REASON */
    ecall

halt_loop:
    wfi
    j halt_loop

sbi_fail:
    la a0, msg_fail
    call sbi_puts
    li t0, 3
    la t1, tohost
    sd t0, 0(t1)
    li a7, SBI_EXT_SRST
    li a6, 0
    li a0, 0
    li a1, 1                       /* SYSTEM_FAILURE */
    ecall
    j halt_loop

/* Print null-terminated string in a0 using DBCN (fallback to legacy 0x01) */
sbi_puts:
    mv t2, a0
1:  lbu t3, 0(t2)
    beqz t3, 2f
    mv a0, t3
    li a7, SBI_EXT_DBCN
    li a6, SBI_FID_DBCN_WRITE_BYTE
    ecall
    beqz a0, 3f
    /* Fallback to legacy console putchar */
    mv a0, t3
    li a7, SBI_EXT_LEGACY_PUTCHAR
    li a6, 0
    ecall
3:  addi t2, t2, 1
    j 1b
2:  ret

/* Print null-terminated string in a0 using Legacy eid=0x01 */
sbi_puts_legacy:
    mv t2, a0
1:  lbu t3, 0(t2)
    beqz t3, 2f
    mv a0, t3
    li a7, SBI_EXT_LEGACY_PUTCHAR
    li a6, 0
    ecall
    addi t2, t2, 1
    j 1b
2:  ret

    .align 4
s_timer_handler:
    csrr t0, scause
    li t1, 1
    slli t1, t1, 63
    ori t1, t1, 5                  /* Supervisor Timer Interrupt = (1<<63) | 5 */
    bne t0, t1, sbi_fail

    /* Clear timer by setting next event to infinity */
    li a0, -1
    li a7, SBI_EXT_TIME
    li a6, 0
    ecall

    li s3, 1
    sret

    .section .rodata, "a", @progbits
msg_banner:
    .asciz "ALKAID S-MODE SBI PASS\n"
msg_legacy:
    .asciz "ALKAID LEGACY SBI PUTCHAR OK\n"
msg_timer_ok:
    .asciz "ALKAID SBI TIMER IRQ PASS\n"
msg_fail:
    .asciz "ALKAID S-MODE SBI FAIL\n"

    .section .tohost, "aw", @progbits
    .align 6
    .globl tohost
tohost:
    .dword 0
    .globl fromhost
fromhost:
    .dword 0
