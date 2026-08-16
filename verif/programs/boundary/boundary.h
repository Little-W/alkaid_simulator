#ifndef ALKAID_BOUNDARY_PROGRAM_H
#define ALKAID_BOUNDARY_PROGRAM_H

/*
 * Bare-metal completion adapter for the directed C limit programs.  The
 * programs use the common program runtime rather than a board-specific
 * monitor, so every check contributes to the same Spike/RTL signature and
 * tohost protocol used by the other verification programs.
 */

#include <stdint.h>

#include "program_check.h"

#ifndef BOUNDARY_NAME
#error "BOUNDARY_NAME must be defined before including boundary.h"
#endif

#ifndef BOUNDARY_STRESS_ROUNDS
#define BOUNDARY_STRESS_ROUNDS 64u
#endif

/* Default SoC APB window: GPIO0 is enabled and PADOUT is read/write. */
#define ALKAID_MMIO_INPUT_REG \
    ((volatile uint32_t *)(uintptr_t)0x84006004u)
#define ALKAID_MMIO_SCRATCH_REG \
    ((volatile uint32_t *)(uintptr_t)0x84006008u)

static struct program_check_state boundary_program_state;
static uint32_t boundary_program_initialized;

static inline uint32_t boundary_program_tag(const char *text)
{
    uint32_t value = 2166136261u;
    while (*text != '\0') {
        value ^= (uint8_t)*text++;
        value *= 16777619u;
    }
    return value;
}

static inline void boundary_program_prepare(void)
{
    if (boundary_program_initialized == 0u) {
        program_check_init(&boundary_program_state,
                           boundary_program_tag(BOUNDARY_NAME));
        boundary_program_initialized = 1u;
    }
}

static inline void boundary_program_check(const char *label,
                                          uint32_t actual,
                                          uint32_t expected)
{
    boundary_program_prepare();
    program_check_eq(&boundary_program_state, boundary_program_tag(label),
                     actual, expected);
}

#define CHECK_EQ(label, actual, expected) \
    do { \
        boundary_program_check((label), (uint32_t)(actual), \
                               (uint32_t)(expected)); \
    } while (0)

static inline __attribute__((noreturn)) void boundary_finish(void)
{
    boundary_program_prepare();
    program_check_finish(&boundary_program_state);
    for (;;) {
    }
}

#endif
