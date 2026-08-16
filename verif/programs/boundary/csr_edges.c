#include <stdint.h>

#include "program_check.h"

int main(void)
{
    struct program_check_state state;
    uint32_t saved;
    uint32_t previous;
    uint32_t value;

    program_check_init(&state, 0x43535245u);
    asm volatile("csrr %0, mscratch" : "=r"(saved));
    value = 0x5aa55aa5u;
    asm volatile("csrrw %0, mscratch, %1"
                 : "=r"(previous) : "r"(value) : "memory");
    program_check_eq(&state, 1u, previous, saved);
    asm volatile("csrrs %0, mscratch, x0" : "=r"(previous) :: "memory");
    program_check_eq(&state, 2u, previous, value);

    value = 0x13579bdfu;
    asm volatile("csrrw %0, mscratch, %1"
                 : "=r"(previous) : "r"(value) : "memory");
    program_check_eq(&state, 3u, previous, 0x5aa55aa5u);
    asm volatile("csrrc %0, mscratch, %1"
                 : "=r"(previous) : "r"(0x0000000fu) : "memory");
    program_check_eq(&state, 4u, previous, value);
    asm volatile("csrr %0, mscratch" : "=r"(previous));
    program_check_eq(&state, 5u, previous, value & ~0x0000000fu);

    asm volatile("csrw mscratch, %0" :: "r"(saved) : "memory");
    program_check_finish(&state);
    return 0;
}
