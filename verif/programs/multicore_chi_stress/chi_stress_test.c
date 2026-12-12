#include <stdint.h>

#include "amp.h"
#include "clint.h"
#include "csr_features.h"
#include "xprintf.h"

#define START_TIMEOUT    500000U
#define SYNC_TIMEOUT     200000U

#define LRSC_ITERS       64U
#define AMO_ITERS        64U
#define PINGPONG_ROUNDS  16U
#define PINGPONG_LINES   8U
#define WORDS_PER_LINE   16U
#define IPI_ROUNDS       8U

volatile uint32_t tohost __attribute__((section(".tohost"), aligned(64)));
volatile uint32_t chi_stress_phase __attribute__((aligned(64)));

/* Synchronization barriers */
static volatile uint32_t barrier_sense[4] __attribute__((aligned(64)));

/* Phase 1: LR/SC lock contention & direct LR/SC atomic increment */
static volatile uint32_t lrsc_lock __attribute__((aligned(64)));
static volatile uint32_t lrsc_protected_counter __attribute__((aligned(64)));
static volatile uint32_t lrsc_direct_counter __attribute__((aligned(64)));
static volatile uint32_t lrsc_retries[2] __attribute__((aligned(64)));
#if __riscv_xlen == 64
static volatile uint64_t lrsc64_counter __attribute__((aligned(64)));
#endif

/* Phase 2: AMO shared accumulators */
static volatile uint32_t amo_add_acc __attribute__((aligned(64)));
static volatile uint32_t amo_swap_slot __attribute__((aligned(64)));
static volatile uint32_t amo_swap_sum[2] __attribute__((aligned(64)));
static volatile uint32_t amo_xor_acc __attribute__((aligned(64)));
static volatile int32_t  amo_min_acc __attribute__((aligned(64)));
static volatile int32_t  amo_max_acc __attribute__((aligned(64)));

/* Phase 3: Multi-line cacheable data ping-pong */
static volatile uint32_t pingpong_buf[PINGPONG_LINES][WORDS_PER_LINE]
    __attribute__((aligned(64)));
static volatile uint32_t pingpong_turn __attribute__((aligned(64)));
static volatile uint32_t pingpong_err[2] __attribute__((aligned(64)));

/* Phase 4: CLINT MSIP software interrupt wake-up & shared-memory handoff */
static volatile uint32_t ipi_payload[2] __attribute__((aligned(64)));
static volatile uint32_t ipi_ack[2] __attribute__((aligned(64)));
static volatile uint32_t ipi_irq_count[2] __attribute__((aligned(64)));
static volatile uint32_t ipi_unexpected_cause[2] __attribute__((aligned(64)));

static inline uint32_t read_mcycle32(void)
{
    uint32_t val;
    __asm__ volatile("csrr %0, mcycle" : "=r"(val));
    return val;
}

static inline void full_fence(void)
{
    __asm__ volatile("fence rw, rw" ::: "memory");
}

static inline uint32_t amoadd_w(volatile uint32_t *addr, uint32_t val)
{
    uint32_t prev;
    __asm__ volatile("amoadd.w.aqrl %0, %2, (%1)"
                     : "=r"(prev)
                     : "r"(addr), "r"(val)
                     : "memory");
    return prev;
}

static inline uint32_t amoswap_w(volatile uint32_t *addr, uint32_t val)
{
    uint32_t prev;
    __asm__ volatile("amoswap.w.aqrl %0, %2, (%1)"
                     : "=r"(prev)
                     : "r"(addr), "r"(val)
                     : "memory");
    return prev;
}

static inline uint32_t amoxor_w(volatile uint32_t *addr, uint32_t val)
{
    uint32_t prev;
    __asm__ volatile("amoxor.w.aqrl %0, %2, (%1)"
                     : "=r"(prev)
                     : "r"(addr), "r"(val)
                     : "memory");
    return prev;
}

static inline int32_t amomin_w(volatile int32_t *addr, int32_t val)
{
    int32_t prev;
    __asm__ volatile("amomin.w.aqrl %0, %2, (%1)"
                     : "=r"(prev)
                     : "r"(addr), "r"(val)
                     : "memory");
    return prev;
}

static inline int32_t amomax_w(volatile int32_t *addr, int32_t val)
{
    int32_t prev;
    __asm__ volatile("amomax.w.aqrl %0, %2, (%1)"
                     : "=r"(prev)
                     : "r"(addr), "r"(val)
                     : "memory");
    return prev;
}

static void lrsc_lock_acquire(uint32_t hart)
{
    uint32_t val;
    uint32_t sc_res;

    for (;;) {
        __asm__ volatile("lr.w.aq %0, (%1)"
                         : "=r"(val)
                         : "r"(&lrsc_lock)
                         : "memory");
        if (val != 0U) {
            lrsc_retries[hart]++;
            continue;
        }
        __asm__ volatile("sc.w.rl %0, %2, (%1)"
                         : "=&r"(sc_res)
                         : "r"(&lrsc_lock), "r"(1U)
                         : "memory");
        if (sc_res == 0U) {
            return;
        }
        lrsc_retries[hart]++;
    }
}

static void lrsc_lock_release(void)
{
    full_fence();
    lrsc_lock = 0U;
    full_fence();
}

static void lrsc_atomic_inc32(volatile uint32_t *addr, uint32_t hart)
{
    uint32_t val;
    uint32_t sc_res;

    for (;;) {
        __asm__ volatile("lr.w.aq %0, (%1)"
                         : "=r"(val)
                         : "r"(addr)
                         : "memory");
        __asm__ volatile("sc.w.rl %0, %2, (%1)"
                         : "=&r"(sc_res)
                         : "r"(addr), "r"(val + 1U)
                         : "memory");
        if (sc_res == 0U) {
            return;
        }
        lrsc_retries[hart]++;
    }
}

#if __riscv_xlen == 64
static void lrsc_atomic_inc64(volatile uint64_t *addr, uint32_t hart)
{
    uint64_t val;
    uint64_t sc_res;

    for (;;) {
        __asm__ volatile("lr.d.aq %0, (%1)"
                         : "=r"(val)
                         : "r"(addr)
                         : "memory");
        __asm__ volatile("sc.d.rl %0, %2, (%1)"
                         : "=&r"(sc_res)
                         : "r"(addr), "r"(val + 1ULL)
                         : "memory");
        if (sc_res == 0ULL) {
            return;
        }
        lrsc_retries[hart]++;
    }
}
#endif

static int dual_barrier(uint32_t idx)
{
    uint32_t timeout = SYNC_TIMEOUT;

    amoadd_w(&barrier_sense[idx], 1U);
    while (barrier_sense[idx] < 2U) {
        if (--timeout == 0U) {
            return -1;
        }
        __asm__ volatile("nop");
    }
    full_fence();
    return 0;
}

static uint32_t pp_pattern(uint32_t round, uint32_t line, uint32_t word, uint32_t writer)
{
    return (writer << 28) ^ (round << 16) ^ (line << 8) ^ (word * 0x10101U) ^ 0x5A3C96A5U;
}

/* Portable RV32/RV64 machine interrupt handler for Phase 4 CLINT MSIP */
void __attribute__((interrupt("machine"), aligned(4))) chi_stress_msip_handler(void)
{
    uintptr_t cause = __RV_CSR_READ(CSR_MCAUSE);
    uint32_t hart = alkaid_hart_id();
    uintptr_t is_irq = cause >> ((sizeof(uintptr_t) * 8U) - 1U);
    uintptr_t code = cause & 0xFFU;

    if ((is_irq != 0U) && (code == 3U)) {
        CLINT_ClearSWIRQForHart(hart);
        full_fence();
        ipi_ack[hart] = ipi_payload[hart];
        full_fence();
        ipi_irq_count[hart]++;
        full_fence();
    } else {
        ipi_unexpected_cause[hart] = (uint32_t)cause;
        CLINT_ClearSWIRQForHart(hart);
    }
}

static int run_phase1_lrsc(uint32_t hart)
{
    uint32_t i;

    if (dual_barrier(0U) != 0) {
        return -11;
    }
    for (i = 0U; i < LRSC_ITERS; ++i) {
        lrsc_lock_acquire(hart);
        uint32_t cur = lrsc_protected_counter;
        __asm__ volatile("nop; nop; nop; nop" ::: "memory");
        lrsc_protected_counter = cur + 1U;
        lrsc_lock_release();

        lrsc_atomic_inc32(&lrsc_direct_counter, hart);
#if __riscv_xlen == 64
        lrsc_atomic_inc64(&lrsc64_counter, hart);
#endif
    }
    return 0;
}

static int run_phase2_amo(uint32_t hart)
{
    uint32_t i;
    uint32_t local_swap_sum = 0U;

    if (dual_barrier(1U) != 0) {
        return -21;
    }
    for (i = 0U; i < AMO_ITERS; ++i) {
        uint32_t add_val = (hart == 0U) ? 3U : 5U;
        amoadd_w(&amo_add_acc, add_val);

        uint32_t token = (hart == 0U) ? (0x1000U + i) : (0x2000U + i);
        local_swap_sum += amoswap_w(&amo_swap_slot, token);

        uint32_t xor_val = (hart == 0U)
                               ? (0xA5000000U | (i << 8) | i)
                               : (0x5A000000U | (i << 12) | (i ^ 0x3FU));
        amoxor_w(&amo_xor_acc, xor_val);

        int32_t min_val = (hart == 0U)
                              ? (int32_t)(1000 - (int32_t)(7U * i))
                              : (int32_t)(500 - (int32_t)(11U * i));
        amomin_w(&amo_min_acc, min_val);

        int32_t max_val = (hart == 0U)
                              ? (int32_t)(-500 + (int32_t)(9U * i))
                              : (int32_t)(-200 + (int32_t)(13U * i));
        amomax_w(&amo_max_acc, max_val);
    }
    amo_swap_sum[hart] = local_swap_sum;
    full_fence();
    return 0;
}

static int run_phase3_pingpong(uint32_t hart)
{
    uint32_t r, line, w;
    uint32_t sink = 0U;

    if (dual_barrier(2U) != 0) {
        return -31;
    }

    for (r = 0U; r < PINGPONG_ROUNDS; ++r) {
        if (hart == 0U) {
            for (line = 0U; line < PINGPONG_LINES; ++line) {
                for (w = 0U; w < WORDS_PER_LINE; ++w) {
                    pingpong_buf[line][w] = pp_pattern(r, line, w, 0U);
                }
            }
            full_fence();
            pingpong_turn = (2U * r) + 1U;
            full_fence();

            uint32_t timeout = SYNC_TIMEOUT;
            while (pingpong_turn != ((2U * r) + 2U)) {
                sink ^= pingpong_buf[0][0];
                if (--timeout == 0U) {
                    pingpong_err[0] = 0x3000U | r;
                    return -32;
                }
            }
            full_fence();

            for (line = 0U; line < PINGPONG_LINES; ++line) {
                for (w = 0U; w < WORDS_PER_LINE; ++w) {
                    uint32_t got = pingpong_buf[line][w];
                    uint32_t exp = pp_pattern(r, line, w, 1U);
                    if (got != exp) {
                        pingpong_err[0] = (r << 16) | (line << 8) | w | 0x80000000U;
                        return -33;
                    }
                }
            }
        } else {
            for (line = 0U; line < PINGPONG_LINES; ++line) {
                sink ^= pingpong_buf[line][0];
                sink ^= pingpong_buf[line][WORDS_PER_LINE - 1U];
            }

            uint32_t timeout = SYNC_TIMEOUT;
            while (pingpong_turn != ((2U * r) + 1U)) {
                sink ^= pingpong_buf[PINGPONG_LINES - 1U][0];
                if (--timeout == 0U) {
                    pingpong_err[1] = 0x3100U | r;
                    return -34;
                }
            }
            full_fence();

            for (line = 0U; line < PINGPONG_LINES; ++line) {
                for (w = 0U; w < WORDS_PER_LINE; ++w) {
                    uint32_t got = pingpong_buf[line][w];
                    uint32_t exp = pp_pattern(r, line, w, 0U);
                    if (got != exp) {
                        pingpong_err[1] = (r << 16) | (line << 8) | w | 0x80000000U;
                        return -35;
                    }
                }
            }

            for (line = 0U; line < PINGPONG_LINES; ++line) {
                for (w = 0U; w < WORDS_PER_LINE; ++w) {
                    pingpong_buf[line][w] = pp_pattern(r, line, w, 1U);
                }
            }
            full_fence();
            pingpong_turn = (2U * r) + 2U;
            full_fence();
        }
    }
    (void)sink;
    return 0;
}

static int run_phase4_clint_ipi(uint32_t hart)
{
    uint32_t k;
    uintptr_t saved_mtvec = __RV_CSR_READ(CSR_MTVEC);

    __disable_irq();
    CLINT_ClearSWIRQForHart(hart);
    __RV_CSR_WRITE(CSR_MTVEC, (uintptr_t)&chi_stress_msip_handler);
    __enable_sw_irq();
    __enable_irq();

    if (dual_barrier(3U) != 0) {
        __disable_irq();
        __RV_CSR_WRITE(CSR_MTVEC, saved_mtvec);
        return -41;
    }

    for (k = 0U; k < IPI_ROUNDS; ++k) {
        uint32_t msg_to_h1 = 0xC0DE0000U | k;
        uint32_t msg_to_h0 = 0xBEEF0000U | k;
        uint32_t timeout = SYNC_TIMEOUT;

        if (hart == 0U) {
            ipi_payload[1] = msg_to_h1;
            full_fence();
            CLINT_SetSWIRQForHart(1U);

            while (ipi_irq_count[0] < (k + 1U)) {
                if (--timeout == 0U) {
                    __disable_irq();
                    __RV_CSR_WRITE(CSR_MTVEC, saved_mtvec);
                    return -42;
                }
                __asm__ volatile("nop");
            }
            full_fence();
            if ((ipi_ack[0] != msg_to_h0) || (ipi_unexpected_cause[0] != 0U)) {
                __disable_irq();
                __RV_CSR_WRITE(CSR_MTVEC, saved_mtvec);
                return -43;
            }
        } else {
            while (ipi_irq_count[1] < (k + 1U)) {
                if (--timeout == 0U) {
                    __disable_irq();
                    __RV_CSR_WRITE(CSR_MTVEC, saved_mtvec);
                    return -44;
                }
                __asm__ volatile("nop");
            }
            full_fence();
            if ((ipi_ack[1] != msg_to_h1) || (ipi_unexpected_cause[1] != 0U)) {
                __disable_irq();
                __RV_CSR_WRITE(CSR_MTVEC, saved_mtvec);
                return -45;
            }

            ipi_payload[0] = msg_to_h0;
            full_fence();
            CLINT_SetSWIRQForHart(0U);
        }
    }

    __disable_irq();
    __disable_sw_irq();
    CLINT_ClearSWIRQForHart(hart);
    __RV_CSR_WRITE(CSR_MTVEC, saved_mtvec);
    return 0;
}

static int secondary_worker(void *argument)
{
    int rc;

    if ((alkaid_hart_id() != 1U) || ((uintptr_t)argument != 0x51A0C0DEU)) {
        return -1;
    }

    rc = run_phase1_lrsc(1U);
    if (rc != 0) {
        return rc;
    }
    rc = run_phase2_amo(1U);
    if (rc != 0) {
        return rc;
    }
    rc = run_phase3_pingpong(1U);
    if (rc != 0) {
        return rc;
    }
    rc = run_phase4_clint_ipi(1U);
    if (rc != 0) {
        return rc;
    }
    return 0x5A5A;
}

static void finish(uint32_t value)
{
    full_fence();
    tohost = value;
    for (;;) {
        __asm__ volatile("nop");
    }
}

int main(void)
{
    uint32_t timeout = START_TIMEOUT;
    uint32_t i;
    int rc;
    uint32_t t0, t1, t2, t3, t4;

    chi_stress_phase = 0U;
    if ((alkaid_hart_id() != 0U) || (alkaid_amp_hart_count() != 2U)) {
        finish(3U);
    }

    amo_swap_slot = 0x7777U;
    amo_min_acc = 0x7FFFFFFF;
    amo_max_acc = -0x7FFFFFFF;
    full_fence();

    while ((alkaid_amp_state(1U) != ALKAID_AMP_HART_PARKED) && (timeout != 0U)) {
        timeout--;
    }
    if (timeout == 0U) {
        finish(5U);
    }

    if (alkaid_amp_start(1U, secondary_worker, (void *)0x51A0C0DEU) != 0) {
        finish(7U);
    }

    t0 = read_mcycle32();

    chi_stress_phase = 1U;
    rc = run_phase1_lrsc(0U);
    if (rc != 0) {
        finish(11U);
    }
    t1 = read_mcycle32();

    chi_stress_phase = 2U;
    rc = run_phase2_amo(0U);
    if (rc != 0) {
        finish(21U);
    }
    t2 = read_mcycle32();

    chi_stress_phase = 3U;
    rc = run_phase3_pingpong(0U);
    if (rc != 0) {
        finish(31U);
    }
    t3 = read_mcycle32();

    chi_stress_phase = 4U;
    rc = run_phase4_clint_ipi(0U);
    if (rc != 0) {
        finish(41U);
    }
    t4 = read_mcycle32();

    alkaid_amp_wait(1U);
    if (alkaid_amp_result(1U) != 0x5A5A) {
        finish(51U);
    }

    if (lrsc_protected_counter != (2U * LRSC_ITERS)) {
        finish(13U);
    }
    if (lrsc_direct_counter != (2U * LRSC_ITERS)) {
        finish(15U);
    }
    if (lrsc_lock != 0U) {
        finish(17U);
    }
#if __riscv_xlen == 64
    if (lrsc64_counter != (uint64_t)(2U * LRSC_ITERS)) {
        finish(19U);
    }
#endif

    if (amo_add_acc != (AMO_ITERS * 8U)) {
        finish(23U);
    }
    uint32_t expected_swap_total = 0x7777U;
    uint32_t expected_xor = 0U;
    for (i = 0U; i < AMO_ITERS; ++i) {
        expected_swap_total += (0x1000U + i) + (0x2000U + i);
        expected_xor ^= (0xA5000000U | (i << 8) | i);
        expected_xor ^= (0x5A000000U | (i << 12) | (i ^ 0x3FU));
    }
    if ((amo_swap_sum[0] + amo_swap_sum[1] + amo_swap_slot) != expected_swap_total) {
        finish(25U);
    }
    if (amo_xor_acc != expected_xor) {
        finish(27U);
    }
    if (amo_min_acc != (int32_t)(500 - (int32_t)(11U * (AMO_ITERS - 1U)))) {
        finish(29U);
    }
    if (amo_max_acc != (int32_t)(-200 + (int32_t)(13U * (AMO_ITERS - 1U)))) {
        finish(33U);
    }

    if ((pingpong_err[0] != 0U) || (pingpong_err[1] != 0U)) {
        finish(35U);
    }
    if (pingpong_turn != (2U * PINGPONG_ROUNDS)) {
        finish(37U);
    }

    if ((ipi_irq_count[0] != IPI_ROUNDS) || (ipi_irq_count[1] != IPI_ROUNDS)) {
        finish(43U);
    }
    if ((ipi_unexpected_cause[0] != 0U) || (ipi_unexpected_cause[1] != 0U)) {
        finish(45U);
    }

    chi_stress_phase = 0xA55A00FFU;
    xprintf("CHI_STRESS_PASS xlen=%u total_cyc=%u p1_lrsc=%u p2_amo=%u p3_pp=%u p4_ipi=%u lrsc_retries=%u/%u\n",
            (uint32_t)__riscv_xlen,
            (uint32_t)(t4 - t0),
            (uint32_t)(t1 - t0),
            (uint32_t)(t2 - t1),
            (uint32_t)(t3 - t2),
            (uint32_t)(t4 - t3),
            lrsc_retries[0],
            lrsc_retries[1]);
    finish(1U);
    return 0;
}
