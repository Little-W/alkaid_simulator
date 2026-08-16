#include <stdint.h>

#include "program_check.h"

static volatile uint32_t memory_words[16];
static volatile uint32_t hot_cache_words[256];

static uint32_t test_value(uint32_t round)
{
    return program_mix32(0x4d504c53u ^ (round * 0x9e3779b9u));
}

int main(void)
{
    struct program_check_state state;

    program_check_init(&state, 0x4d504c53u);
    for (uint32_t round = 0u; round < 128u; round++) {
        uint32_t first_index = (round * 5u) & 15u;
        uint32_t second_index = (first_index + 7u) & 15u;
        uint32_t third_index = (first_index + 11u) & 15u;
        uint32_t value = test_value(round);
        uint32_t first_read;
        uint32_t second_read;
        uint32_t third_read;

        /* 每轮交替访问三个地址，持续检查写后读、读取后计算和连续读取。 */
        asm volatile(
            "sw %[value], 0(%[first_addr])\n"
            "lw t0, 0(%[first_addr])\n"
            "addi t1, t0, 1\n"
            "sw t1, 0(%[second_addr])\n"
            "lw %[first_read], 0(%[first_addr])\n"
            "lw %[second_read], 0(%[second_addr])\n"
            : [first_read] "=&r"(first_read),
              [second_read] "=&r"(second_read)
            : [value] "r"(value),
              [first_addr] "r"(&memory_words[first_index]),
              [second_addr] "r"(&memory_words[second_index])
            : "t0", "t1", "memory");

        program_check_eq(&state, 0x1000u + round, first_read, value);
        program_check_eq(&state, 0x2000u + round, second_read, value + 1u);

        memory_words[third_index] = value ^ 0xa5a55a5au;
        asm volatile("lw %0, 0(%1)"
                     : "=r"(third_read)
                     : "r"(&memory_words[third_index])
                     : "memory");
        program_check_eq(&state, 0x3000u + round, third_read,
                         value ^ 0xa5a55a5au);
    }

    for (uint32_t round = 0u; round < 128u; round++) {
        uint32_t target_index = round & 63u;
        uint32_t conflict_index = target_index + 128u;
        uint32_t old_value = test_value(round + 128u);
        uint32_t new_value = old_value ^ 0x6d2b79f5u;
        uint32_t old_read;
        uint32_t final_read;

        /* 先用相同缓存组中的另一个地址替换目标项，再让未完成的读取与后续存储交叠。 */
        hot_cache_words[target_index] = old_value;
        hot_cache_words[conflict_index] = old_value ^ 0xa5a55a5au;
        asm volatile("fence rw, rw" ::: "memory");
        asm volatile(
            "lw %[old_read], 0(%[target_addr])\n"
            "sw %[new_value], 0(%[target_addr])\n"
            : [old_read] "=&r"(old_read)
            : [target_addr] "r"(&hot_cache_words[target_index]),
              [new_value] "r"(new_value)
            : "memory");

        program_check_eq(&state, 0x4000u + round, old_read, old_value);
        asm volatile("lw %0, 0(%1)"
                     : "=r"(final_read)
                     : "r"(&hot_cache_words[target_index])
                     : "memory");
        program_check_eq(&state, 0x5000u + round, final_read, new_value);
    }

    program_check_finish(&state);
    return 0;
}
