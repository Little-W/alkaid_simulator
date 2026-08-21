#ifndef ALKAID_AMP_H
#define ALKAID_AMP_H

#include <stdint.h>

#if defined(RTOS_RTTHREAD) && !defined(ALKAID_HART_COUNT)
#include <rtconfig.h>
#define ALKAID_HART_COUNT RT_CPUS_NR
#endif

#ifndef ALKAID_HART_COUNT
#define ALKAID_HART_COUNT 1
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef int (*alkaid_amp_entry_t)(void *argument);

enum alkaid_amp_hart_state {
    ALKAID_AMP_HART_OFFLINE = 0,
    ALKAID_AMP_HART_PARKED = 1,
    ALKAID_AMP_HART_RUNNING = 2,
    ALKAID_AMP_HART_DONE = 3,
};

uint32_t alkaid_hart_id(void);
uint32_t alkaid_amp_hart_count(void);
void alkaid_amp_primary_init(void);
int alkaid_amp_start(uint32_t hart_id, alkaid_amp_entry_t entry,
                     void *argument);
uint32_t alkaid_amp_state(uint32_t hart_id);
int32_t alkaid_amp_result(uint32_t hart_id);
void alkaid_amp_wait(uint32_t hart_id);
void alkaid_amp_send_ipi(uint32_t hart_id);
void alkaid_amp_clear_ipi(void);
void alkaid_secondary_entry(uint32_t hart_id) __attribute__((noreturn));

#ifdef __cplusplus
}
#endif

#endif
