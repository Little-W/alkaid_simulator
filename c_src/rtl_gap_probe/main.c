#include <stddef.h>
#include <stdint.h>

#include "platform.h"
#include "utils.h"

#ifndef RTL_GAP_NODE_COUNT
#define RTL_GAP_NODE_COUNT 256U
#endif

#ifndef RTL_GAP_STREAM_LOOPS
#define RTL_GAP_STREAM_LOOPS 256U
#endif

#ifndef RTL_GAP_CHASE_STEPS
#define RTL_GAP_CHASE_STEPS (RTL_GAP_NODE_COUNT * 512U)
#endif

#ifndef RTL_GAP_MUL_LOOPS
#define RTL_GAP_MUL_LOOPS 50000U
#endif

#ifndef RTL_GAP_DIV_LOOPS
#define RTL_GAP_DIV_LOOPS 5000U
#endif

#ifndef RTL_GAP_WORD_OP_LOOPS
#define RTL_GAP_WORD_OP_LOOPS 20000U
#endif

#ifndef RTL_GAP_WORD_DIV_LOOPS
#define RTL_GAP_WORD_DIV_LOOPS 2000U
#endif

#ifndef RTL_GAP_ASM_MEM_LOOPS
#define RTL_GAP_ASM_MEM_LOOPS 50000U
#endif

typedef struct probe_node {
    struct probe_node *next;
    uintptr_t value;
} probe_node_t;

static probe_node_t probe_nodes[RTL_GAP_NODE_COUNT];
static uint16_t probe_u16_buf[RTL_GAP_NODE_COUNT];
static uint32_t probe_u32_buf[RTL_GAP_NODE_COUNT];
static uintptr_t probe_uptr_buf[RTL_GAP_NODE_COUNT];
#if defined(__riscv_xlen) && (__riscv_xlen == 64)
static uint64_t probe_u64_buf[RTL_GAP_NODE_COUNT];
#endif
static volatile uintptr_t probe_sink;

static void init_probe_data(void)
{
    uint32_t i;

    for (i = 0; i < RTL_GAP_NODE_COUNT; ++i)
    {
        uint32_t next_idx = (i * 17U + 23U) & (RTL_GAP_NODE_COUNT - 1U);
        probe_nodes[i].next = &probe_nodes[next_idx];
        probe_nodes[i].value = (uintptr_t)(i * 2654435761U);
        probe_u16_buf[i] = (uint16_t)(0x5A5Au ^ (i * 73U));
        probe_u32_buf[i] = 0x13579BDFu ^ (i * 0x9E3779B9u);
        probe_uptr_buf[i] = (uintptr_t)(0x10203040u + i * 0x11111111u);
#if defined(__riscv_xlen) && (__riscv_xlen == 64)
        probe_u64_buf[i] = 0x1122334455667788ULL ^ ((uint64_t)i * 0x9E3779B97F4A7C15ULL);
#endif
    }

    probe_sink = 0;
}

static uint32_t bench_stream_u32(void)
{
    volatile uint32_t acc = 1U;
    uint32_t rep;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (rep = 0; rep < RTL_GAP_STREAM_LOOPS; ++rep)
    {
        for (i = 0; i < RTL_GAP_NODE_COUNT; ++i)
        {
            acc += probe_u32_buf[i];
            probe_u32_buf[i] = probe_u32_buf[i] ^ (acc + i + rep);
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_stream_u16(void)
{
    volatile uint16_t acc = 1U;
    uint32_t rep;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (rep = 0; rep < RTL_GAP_STREAM_LOOPS; ++rep)
    {
        for (i = 0; i < RTL_GAP_NODE_COUNT; ++i)
        {
            acc = (uint16_t)(acc + probe_u16_buf[i]);
            probe_u16_buf[i] = (uint16_t)(probe_u16_buf[i] ^ (uint16_t)(acc + i + rep));
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_stream_uptr(void)
{
    volatile uintptr_t acc = 1U;
    uint32_t rep;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (rep = 0; rep < RTL_GAP_STREAM_LOOPS; ++rep)
    {
        for (i = 0; i < RTL_GAP_NODE_COUNT; ++i)
        {
            acc += probe_uptr_buf[i];
            probe_uptr_buf[i] = probe_uptr_buf[i] ^ (acc + i + rep);
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= acc;
    return end - start;
}

#if defined(__riscv_xlen) && (__riscv_xlen == 64)
static uint32_t bench_stream_u64(void)
{
    volatile uint64_t acc = 1U;
    uint32_t rep;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (rep = 0; rep < RTL_GAP_STREAM_LOOPS; ++rep)
    {
        for (i = 0; i < RTL_GAP_NODE_COUNT; ++i)
        {
            acc += probe_u64_buf[i];
            probe_u64_buf[i] = probe_u64_buf[i] ^ (acc + i + rep);
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}
#endif

static uint32_t bench_pointer_chase(void)
{
    probe_node_t *node = &probe_nodes[0];
    volatile uintptr_t acc = 0U;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_CHASE_STEPS; ++i)
    {
        node = node->next;
        acc += node->value;
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= acc;
    return end - start;
}

static uint32_t bench_load32_asm(void)
{
    volatile uint32_t acc = 0U;
    volatile uint32_t *ptr = probe_u32_buf;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_ASM_MEM_LOOPS; ++i)
    {
        uint32_t tmp;
        asm volatile("lw %0, 0(%1)" : "=r"(tmp) : "r"(ptr) : "memory");
        acc += tmp;
        ++ptr;
        if (ptr == probe_u32_buf + RTL_GAP_NODE_COUNT)
        {
            ptr = probe_u32_buf;
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_store32_asm(void)
{
    volatile uint32_t *ptr = probe_u32_buf;
    uint32_t value = 0x2468ACE0U;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_ASM_MEM_LOOPS; ++i)
    {
        asm volatile("sw %1, 0(%0)" :: "r"(ptr), "r"(value) : "memory");
        value += 0x1020304U + i;
        ++ptr;
        if (ptr == probe_u32_buf + RTL_GAP_NODE_COUNT)
        {
            ptr = probe_u32_buf;
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)value;
    return end - start;
}

static uint32_t bench_mul_i32(void)
{
    volatile int32_t a = 0x13572468;
    volatile int32_t b = 0x02468ACE;
    volatile int32_t acc = 1;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_MUL_LOOPS; ++i)
    {
        acc += (int32_t)(a * b);
        a += acc ^ (int32_t)i;
        b -= (acc >> 3);
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)(uint32_t)acc;
    return end - start;
}

static uint32_t bench_divrem_i32(void)
{
    volatile int32_t dividend = 0x76543210;
    volatile int32_t divisor = 97;
    volatile int32_t acc = 7;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_DIV_LOOPS; ++i)
    {
        int32_t q = dividend / divisor;
        int32_t r = dividend % divisor;
        acc += q ^ r;
        dividend += acc + 13;
        divisor = (divisor == 126) ? 97 : (divisor + 1);
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)(uint32_t)acc;
    return end - start;
}

#if defined(__riscv_xlen) && (__riscv_xlen == 64)
static uint32_t bench_load64_asm(void)
{
    volatile uint64_t acc = 0U;
    volatile uint64_t *ptr = probe_u64_buf;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_ASM_MEM_LOOPS; ++i)
    {
        uint64_t tmp;
        asm volatile("ld %0, 0(%1)" : "=r"(tmp) : "r"(ptr) : "memory");
        acc += tmp;
        ++ptr;
        if (ptr == probe_u64_buf + RTL_GAP_NODE_COUNT)
        {
            ptr = probe_u64_buf;
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_store64_asm(void)
{
    volatile uint64_t *ptr = probe_u64_buf;
    uint64_t value = 0x2468ACE013579BDFULL;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_ASM_MEM_LOOPS; ++i)
    {
        asm volatile("sd %1, 0(%0)" :: "r"(ptr), "r"(value) : "memory");
        value += 0x102030405060708ULL + i;
        ++ptr;
        if (ptr == probe_u64_buf + RTL_GAP_NODE_COUNT)
        {
            ptr = probe_u64_buf;
        }
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)value;
    return end - start;
}

static uint32_t bench_addi64(void)
{
    volatile uint64_t value = 0x1234567890ABCDEFULL;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_OP_LOOPS; ++i)
    {
        uint64_t tmp;
        asm volatile("addi %0, %1, 7" : "=r"(tmp) : "r"(value));
        value = tmp ^ (uint64_t)i;
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)value;
    return end - start;
}

static uint32_t bench_addiw64(void)
{
    volatile uint64_t value = 0x1234567890ABCDEFULL;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_OP_LOOPS; ++i)
    {
        uint64_t tmp;
        asm volatile("addiw %0, %1, 7" : "=r"(tmp) : "r"(value));
        value = tmp ^ (uint64_t)i;
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)value;
    return end - start;
}

static uint32_t bench_mul64(void)
{
    volatile uint64_t a = 0x135724689ABCDEF0ULL;
    volatile uint64_t b = 0x02468ACE13579BDFULL;
    volatile uint64_t acc = 1ULL;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_OP_LOOPS; ++i)
    {
        uint64_t prod;
        asm volatile("mul %0, %1, %2" : "=r"(prod) : "r"(a), "r"(b));
        acc ^= prod;
        a += acc + (uint64_t)i;
        b ^= acc >> 5;
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_mulw64(void)
{
    volatile uint64_t a = 0x135724689ABCDEF0ULL;
    volatile uint64_t b = 0x02468ACE13579BDFULL;
    volatile uint64_t acc = 1ULL;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_OP_LOOPS; ++i)
    {
        uint64_t prod;
        asm volatile("mulw %0, %1, %2" : "=r"(prod) : "r"(a), "r"(b));
        acc ^= prod;
        a += acc + (uint64_t)i;
        b ^= acc >> 5;
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_div64(void)
{
    volatile int64_t dividend = 0x123456789ABCDEFFLL;
    volatile int64_t divisor = 97;
    volatile int64_t acc = 7;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_DIV_LOOPS; ++i)
    {
        int64_t q;
        asm volatile("div %0, %1, %2" : "=r"(q) : "r"(dividend), "r"(divisor));
        acc += q;
        dividend += acc + 13;
        divisor = (divisor == 126) ? 97 : (divisor + 1);
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_divw64(void)
{
    volatile int64_t dividend = 0x123456789ABCDEFFLL;
    volatile int64_t divisor = 97;
    volatile int64_t acc = 7;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_DIV_LOOPS; ++i)
    {
        int64_t q;
        asm volatile("divw %0, %1, %2" : "=r"(q) : "r"(dividend), "r"(divisor));
        acc += q;
        dividend += acc + 13;
        divisor = (divisor == 126) ? 97 : (divisor + 1);
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_rem64(void)
{
    volatile int64_t dividend = 0x123456789ABCDEFFLL;
    volatile int64_t divisor = 97;
    volatile int64_t acc = 7;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_DIV_LOOPS; ++i)
    {
        int64_t r;
        asm volatile("rem %0, %1, %2" : "=r"(r) : "r"(dividend), "r"(divisor));
        acc += r;
        dividend += acc + 13;
        divisor = (divisor == 126) ? 97 : (divisor + 1);
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}

static uint32_t bench_remw64(void)
{
    volatile int64_t dividend = 0x123456789ABCDEFFLL;
    volatile int64_t divisor = 97;
    volatile int64_t acc = 7;
    uint32_t i;
    uint32_t start;
    uint32_t end;

    start = (uint32_t)get_cycle_value();
    for (i = 0; i < RTL_GAP_WORD_DIV_LOOPS; ++i)
    {
        int64_t r;
        asm volatile("remw %0, %1, %2" : "=r"(r) : "r"(dividend), "r"(divisor));
        acc += r;
        dividend += acc + 13;
        divisor = (divisor == 126) ? 97 : (divisor + 1);
    }
    end = (uint32_t)get_cycle_value();

    probe_sink ^= (uintptr_t)acc;
    return end - start;
}
#endif

static void print_result(const char *name, uint32_t ticks)
{
    printf("RTL_GAP_RESULT bench=%s ticks=%lu sink=%lu\n",
           name,
           (unsigned long)ticks,
           (unsigned long)probe_sink);
}

int main(void)
{
    init_probe_data();

    printf("RTL_GAP_INFO xlen=%u ptr_bytes=%u\n",
           (unsigned)(sizeof(uintptr_t) * 8U),
           (unsigned)sizeof(uintptr_t));

    print_result("stream_u32", bench_stream_u32());
    print_result("stream_u16", bench_stream_u16());
    print_result("stream_uptr", bench_stream_uptr());
#if defined(__riscv_xlen) && (__riscv_xlen == 64)
    print_result("stream_u64", bench_stream_u64());
#endif
    print_result("pointer_chase", bench_pointer_chase());
    print_result("load32_asm", bench_load32_asm());
    print_result("store32_asm", bench_store32_asm());
#if defined(__riscv_xlen) && (__riscv_xlen == 64)
    print_result("load64_asm", bench_load64_asm());
    print_result("store64_asm", bench_store64_asm());
#endif
    print_result("mul_i32", bench_mul_i32());
    print_result("divrem_i32", bench_divrem_i32());
#if defined(__riscv_xlen) && (__riscv_xlen == 64)
    print_result("addi64", bench_addi64());
    print_result("addiw64", bench_addiw64());
    print_result("mul64", bench_mul64());
    print_result("mulw64", bench_mulw64());
    print_result("div64", bench_div64());
    print_result("divw64", bench_divw64());
    print_result("rem64", bench_rem64());
    print_result("remw64", bench_remw64());
#endif

    return 0;
}
