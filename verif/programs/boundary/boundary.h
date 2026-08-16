#ifndef ALKAID_BOUNDARY_PROGRAM_H
#define ALKAID_BOUNDARY_PROGRAM_H

/*
 * 本文件为定向 C 极限条件程序提供裸机完成适配器。这些程序使用公共程序运行环境，不依赖开发板专用监控程序。
 * 每项检查均写入与其他验证程序相同的 Spike 与 RTL 签名字，并使用相同的 tohost 完成协议。
 */

#include <stdint.h>

#include "program_check.h"

#ifndef BOUNDARY_NAME
#error "BOUNDARY_NAME must be defined before including boundary.h"
#endif

#ifndef BOUNDARY_STRESS_ROUNDS
#define BOUNDARY_STRESS_ROUNDS 64u
#endif

/* 默认的 SoC APB 地址范围中启用 GPIO0，并允许读写 PADOUT 寄存器。 */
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
