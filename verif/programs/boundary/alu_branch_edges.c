#include <stdint.h>

#include "program_check.h"

static uint32_t identity(uint32_t value)
{
    return value;
}

int main(void)
{
    struct program_check_state state;
    volatile uint32_t one = 1u;
    volatile uint32_t sign = 0x80000000u;
    volatile uint32_t all_ones = 0xffffffffu;
    uint32_t result;
    uint32_t shift;

    program_check_init(&state, 0x414c5542u);
    /* Keep wrap tests in unsigned arithmetic; signed overflow is undefined C. */
    program_check_eq(&state, 1u, sign - 1u, 0x7fffffffu);
    program_check_eq(&state, 2u, 0x7fffffffu + 1u, 0x80000000u);
    program_check_eq(&state, 3u, sign < all_ones, 1u);
    program_check_eq(&state, 4u, (int32_t)sign < (int32_t)all_ones, 1u);
    program_check_eq(&state, 5u, (int32_t)sign >= (int32_t)all_ones, 0u);

    for (shift = 0u; shift <= 63u; shift += 31u) {
        asm volatile("sll %0, %1, %2"
                     : "=r"(result) : "r"(one), "r"(shift));
        program_check_eq(&state, 0x100u + shift, result,
                         1u << (shift & 31u));
        asm volatile("srl %0, %1, %2"
                     : "=r"(result) : "r"(all_ones), "r"(shift));
        program_check_eq(&state, 0x200u + shift, result,
                         0xffffffffu >> (shift & 31u));
        asm volatile("sra %0, %1, %2"
                     : "=r"(result) : "r"(sign), "r"(shift));
        program_check_eq(&state, 0x300u + shift, result,
                         (uint32_t)((int32_t)sign >> (shift & 31u)));
    }

    asm volatile("add x0, %0, %1" :: "r"(all_ones), "r"(all_ones));
    asm volatile("mv %0, x0" : "=r"(result));
    program_check_eq(&state, 0x400u, result, 0u);

    if ((int32_t)sign < 0) result = 0x11u; else result = 0x22u;
    program_check_eq(&state, 0x500u, result, 0x11u);
    if (all_ones == 0u) result = 0x33u; else result = 0x44u;
    program_check_eq(&state, 0x501u, result, 0x44u);
    if (identity(7u) == 7u) result = 0x55u; else result = 0x66u;
    program_check_eq(&state, 0x502u, result, 0x55u);
    program_check_finish(&state);
    return 0;
}
