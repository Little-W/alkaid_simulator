#include <stdarg.h>
#include <stdint.h>
#include <stddef.h>
#include "coremark.h"

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

static inline long linux_syscall3(long num, long a0, long a1, long a2)
{
    register long a7 asm("a7") = num;
    register long r0 asm("a0") = a0;
    register long r1 asm("a1") = a1;
    register long r2 asm("a2") = a2;
    asm volatile("ecall"
                 : "+r"(r0)
                 : "r"(r1), "r"(r2), "r"(a7)
                 : "memory");
    return r0;
}

static void write_stdout(const char *buf, size_t len)
{
    size_t off = 0;
    while (off < len) {
        long n = linux_syscall3(64 /* __NR_write */, 1, (long)(buf + off), (long)(len - off));
        if (n <= 0) break;
        off += (size_t)n;
    }
}

void _start(void) __attribute__((noreturn));
int main(int argc, char *argv[]);

void _start(void)
{
    asm volatile(
        ".option push\n"
        ".option norelax\n"
        "la gp, __global_pointer$\n"
        ".option pop\n"
        ::: "memory");
    static char arg0[] = "coremark";
    static char *argv_default[] = { arg0, NULL };
    int rc = main(1, argv_default);
    linux_syscall3(93 /* __NR_exit */, rc, 0, 0);
    __builtin_unreachable();
}

static inline uint64_t read_cycle_csr(void)
{
    uint64_t val;
    asm volatile("rdcycle %0" : "=r"(val));
    return val;
}

static CORE_TICKS t0, t1;

void start_time(void) { t0 = read_cycle_csr(); }
void stop_time(void)  { t1 = read_cycle_csr(); }
CORE_TICKS get_time(void) { return t1 - t0; }

secs_ret time_in_secs(CORE_TICKS ticks)
{
    return (secs_ret)(ticks / CPU_FREQ_HZ);
}

void portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)p;
    (void)argc;
    (void)argv;
}

static void put_ch(char *out, size_t *idx, size_t cap, char c)
{
    if (*idx < cap) out[*idx] = c;
    (*idx)++;
}

static void put_str(char *out, size_t *idx, size_t cap, const char *s)
{
    if (!s) s = "(null)";
    while (*s) put_ch(out, idx, cap, *s++);
}

static void put_uint(char *out, size_t *idx, size_t cap, uint64_t v, unsigned base, int width, char pad, int upper)
{
    char tmp[32];
    const char *digits = upper ? "0123456789ABCDEF" : "0123456789abcdef";
    int n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = digits[v % base];
            v /= base;
        }
    }
    while (n < width) tmp[n++] = pad;
    while (n > 0) put_ch(out, idx, cap, tmp[--n]);
}

int ee_printf(const char *fmt, ...)
{
    char buf[512];
    size_t idx = 0;
    va_list ap;
    va_start(ap, fmt);
    while (*fmt) {
        if (*fmt != '%') {
            put_ch(buf, &idx, sizeof(buf), *fmt++);
            continue;
        }
        fmt++;
        char pad = ' ';
        int width = 0;
        if (*fmt == '0') { pad = '0'; fmt++; }
        while (*fmt >= '0' && *fmt <= '9') {
            width = width * 10 + (*fmt - '0');
            fmt++;
        }
        int is_long = 0;
        while (*fmt == 'l') { is_long++; fmt++; }
        char spec = *fmt ? *fmt++ : '\0';
        switch (spec) {
            case '%': put_ch(buf, &idx, sizeof(buf), '%'); break;
            case 'c': put_ch(buf, &idx, sizeof(buf), (char)va_arg(ap, int)); break;
            case 's': put_str(buf, &idx, sizeof(buf), va_arg(ap, const char *)); break;
            case 'd':
            case 'i': {
                int64_t v = (is_long >= 1) ? va_arg(ap, int64_t) : (int64_t)va_arg(ap, int);
                if (v < 0) {
                    put_ch(buf, &idx, sizeof(buf), '-');
                    v = -v;
                    if (width > 0) width--;
                }
                put_uint(buf, &idx, sizeof(buf), (uint64_t)v, 10, width, pad, 0);
                break;
            }
            case 'u': {
                uint64_t v = (is_long >= 1) ? va_arg(ap, uint64_t) : (uint64_t)va_arg(ap, unsigned int);
                put_uint(buf, &idx, sizeof(buf), v, 10, width, pad, 0);
                break;
            }
            case 'x':
            case 'X': {
                uint64_t v = (is_long >= 1) ? va_arg(ap, uint64_t) : (uint64_t)va_arg(ap, unsigned int);
                put_uint(buf, &idx, sizeof(buf), v, 16, width, pad, spec == 'X');
                break;
            }
            default:
                put_ch(buf, &idx, sizeof(buf), '%');
                if (spec) put_ch(buf, &idx, sizeof(buf), spec);
                break;
        }
    }
    va_end(ap);
    size_t out_len = (idx < sizeof(buf)) ? idx : sizeof(buf);
    write_stdout(buf, out_len);
    return (int)out_len;
}

void *memcpy(void *dst, const void *src, size_t n)
{
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    while (n--) *d++ = *s++;
    return dst;
}

void *memset(void *dst, int c, size_t n)
{
    uint8_t *d = (uint8_t *)dst;
    while (n--) *d++ = (uint8_t)c;
    return dst;
}
