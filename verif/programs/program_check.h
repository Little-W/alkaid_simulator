#ifndef ALKAID_PROGRAM_CHECK_H
#define ALKAID_PROGRAM_CHECK_H

/*
 * 本文件提供定向裸机程序共用的独立检查函数。运行代码在写入 tohost 前，将失败数量、检查数量和签名字写入数据紧耦合存储器，使 RTL 仿真能够同时检查程序内部结果并与 Spike 结果比较。
 */

#include <stdint.h>

struct program_check_state {
    uint32_t checks;
    uint32_t failures;
    uint32_t signature;
};

void program_finish(uint32_t failures, uint32_t checks, uint32_t signature);

static inline uint32_t program_mix32(uint32_t value)
{
    value ^= value >> 16;
    value *= 0x7feb352du;
    value ^= value >> 15;
    value *= 0x846ca68bu;
    value ^= value >> 16;
    return value;
}

static inline void program_check_init(struct program_check_state *state,
                                      uint32_t suite_tag)
{
    state->checks = 0u;
    state->failures = 0u;
    state->signature = 0x6d2b79f5u ^ suite_tag;
}

static inline void program_check_eq(struct program_check_state *state,
                                    uint32_t check_tag, uint32_t actual,
                                    uint32_t expected)
{
    state->checks++;
    state->signature = program_mix32(
        state->signature ^ program_mix32(check_tag) ^
        program_mix32(actual) ^ (expected * 0x9e3779b9u));
    if (actual != expected) state->failures++;
}

static inline void program_check_true(struct program_check_state *state,
                                      uint32_t check_tag, int condition)
{
    program_check_eq(state, check_tag, condition ? 1u : 0u, 1u);
}

static inline void program_check_finish(struct program_check_state *state)
{
    program_finish(state->failures, state->checks, state->signature);
}

#endif
