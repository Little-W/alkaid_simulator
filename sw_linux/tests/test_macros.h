#ifndef ALKAID_SW_LINUX_TEST_MACROS_H
#define ALKAID_SW_LINUX_TEST_MACROS_H

/* SoC MMIO base addresses (matching dts/alkaid_linux.dts) */
#define CLINT_BASE        0x02000000
#define CLINT_MSIP        (CLINT_BASE + 0x0000)
#define CLINT_MTIMECMP    (CLINT_BASE + 0x4000)
#define CLINT_MTIME       (CLINT_BASE + 0xBFF8)
#define UART0_BASE        0x10000000

#ifndef UART_REG_SHIFT
#define UART_REG_SHIFT    2
#endif
#define UART_THR_OFF      (0 << UART_REG_SHIFT)
#define UART_LSR_OFF      (5 << UART_REG_SHIFT)
#define UART_LSR_THRE     0x20

/* QEMU virt SiFive test finisher (used only when -DQEMU_TEST_EXIT is defined) */
#define QEMU_TEST_ADDR    0x00100000
#define QEMU_TEST_PASS    0x5555
#define QEMU_TEST_FAIL    0x3333

/* Privilege / CSR bit definitions */
#define MSTATUS_SIE       (1 << 1)
#define MSTATUS_MIE       (1 << 3)
#define MSTATUS_SPIE      (1 << 5)
#define MSTATUS_MPIE      (1 << 7)
#define MSTATUS_SPP       (1 << 8)
#define MSTATUS_MPP_SHIFT 11
#define MSTATUS_MPP_MASK  (3 << 11)
#define MSTATUS_MPP_U     (0 << 11)
#define MSTATUS_MPP_S     (1 << 11)
#define MSTATUS_MPP_M     (3 << 11)
#define MSTATUS_MPRV      (1 << 17)
#define MSTATUS_SUM       (1 << 18)
#define MSTATUS_MXR       (1 << 19)
#define MSTATUS_TVM       (1 << 20)
#define MSTATUS_TW        (1 << 21)
#define MSTATUS_TSR       (1 << 22)

#define MIP_SSIP          (1 << 1)
#define MIP_STIP          (1 << 5)
#define MIP_SEIP          (1 << 9)

#define CAUSE_ILLEGAL_INST      2
#define CAUSE_ECALL_U           8
#define CAUSE_ECALL_S           9
#define CAUSE_ECALL_M           11
#define CAUSE_INST_PAGE_FAULT   12
#define CAUSE_LOAD_PAGE_FAULT   13
#define CAUSE_STORE_PAGE_FAULT  15

/* Sv39 PTE bits */
#define PTE_V   (1 << 0)
#define PTE_R   (1 << 1)
#define PTE_W   (1 << 2)
#define PTE_X   (1 << 3)
#define PTE_U   (1 << 4)
#define PTE_G   (1 << 5)
#define PTE_A   (1 << 6)
#define PTE_D   (1 << 7)

#define SATP_MODE_BARE  0
#define SATP_MODE_SV39  8

/* Standard tohost completion protocol: 1 = PASS, (code << 1) | 1 = FAIL */
.macro TEST_PASS
    li t0, 1
    la t1, tohost
    sd t0, 0(t1)
#ifdef QEMU_TEST_EXIT
    li t1, QEMU_TEST_ADDR
    li t0, QEMU_TEST_PASS
    sw t0, 0(t1)
#endif
999:
    j 999b
.endm

.macro TEST_FAIL code
    li t0, ((\code) << 1) | 1
    la t1, tohost
    sd t0, 0(t1)
#ifdef QEMU_TEST_EXIT
    li t1, QEMU_TEST_ADDR
    li t0, ((\code) << 16) | QEMU_TEST_FAIL
    sw t0, 0(t1)
#endif
998:
    j 998b
.endm

.macro EXPECT_EQ reg, imm, err_code
    li t6, \imm
    beq \reg, t6, 997f
    TEST_FAIL \err_code
997:
.endm

.macro EXPECT_NE reg, imm, err_code
    li t6, \imm
    bne \reg, t6, 996f
    TEST_FAIL \err_code
996:
.endm

#endif /* ALKAID_SW_LINUX_TEST_MACROS_H */
