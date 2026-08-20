#include "amp.h"
#include "clint.h"
#include "csr_features.h"

#define ALKAID_AMP_BOOT_MAGIC    0x414D5030UL
#define ALKAID_AMP_RELEASE_MAGIC 0x52554E30UL

volatile uint32_t alkaid_amp_boot_ready;
static volatile uintptr_t amp_entry[ALKAID_HART_COUNT];
static volatile uintptr_t amp_argument[ALKAID_HART_COUNT];
static volatile uint32_t amp_release[ALKAID_HART_COUNT];
static volatile uint32_t amp_hart_state[ALKAID_HART_COUNT];
static volatile int32_t amp_hart_result[ALKAID_HART_COUNT];

static inline void amp_release_fence(void)
{
    __asm__ volatile("fence rw, rw" ::: "memory");
}

static inline void amp_acquire_fence(void)
{
    __asm__ volatile("fence r, rw" ::: "memory");
}

uint32_t alkaid_hart_id(void)
{
    return (uint32_t)__RV_CSR_READ(CSR_MHARTID);
}

uint32_t alkaid_amp_hart_count(void)
{
    return ALKAID_HART_COUNT;
}

void alkaid_amp_primary_init(void)
{
    uint32_t hart;

    for (hart = 0; hart < ALKAID_HART_COUNT; ++hart) {
        amp_entry[hart] = 0;
        amp_argument[hart] = 0;
        amp_release[hart] = 0;
        amp_hart_state[hart] = ALKAID_AMP_HART_OFFLINE;
        amp_hart_result[hart] = 0;
        CLINT_ClearSWIRQForHart(hart);
    }
    amp_hart_state[0] = ALKAID_AMP_HART_RUNNING;
    amp_release_fence();
    alkaid_amp_boot_ready = ALKAID_AMP_BOOT_MAGIC;
    amp_release_fence();
}

int alkaid_amp_start(uint32_t hart_id, alkaid_amp_entry_t entry,
                     void *argument)
{
    if ((hart_id == 0U) || (hart_id >= ALKAID_HART_COUNT) || (entry == 0)) {
        return -1;
    }
    if (amp_hart_state[hart_id] != ALKAID_AMP_HART_PARKED) {
        return -2;
    }
    amp_entry[hart_id] = (uintptr_t)entry;
    amp_argument[hart_id] = (uintptr_t)argument;
    amp_hart_result[hart_id] = 0;
    amp_release_fence();
    amp_release[hart_id] = ALKAID_AMP_RELEASE_MAGIC | hart_id;
    amp_release_fence();
    alkaid_amp_send_ipi(hart_id);
    return 0;
}

uint32_t alkaid_amp_state(uint32_t hart_id)
{
    if (hart_id >= ALKAID_HART_COUNT) {
        return ALKAID_AMP_HART_OFFLINE;
    }
    amp_acquire_fence();
    return amp_hart_state[hart_id];
}

int32_t alkaid_amp_result(uint32_t hart_id)
{
    if (hart_id >= ALKAID_HART_COUNT) {
        return -1;
    }
    amp_acquire_fence();
    return amp_hart_result[hart_id];
}

void alkaid_amp_wait(uint32_t hart_id)
{
    while (alkaid_amp_state(hart_id) != ALKAID_AMP_HART_DONE) {
        __asm__ volatile("nop");
    }
}

void alkaid_amp_send_ipi(uint32_t hart_id)
{
    if (hart_id < ALKAID_HART_COUNT) {
        CLINT_SetSWIRQForHart(hart_id);
    }
}

void alkaid_amp_clear_ipi(void)
{
    CLINT_ClearSWIRQForHart(alkaid_hart_id());
}

void __attribute__((weak, noreturn)) alkaid_secondary_entry(uint32_t hart_id)
{
    alkaid_amp_entry_t entry;
    void *argument;
    int result;

    CLINT_ClearSWIRQForHart(hart_id);
    amp_hart_state[hart_id] = ALKAID_AMP_HART_PARKED;
    amp_release_fence();
    while (amp_release[hart_id] != (ALKAID_AMP_RELEASE_MAGIC | hart_id)) {
        __asm__ volatile("nop");
    }
    amp_acquire_fence();
    CLINT_ClearSWIRQForHart(hart_id);
    entry = (alkaid_amp_entry_t)amp_entry[hart_id];
    argument = (void *)amp_argument[hart_id];
    amp_hart_state[hart_id] = ALKAID_AMP_HART_RUNNING;
    amp_release_fence();
    result = entry(argument);
    amp_hart_result[hart_id] = result;
    amp_release_fence();
    amp_hart_state[hart_id] = ALKAID_AMP_HART_DONE;
    amp_release_fence();
    for (;;) {
        __asm__ volatile("nop");
    }
}
