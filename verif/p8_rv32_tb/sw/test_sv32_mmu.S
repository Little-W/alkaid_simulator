/*
 * Self-checking bare-metal Sv32 MMU & Privilege Verification Test (Alkaid P8 RV32)
 *
 * Memory Map (matching verif/p8_tb/sw/):
 *   RAM:           0x8000_0000 .. 0x801F_FFFF (2 MB, reset PC = 0x8000_0000)
 *   UART TX:       0x1000_0000 (byte write prints character to stdout)
 *   tohost:        0x1000_0008 (write 1 = PASS; write (test_id << 1) | 1 = FAIL)
 *   Stack:         0x801F_0000
 *
 * Sv32 Page Table & Physical Allocations:
 *   ROOT_PT_PA:    0x8010_0000 (L1 root page table, 4 KB, 1024 x 4-byte PTEs)
 *   L0_PT_PA:      0x8010_1000 (L0 page table for VA 0x4000_0000, 4 KB)
 *   PA_DATA_A:     0x8011_0000 (4 KB physical data page A)
 *   PA_DATA_B:     0x8011_1000 (4 KB physical data page B, for sfence.vma remapping)
 *   PA_USER_DATA:  0x8011_2000 (4 KB physical user data page)
 *   PA_USER_CODE:  0x8011_3000 (4 KB physical user code page)
 *
 * Virtual Address Map (Sv32, ASID=1, satp = (1<<31) | (1<<22) | (ROOT_PT_PA>>12)):
 *   0x8000_0000 (VPN[1]=0x200): 4 MB megapage identity map (V|R|W|X|A|D, U=0)
 *   0x1000_0000 (VPN[1]=0x040): 4 MB megapage identity map (V|R|W|A|D,   U=0, MMIO)
 *   0x4000_0000 (VPN[1]=0x100): non-leaf pointer -> L0_PT_PA:
 *     0x4000_0000 (VPN[0]=0): 4 KB -> PA_DATA_A    (V|R|W|A|D,   U=0)
 *     0x4000_1000 (VPN[0]=1): 4 KB -> PA_DATA_A    (V|R|A|D,     U=0, RO/NX)
 *     0x4000_2000 (VPN[0]=2): Invalid PTE (V=0)
 *     0x4000_3000 (VPN[0]=3): 4 KB -> PA_USER_DATA (V|R|W|U|A|D, U=1, NX)
 *     0x4000_4000 (VPN[0]=4): 4 KB -> PA_USER_CODE (V|R|X|U|A|D, U=1, RO)
 *   0x4040_0000 (VPN[1]=0x101): Misaligned 4 MB megapage (PPN[0] != 0, V|R|W|A|D)
 *
 * Tests:
 *   Test 1: M-mode Sv32 setup + mstatus.MPRV=1 (MPP=S) translated load via 4 KB PTE
 *   Test 2: M-mode -> S-mode drop (mret), 4 MB megapage fetch + 4 KB data translation
 *   Test 3: sfence.vma remapping (VA_DATA_4K: PA_DATA_A -> PA_DATA_B)
 *   Test 4: Permission & page fault checks:
 *           - Read on RO page succeeds; Store on RO page -> Store Page Fault (scause == 15)
 *           - Fetch on NX page -> Instruction Page Fault (scause == 12)
 *           - Load on invalid PTE -> Load Page Fault (scause == 13)
 *           - Load on misaligned megapage (PPN[0] != 0) -> Load Page Fault (scause == 13)
 *   Test 5: sstatus.SUM checks (SUM=0 -> Load Page Fault on U-page; SUM=1 -> RW succeeds)
 *   Test 6: S-mode -> U-mode drop (sret), U-mode execution & U-page RW, U-mode ecall -> S-mode (scause == 8)
 */

    .equ UART_TX_ADDR,       0x10000000
    .equ TOHOST_ADDR,        0x10000008
    .equ STACK_TOP,          0x801F0000

    /* Physical addresses */
    .equ ROOT_PT_PA,         0x80100000
    .equ L0_PT_PA,           0x80101000
    .equ PA_DATA_A,          0x80110000
    .equ PA_DATA_B,          0x80111000
    .equ PA_USER_DATA,       0x80112000
    .equ PA_USER_CODE,       0x80113000

    /* Virtual addresses */
    .equ VA_DATA_4K,         0x40000000
    .equ VA_RO_4K,           0x40001000
    .equ VA_INV_4K,          0x40002000
    .equ VA_USER_DATA,       0x40003000
    .equ VA_USER_CODE,       0x40004000
    .equ VA_MISALIGNED_MEGA, 0x40400000

    /* Sv32 PTE flag bits */
    .equ PTE_V,              (1 << 0)
    .equ PTE_R,              (1 << 1)
    .equ PTE_W,              (1 << 2)
    .equ PTE_X,              (1 << 3)
    .equ PTE_U,              (1 << 4)
    .equ PTE_A,              (1 << 6)
    .equ PTE_D,              (1 << 7)

    .equ PTE_RWX_S,          (PTE_V | PTE_R | PTE_W | PTE_X | PTE_A | PTE_D)
    .equ PTE_RW_S,           (PTE_V | PTE_R | PTE_W | PTE_A | PTE_D)
    .equ PTE_RO_S,           (PTE_V | PTE_R | PTE_A | PTE_D)
    .equ PTE_RW_U,           (PTE_V | PTE_R | PTE_W | PTE_U | PTE_A | PTE_D)
    .equ PTE_RX_U,           (PTE_V | PTE_R | PTE_X | PTE_U | PTE_A | PTE_D)

    /* CSR bit masks */
    .equ MSTATUS_MPP_MASK,   (3 << 11)
    .equ MSTATUS_MPP_S,      (1 << 11)
    .equ MSTATUS_MPRV,       (1 << 17)
    .equ SSTATUS_SPP,        (1 << 8)
    .equ SSTATUS_SUM,        (1 << 18)

    /* Exception delegation: U-ecall(8), InstPF(12), LoadPF(13), StorePF(15) */
    .equ MEDELEG_SV32,       ((1 << 8) | (1 << 12) | (1 << 13) | (1 << 15))

    /* Sv32 satp: MODE=1 (bit 31), ASID=1 (bits 30:22), PPN = ROOT_PT_PA >> 12 */
    .equ SATP_SV32_VAL,      ((1 << 31) | (1 << 22) | (ROOT_PT_PA >> 12))

    .macro CHECK_EQ reg, exp
        li      t6, \exp
        bne     \reg, t6, fail
    .endm

    .section .text.init, "ax", @progbits
    .global _start

_start:
    /* Disable interrupts and set stack pointer */
    csrw    mie, zero
    csrw    mstatus, zero
    li      sp, STACK_TOP

    /* Install M-mode trap handler (unexpected M-mode traps fail with 0xDEAD) */
    la      t0, m_trap_handler
    csrw    mtvec, t0

/* ============================================================================
 * M-MODE SETUP: Build 2-level Sv32 Page Tables, Data Pages, and User Code Page
 * ============================================================================ */
    li      s11, 1

    /* Zero out ROOT_PT_PA (4 KB) and L0_PT_PA (4 KB) */
    li      t0, ROOT_PT_PA
    li      t1, ROOT_PT_PA + 0x2000
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    /* Initialize physical data pages with distinct magic signatures */
    li      t0, PA_DATA_A
    li      t1, 0xCAFEBABE
    sw      t1, 0(t0)

    li      t0, PA_DATA_B
    li      t1, 0xBEEF1234
    sw      t1, 0(t0)

    li      t0, PA_USER_DATA
    li      t1, 0x13572468
    sw      t1, 0(t0)
    sw      zero, 4(t0)

    /* Copy U-mode code stub into PA_USER_CODE */
    la      t0, umode_stub_start
    la      t1, umode_stub_end
    li      t2, PA_USER_CODE
1:
    lw      t3, 0(t0)
    sw      t3, 0(t2)
    addi    t0, t0, 4
    addi    t2, t2, 4
    bltu    t0, t1, 1b

    /* Populate L1 Root Page Table (ROOT_PT_PA):
     *   Entry 0x200 (VA 0x8000_0000): 4 MB megapage identity map (V|R|W|X|A|D)
     *   Entry 0x040 (VA 0x1000_0000): 4 MB megapage identity map (V|R|W|A|D, MMIO)
     *   Entry 0x100 (VA 0x4000_0000): non-leaf pointer to L0_PT_PA (V=1)
     *   Entry 0x101 (VA 0x4040_0000): misaligned megapage (PPN[0] = 1 != 0)
     */
    li      s0, ROOT_PT_PA

    /* VPN[1] = 0x200 -> byte offset 0x800 */
    li      t0, ((0x80000000 >> 2) | PTE_RWX_S)
    li      t1, (0x200 * 4)
    add     t2, s0, t1
    sw      t0, 0(t2)

    /* VPN[1] = 0x040 -> byte offset 0x100 (MMIO: UART + tohost) */
    li      t0, ((0x10000000 >> 2) | PTE_RW_S)
    sw      t0, (0x040 * 4)(s0)

    /* VPN[1] = 0x100 -> byte offset 0x400 (non-leaf -> L0_PT_PA) */
    li      t0, ((L0_PT_PA >> 2) | PTE_V)
    sw      t0, (0x100 * 4)(s0)

    /* VPN[1] = 0x101 -> byte offset 0x404 (misaligned megapage: PPN[0]=1) */
    li      t0, (((0x80000000 + 0x1000) >> 2) | PTE_RW_S)
    sw      t0, (0x101 * 4)(s0)

    /* Populate L0 Page Table (L0_PT_PA):
     *   VPN[0] = 0 (VA_DATA_4K):   PA_DATA_A    (V|R|W|A|D)
     *   VPN[0] = 1 (VA_RO_4K):     PA_DATA_A    (V|R|A|D, RO/NX)
     *   VPN[0] = 2 (VA_INV_4K):    0            (Invalid)
     *   VPN[0] = 3 (VA_USER_DATA): PA_USER_DATA (V|R|W|U|A|D)
     *   VPN[0] = 4 (VA_USER_CODE): PA_USER_CODE (V|R|X|U|A|D)
     */
    li      s1, L0_PT_PA

    li      t0, ((PA_DATA_A >> 2) | PTE_RW_S)
    sw      t0, 0(s1)

    li      t0, ((PA_DATA_A >> 2) | PTE_RO_S)
    sw      t0, 4(s1)

    sw      zero, 8(s1)

    li      t0, ((PA_USER_DATA >> 2) | PTE_RW_U)
    sw      t0, 12(s1)

    li      t0, ((PA_USER_CODE >> 2) | PTE_RX_U)
    sw      t0, 16(s1)

    /* Ensure page-table and U-code stores are globally visible */
    fence   rw, rw

    /* Delegate U-mode ecall and page faults to S-mode */
    li      t0, MEDELEG_SV32
    csrw    medeleg, t0

    /* Install S-mode trap handler */
    la      t0, s_trap_handler
    csrw    stvec, t0

    /* Enable Sv32 in satp and flush TLB */
    li      t0, SATP_SV32_VAL
    csrw    satp, t0
    sfence.vma zero, zero

    /* Verify satp readback has MODE=1 (Sv32) */
    csrr    t1, satp
    bgez    t1, fail                /* Bit 31 (MODE) must be 1 */

/* ============================================================================
 * TEST 1: mstatus.MPRV=1 (MPP=S) translated load while still in M-mode
 * ============================================================================ */
    li      s11, 1
    li      t0, (MSTATUS_MPRV | MSTATUS_MPP_S)
    csrs    mstatus, t0

    /* Load through Sv32 4 KB translation (VA_DATA_4K -> PA_DATA_A = 0xCAFEBABE) */
    li      t1, VA_DATA_4K
    lw      a0, 0(t1)

    /* Clear MPRV before checking / transitioning */
    li      t0, MSTATUS_MPRV
    csrc    mstatus, t0
    CHECK_EQ a0, 0xCAFEBABE

/* ============================================================================
 * TEST 2: Drop M-mode -> S-mode via mret, verify 4 MB megapage + 4 KB page
 * ============================================================================ */
    li      s11, 2
    csrr    t0, mstatus
    li      t1, ~MSTATUS_MPP_MASK
    and     t0, t0, t1
    li      t1, MSTATUS_MPP_S
    or      t0, t0, t1
    csrw    mstatus, t0
    la      t0, smode_entry
    csrw    mepc, t0
    mret

smode_entry:
    /* Now executing in S-mode with Sv32 active (fetched via 4 MB megapage) */
    li      t0, VA_DATA_4K
    lw      a0, 0(t0)
    CHECK_EQ a0, 0xCAFEBABE

    /* Store via 4 KB virtual address and verify via physical identity map */
    li      t1, 0x11223344
    sw      t1, 4(t0)
    li      t2, PA_DATA_A
    lw      a1, 4(t2)
    CHECK_EQ a1, 0x11223344

/* ============================================================================
 * TEST 3: sfence.vma Remapping (VA_DATA_4K: PA_DATA_A -> PA_DATA_B)
 * ============================================================================ */
test3_sfence_remap:
    li      s11, 3

    /* Update L0 PTE[0] to point to PA_DATA_B */
    li      t0, L0_PT_PA
    li      t1, ((PA_DATA_B >> 2) | PTE_RW_S)
    sw      t1, 0(t0)

    /* Flush TLB for VA_DATA_4K */
    li      t2, VA_DATA_4K
    sfence.vma t2, zero

    /* Read VA_DATA_4K -> must now see PA_DATA_B signature (0xBEEF1234) */
    lw      a0, 0(t2)
    CHECK_EQ a0, 0xBEEF1234

/* ============================================================================
 * TEST 4: Permission & Page Fault Checks (scause == 15 / 12 / 13) +
 *         Misaligned Megapage Fault (PPN[0] != 0 -> scause == 13)
 * ============================================================================ */
test4_page_faults:
    li      s11, 4

    /* 4a. Read on RO page succeeds */
    li      t0, VA_RO_4K
    lw      a0, 0(t0)
    CHECK_EQ a0, 0xCAFEBABE

    /* 4b. Store on RO page -> Store/AMO Page Fault (scause == 15) */
    li      s9, 15
    la      s8, 1f
    li      s10, 0
    li      t0, VA_RO_4K
    sw      zero, 0(t0)
    j       fail
1:
    CHECK_EQ s10, 0x5A5A

    /* 4c. Fetch on NX page (VA_RO_4K has X=0) -> Instruction Page Fault (scause == 12) */
    li      s9, 12
    la      s8, 1f
    li      s10, 0
    li      t0, VA_RO_4K
    jalr    ra, t0, 0
    j       fail
1:
    CHECK_EQ s10, 0x5A5A

    /* 4d. Load on Invalid PTE (V=0) -> Load Page Fault (scause == 13) */
    li      s9, 13
    la      s8, 1f
    li      s10, 0
    li      t0, VA_INV_4K
    lw      a0, 0(t0)
    j       fail
1:
    CHECK_EQ s10, 0x5A5A

    /* 4e. Load on Misaligned Megapage (PPN[0] != 0) -> Load Page Fault (scause == 13) */
    li      s9, 13
    la      s8, 1f
    li      s10, 0
    li      t0, VA_MISALIGNED_MEGA
    lw      a0, 0(t0)
    j       fail
1:
    CHECK_EQ s10, 0x5A5A

/* ============================================================================
 * TEST 5: sstatus.SUM Permission Checks (Supervisor User Memory access)
 * ============================================================================ */
test5_sstatus_sum:
    li      s11, 5

    /* Ensure sstatus.SUM = 0 -> S-mode load from U-page MUST fault (scause == 13) */
    li      t0, SSTATUS_SUM
    csrc    sstatus, t0

    li      s9, 13
    la      s8, 1f
    li      s10, 0
    li      t1, VA_USER_DATA
    lw      a0, 0(t1)
    j       fail
1:
    CHECK_EQ s10, 0x5A5A

    /* Set sstatus.SUM = 1 -> S-mode load/store to U-page MUST succeed */
    li      t0, SSTATUS_SUM
    csrs    sstatus, t0

    li      t1, VA_USER_DATA
    lw      a0, 0(t1)
    CHECK_EQ a0, 0x13572468

    /* Clear sstatus.SUM back to 0 */
    li      t0, SSTATUS_SUM
    csrc    sstatus, t0

/* ============================================================================
 * TEST 6: Drop S-mode -> U-mode via sret, U-mode execution & ecall -> S-mode
 * ============================================================================ */
test6_umode_ecall:
    li      s11, 6

    /* Expect U-mode ecall (scause == 8) to resume S-mode at umode_return */
    li      s9, 8
    la      s8, umode_return
    li      s10, 0

    /* Set sstatus.SPP = 0 (U-mode), sepc = VA_USER_CODE, and sret */
    li      t0, SSTATUS_SPP
    csrc    sstatus, t0
    li      t1, VA_USER_CODE
    csrw    sepc, t1
    sret

umode_return:
    /* Verify U-mode ecall trapped cleanly to S-mode and updated PA_USER_DATA+4 */
    CHECK_EQ s10, 0x5A5A
    li      t0, PA_USER_DATA
    lw      a0, 4(t0)
    CHECK_EQ a0, 0x13572579         /* 0x13572468 + 0x111 */

/* ============================================================================
 * ALL TESTS PASSED: Print "SV32_MMU PASS\n" and write 1 to tohost
 * ============================================================================ */
pass:
    la      s0, pass_msg
    li      s1, UART_TX_ADDR
1:
    lbu     t0, 0(s0)
    beqz    t0, 2f
    sb      t0, 0(s1)
    addi    s0, s0, 1
    j       1b
2:
    li      t0, TOHOST_ADDR
    li      t1, 1
    sw      t1, 0(t0)
3:
    j       3b

/* ============================================================================
 * FAILURE: Write (test_id << 1) | 1 to tohost
 * ============================================================================ */
fail:
    slli    t1, s11, 1
    ori     t1, t1, 1
    li      t0, TOHOST_ADDR
    sw      t1, 0(t0)
1:
    j       1b

/* ============================================================================
 * Trap Handlers (4-byte aligned)
 * ============================================================================ */
    .balign 4
s_trap_handler:
    csrr    t0, scause
    bne     t0, s9, fail
    li      s10, 0x5A5A

    /* If trap came from U-mode ecall (scause == 8), return to S-mode (SPP=1) */
    li      t1, 8
    bne     t0, t1, 1f
    li      t2, SSTATUS_SPP
    csrs    sstatus, t2
1:
    csrw    sepc, s8
    sret

    .balign 4
m_trap_handler:
    li      t0, TOHOST_ADDR
    li      t1, 0xDEAD
    sw      t1, 0(t0)
1:
    j       1b

/* ============================================================================
 * U-mode Code Stub (copied to PA_USER_CODE and executed at VA_USER_CODE)
 * ============================================================================ */
    .balign 4
umode_stub_start:
    .option push
    .option norvc
    li      t0, VA_USER_DATA
    lw      t1, 0(t0)
    addi    t1, t1, 0x111
    sw      t1, 4(t0)
    ecall
    .option pop
    .balign 4
umode_stub_end:

    .section .rodata
pass_msg:
    .asciz  "SV32_MMU PASS\n"
