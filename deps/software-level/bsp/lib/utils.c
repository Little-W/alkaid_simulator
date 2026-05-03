#include <stdint.h>

#include "../include/utils.h"

static uint64_t read_cycle_counter(void)
{
#if __riscv_xlen == 64
    return (uint64_t)read_csr(cycle);
#else
    uint64_t cycle = (uint64_t)read_csr(cycle);
    cycle += (uint64_t)(read_csr(cycleh)) << 32;
    return cycle;
#endif
}

static uint64_t read_instret_counter(void)
{
#if __riscv_xlen == 64
    return (uint64_t)read_csr(instret);
#else
    uint64_t instret = (uint64_t)read_csr(instret);
    instret += (uint64_t)(read_csr(instreth)) << 32;
    return instret;
#endif
}

uint64_t get_cycle_value()
{
    return read_cycle_counter();
}

uint64_t get_instret_value()
{
    return read_instret_counter();
}

void busy_wait(uint32_t us)
{
    uint64_t tmp;
    uint32_t count;

    count = us * CPU_FREQ_MHZ;
    tmp = get_cycle_value();

    while (get_cycle_value() < (tmp + count));
}

void global_irq_enable()
{
    asm volatile("csrs  mstatus, %0\n" : : "r"(0x8));
}

void global_irq_disable()
{
    asm volatile("csrc  mstatus, %0\n" : : "r"(0x8));
}

void mtime_irq_enable()
{
    asm volatile("csrs  mie, %0\n" : : "r"(0x80));
}

void mtime_irq_disable()
{
    asm volatile("csrc  mie, %0\n" : : "r"(0x80));
}
