#include <stdint.h>

#include "amp.h"

#define ITERATIONS 128U
#define START_TIMEOUT 2000000U

volatile uint32_t tohost __attribute__((section(".tohost"), aligned(64)));
volatile uint32_t amp_test_status;
static volatile uint32_t atomic_counter __attribute__((aligned(8)));
static volatile uint32_t spinlock __attribute__((aligned(8)));
static volatile uint32_t protected_counter;

static void lock_acquire(void)
{
    while (__atomic_exchange_n(&spinlock, 1U, __ATOMIC_ACQUIRE) != 0U) {
        __asm__ volatile("nop");
    }
}

static void lock_release(void)
{
    __atomic_store_n(&spinlock, 0U, __ATOMIC_RELEASE);
}

static void exercise_shared_state(void)
{
    uint32_t iteration;

    for (iteration = 0; iteration < ITERATIONS; ++iteration) {
        __atomic_fetch_add(&atomic_counter, 1U, __ATOMIC_SEQ_CST);
        lock_acquire();
        protected_counter++;
        lock_release();
    }
}

static int secondary_work(void *argument)
{
    if ((alkaid_hart_id() != 1U) || ((uintptr_t)argument != 0x13579BDFU)) {
        return -1;
    }
    exercise_shared_state();
    return 0x2468;
}

static void finish(uint32_t value)
{
    __asm__ volatile("fence rw, rw" ::: "memory");
    tohost = value;
    for (;;) {
        __asm__ volatile("nop");
    }
}

int main(void)
{
    uint32_t timeout = START_TIMEOUT;

    amp_test_status = 1U;
    if ((alkaid_hart_id() != 0U) || (alkaid_amp_hart_count() != 2U)) {
        finish(3U);
    }
    while ((alkaid_amp_state(1U) != ALKAID_AMP_HART_PARKED) && timeout != 0U) {
        timeout--;
    }
    if (timeout == 0U) {
        finish(5U);
    }
    amp_test_status = 2U;
    if (alkaid_amp_start(1U, secondary_work, (void *)0x13579BDFU) != 0) {
        finish(7U);
    }
    exercise_shared_state();
    alkaid_amp_wait(1U);
    amp_test_status = 3U;
    if (alkaid_amp_result(1U) != 0x2468) {
        finish(9U);
    }
    if (atomic_counter != (2U * ITERATIONS)) {
        finish(11U);
    }
    if (protected_counter != (2U * ITERATIONS)) {
        finish(13U);
    }
    if (__atomic_load_n(&spinlock, __ATOMIC_RELAXED) != 0U) {
        finish(15U);
    }
    amp_test_status = 0xA55A0001U;
    finish(1U);
    return 0;
}
