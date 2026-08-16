#include <stdint.h>

#include "program_check.h"

static volatile uint32_t source_word = 0x12345678u;
static volatile uint32_t destination_word;
static volatile uint8_t byte_lanes[8];
static volatile uint32_t queue_words[16];

int main(void)
{
    struct program_check_state state;
    uint32_t result;
    uint32_t index;

    program_check_init(&state, 0x444d454du);
    asm volatile(
        "lw t0, 0(%1)\n"
        "add %0, t0, t0"
        : "=r"(result) : "r"(&source_word) : "t0", "memory");
    program_check_eq(&state, 1u, result, 0x2468acf0u);

    destination_word = 0u;
    asm volatile(
        "lw t0, 0(%0)\n"
        "sw t0, 0(%1)"
        :: "r"(&source_word), "r"(&destination_word) : "t0", "memory");
    program_check_eq(&state, 2u, destination_word, source_word);

    for (index = 0u; index < sizeof(byte_lanes); index++) {
        byte_lanes[index] = (uint8_t)(0x80u + index);
    }
    program_check_eq(&state, 0x100u, (uint32_t)(int32_t)(int8_t)byte_lanes[0],
                     0xffffff80u);
    program_check_eq(&state, 0x101u, (uint32_t)byte_lanes[7], 0x87u);

    for (index = 0u; index < sizeof(queue_words) / sizeof(queue_words[0]);
         index++) {
        queue_words[index] = 0u;
    }
    for (index = 0u; index < sizeof(queue_words) / sizeof(queue_words[0]);
         index++) {
        uint32_t value = (index + 3u) * 17u;
        queue_words[index] = value;
        program_check_eq(&state, 0x200u + index, queue_words[index], value);
    }
    for (index = 0u; index < sizeof(queue_words) / sizeof(queue_words[0]);
         index++) {
        queue_words[index] = queue_words[index] ^ 0xa5a55a5au;
        program_check_eq(&state, 0x300u + index, queue_words[index],
                         ((index + 3u) * 17u) ^ 0xa5a55a5au);
    }
    program_check_finish(&state);
    return 0;
}
