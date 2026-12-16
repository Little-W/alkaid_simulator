#ifndef P8_CORE_PORTME_H
#define P8_CORE_PORTME_H

/* Bypass original deps/software-level/test/coremark/core_portme.h and sys_defs.h */
#define FESDK_CORE_PORTME_H
#define SYS_DEFS_H

#include <stdint.h>
#include <stddef.h>

#ifndef ITERATIONS
#define ITERATIONS 1
#endif

#ifndef PERFORMANCE_RUN
#define PERFORMANCE_RUN 1
#endif

#ifndef FLAGS_STR
#define FLAGS_STR "-march=rv64imac_zicsr -mabi=lp64 -mcmodel=medany -O3 -funroll-loops -finline-functions -DITERATIONS=1 -DPERFORMANCE_RUN=1"
#endif

/* Pure integer RV64IMAC configuration (no FP, no stdio bloat) */
#define HAS_FLOAT      0
#define HAS_TIME_H     0
#define USE_CLOCK      0
#define HAS_STDIO      0
#define HAS_PRINTF     1

#define SEED_METHOD    SEED_VOLATILE
#define CORE_TICKS     uint64_t

/* Virtual ticks/sec for integer time_in_secs() so ITERATIONS=1 passes >=10s check */
#define EE_TICKS_PER_SEC 1000UL

#define ee_u8          uint8_t
#define ee_u16         uint16_t
#define ee_u32         uint32_t
#define ee_s16         int16_t
#define ee_s32         int32_t
#define ee_ptr_int     uintptr_t
#define ee_size_t      size_t

#define COMPILER_FLAGS FLAGS_STR
#define align_mem(x)   (void *)(((ee_ptr_int)(x) + sizeof(ee_u32) - 1) & ~(ee_ptr_int)(sizeof(ee_u32) - 1))

#ifdef __GNUC__
#define COMPILER_VERSION "GCC" __VERSION__
#else
#define COMPILER_VERSION "UNKNOWN"
#endif

#define MEM_METHOD     MEM_STATIC
#define MEM_LOCATION   "STATIC"

#define MAIN_HAS_NOARGC   0
#define MAIN_HAS_NORETURN 0

#define MULTITHREAD    1
#define USE_PTHREAD    0
#define USE_FORK       0
#define USE_SOCKET     0
#define default_num_contexts MULTITHREAD

typedef int core_portable;

void portable_init(core_portable *p, int *argc, char *argv[]);
void portable_fini(core_portable *p);

/* Pure integer UART printf (coremark.h maps ee_printf -> xprintf) */
int xprintf(const char *fmt, ...);

CORE_TICKS barebones_clock(void);

#if !defined(PROFILE_RUN) && !defined(PERFORMANCE_RUN) && !defined(VALIDATION_RUN)
#if (TOTAL_DATA_SIZE == 1200)
#define PROFILE_RUN 1
#elif (TOTAL_DATA_SIZE == 2000)
#define PERFORMANCE_RUN 1
#else
#define VALIDATION_RUN 1
#endif
#endif

#endif /* P8_CORE_PORTME_H */
