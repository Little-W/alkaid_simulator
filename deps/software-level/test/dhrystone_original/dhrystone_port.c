#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>

#include "sys/times.h"
#include "xprintf.h"

#ifndef DHRYSTONE_RUNS
#define DHRYSTONE_RUNS 10000
#endif

#ifndef SYSTEM_CLOCK
#define SYSTEM_CLOCK 100000000UL
#endif

#define SIM_END_REG 0xE0000000UL
#define DMIPS_PER_MHZ_NUM_X10 5691519U

static uint32_t dhry_begin_cycle;
static uint32_t dhry_end_cycle;
static unsigned int dhry_times_calls;

static uint32_t read_mcycle32(void)
{
    uint32_t cycles;

    __asm__ volatile("csrr %0, mcycle" : "=r"(cycles));
    return cycles;
}

int times(struct tms *buf)
{
    uint32_t cycles = read_mcycle32();

    if (dhry_times_calls == 0U) {
        dhry_begin_cycle = cycles;
    } else {
        dhry_end_cycle = cycles;
    }
    dhry_times_calls++;

    if (buf != NULL) {
        /*
         * Keep the unmodified Netlib report on the "too small" path so its
         * floating-point result code is optimized away for rv32im/ilp32.
         */
        buf->tms_utime = 0;
        buf->tms_stime = 0;
        buf->tms_cutime = 0;
        buf->tms_cstime = 0;
    }

    return 0;
}

char *malloc(unsigned int size)
{
    static unsigned char heap[512];
    static unsigned int offset;
    unsigned int aligned = (size + 7U) & ~7U;
    char *ptr;

    if ((offset + aligned) > sizeof(heap)) {
        return NULL;
    }

    ptr = (char *)&heap[offset];
    offset += aligned;
    return ptr;
}

char *strcpy(char *dst, const char *src)
{
    char *ret = dst;

    while ((*dst++ = *src++) != '\0') {
    }

    return ret;
}

int strcmp(const char *left, const char *right)
{
    while (*left == *right) {
        if (*left == '\0') {
            return 0;
        }
        left++;
        right++;
    }

    return (int)(unsigned char)*left - (int)(unsigned char)*right;
}

uint32_t __floatsisf(int value)
{
    (void)value;
    return 0;
}

uint32_t __mulsf3(uint32_t left, uint32_t right)
{
    (void)left;
    (void)right;
    return 0;
}

uint32_t __divsf3(uint32_t left, uint32_t right)
{
    (void)left;
    (void)right;
    return 0;
}

uint64_t __extendsfdf2(uint32_t value)
{
    (void)value;
    return 0;
}

uint64_t __muldf3(uint64_t left, uint64_t right)
{
    (void)left;
    (void)right;
    return 0;
}

uint64_t __divdf3(uint64_t left, uint64_t right)
{
    (void)left;
    (void)right;
    return 0;
}

uint32_t __truncdfsf2(uint64_t value)
{
    (void)value;
    return 0;
}

static void put_char(char c)
{
    xputc(c);
}

static int str_equal(const char *left, const char *right)
{
    while (*left == *right) {
        if (*left == '\0') {
            return 1;
        }
        left++;
        right++;
    }

    return 0;
}

static void put_repeat(char c, int count)
{
    while (count-- > 0) {
        put_char(c);
    }
}

static int u32_to_str(uint32_t value, unsigned int base, int upper, char *buf)
{
    static const char lower_digits[] = "0123456789abcdef";
    static const char upper_digits[] = "0123456789ABCDEF";
    const char *digits = upper ? upper_digits : lower_digits;
    char tmp[16];
    int pos = 0;
    int len = 0;

    do {
        tmp[pos++] = digits[value % base];
        value /= base;
    } while (value != 0U);

    while (pos > 0) {
        buf[len++] = tmp[--pos];
    }
    buf[len] = '\0';

    return len;
}

static void put_padded(const char *str, int len, int width, int left, char pad)
{
    int padding = width - len;

    if (!left) {
        put_repeat(pad, padding);
    }
    while (len-- > 0) {
        put_char(*str++);
    }
    if (left) {
        put_repeat(' ', padding);
    }
}

static void put_signed(int32_t value, int width, int left, char pad)
{
    char buf[16];
    int len = 0;
    uint32_t magnitude;

    if (value < 0) {
        buf[len++] = '-';
        magnitude = (uint32_t)(-value);
    } else {
        magnitude = (uint32_t)value;
    }

    len += u32_to_str(magnitude, 10U, 0, &buf[len]);
    put_padded(buf, len, width, left, pad);
}

static void put_unsigned(uint32_t value, unsigned int base, int upper,
                         int width, int left, char pad)
{
    char buf[16];
    int len = u32_to_str(value, base, upper, buf);

    put_padded(buf, len, width, left, pad);
}

int printf(const char *fmt, ...)
{
    va_list args;

    if (str_equal(fmt, "Measured time too small to obtain meaningful results\n")
        || str_equal(fmt, "Please increase number of runs\n")) {
        return 0;
    }

    va_start(args, fmt);
    while (*fmt != '\0') {
        int left = 0;
        int long_count = 0;
        int width = 0;
        char pad = ' ';
        char spec;

        if (*fmt != '%') {
            put_char(*fmt++);
            continue;
        }

        fmt++;
        if (*fmt == '%') {
            put_char(*fmt++);
            continue;
        }

        if (*fmt == '-') {
            left = 1;
            fmt++;
        }
        if (*fmt == '0') {
            pad = '0';
            fmt++;
        }
        while (*fmt >= '0' && *fmt <= '9') {
            width = (width * 10) + (*fmt - '0');
            fmt++;
        }
        if (*fmt == '.') {
            while (*fmt != '\0'
                   && !((*fmt >= 'a' && *fmt <= 'z')
                        || (*fmt >= 'A' && *fmt <= 'Z'))) {
                fmt++;
            }
        }
        while (*fmt == 'l') {
            long_count++;
            fmt++;
        }

        spec = *fmt++;
        switch (spec) {
        case 'c':
            put_char((char)va_arg(args, int));
            break;
        case 's': {
            const char *str = va_arg(args, const char *);
            int len = 0;

            if (str == NULL) {
                str = "(null)";
            }
            while (str[len] != '\0') {
                len++;
            }
            put_padded(str, len, width, left, pad);
            break;
        }
        case 'd':
        case 'i':
            if (long_count != 0) {
                put_signed((int32_t)va_arg(args, long), width, left, pad);
            } else {
                put_signed((int32_t)va_arg(args, int), width, left, pad);
            }
            break;
        case 'u':
            if (long_count != 0) {
                put_unsigned((uint32_t)va_arg(args, unsigned long), 10U, 0,
                             width, left, pad);
            } else {
                put_unsigned(va_arg(args, unsigned int), 10U, 0,
                             width, left, pad);
            }
            break;
        case 'x':
        case 'X':
            if (long_count != 0) {
                put_unsigned((uint32_t)va_arg(args, unsigned long), 16U,
                             spec == 'X', width, left, pad);
            } else {
                put_unsigned(va_arg(args, unsigned int), 16U,
                             spec == 'X', width, left, pad);
            }
            break;
        default:
            put_char(spec);
            break;
        }
    }
    va_end(args);

    return 0;
}

int scanf(const char *fmt, ...)
{
    va_list args;
    int *runs;

    (void)fmt;
    va_start(args, fmt);
    runs = va_arg(args, int *);
    if (runs != NULL) {
        *runs = DHRYSTONE_RUNS;
    }
    va_end(args);

    printf("%d", DHRYSTONE_RUNS);
    return 1;
}

static void print_score(uint32_t total_cycles)
{
    uint32_t cycles_per_us = SYSTEM_CLOCK / 1000000U;
    uint32_t total_time_us;
    uint32_t us_per_run_x100;
    uint32_t cycles_per_run_x10;
    uint32_t dhrystones_per_second;
    uint32_t dmips_x1000;
    uint32_t dmips_per_mhz_x1000;

    if (cycles_per_us == 0U) {
        cycles_per_us = 1U;
    }
    if (total_cycles == 0U) {
        return;
    }

    total_time_us = (total_cycles + (cycles_per_us / 2U)) / cycles_per_us;
    us_per_run_x100 = ((total_time_us * 100U) + (DHRYSTONE_RUNS / 2U))
                      / DHRYSTONE_RUNS;
    cycles_per_run_x10 = ((total_cycles * 10U) + (DHRYSTONE_RUNS / 2U))
                         / DHRYSTONE_RUNS;
    if (cycles_per_run_x10 == 0U) {
        cycles_per_run_x10 = 1U;
    }

    dhrystones_per_second = ((SYSTEM_CLOCK * 10U) + (cycles_per_run_x10 / 2U))
                            / cycles_per_run_x10;
    dmips_x1000 = ((dhrystones_per_second * 1000U) + 878U) / 1757U;
    dmips_per_mhz_x1000 = (DMIPS_PER_MHZ_NUM_X10 + (cycles_per_run_x10 / 2U))
                          / cycles_per_run_x10;

    printf("Total cycles:                              %u\n", total_cycles);
    printf("Total time (us):                           %u\n", total_time_us);
    printf("Microseconds for one run through Dhrystone: %u.%02u\n",
           us_per_run_x100 / 100U, us_per_run_x100 % 100U);
    printf("Dhrystones per Second:                      %u\n",
           dhrystones_per_second);
    printf("Dhrystones MIPS:                            %u.%03u\n",
           dmips_x1000 / 1000U, dmips_x1000 % 1000U);
    printf("DMIPS/MHz:                                  %u.%03u\n",
           dmips_per_mhz_x1000 / 1000U, dmips_per_mhz_x1000 % 1000U);
}

int dhry_original_main(void);

int main(void)
{
    int ret = dhry_original_main();
    uint32_t total_cycles = dhry_end_cycle - dhry_begin_cycle;

    print_score(total_cycles);
    *(volatile uint32_t *)SIM_END_REG = 1U;

    return ret;
}
