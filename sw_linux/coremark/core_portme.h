#ifndef ALKAID_LINUX_CORE_PORTME_H
#define ALKAID_LINUX_CORE_PORTME_H

#include <stdint.h>
#include <stddef.h>

#ifndef FLAGS_STR
#define FLAGS_STR "-O3 -march=rv64imac_zicsr -mabi=lp64 -fno-common -funroll-loops -finline-functions --param max-inline-insns-auto=20 -falign-functions=4 -falign-jumps=4 -falign-loops=4"
#endif

#define PERFORMANCE_RUN 1

#define HAS_FLOAT 0
#define HAS_TIME_H 0
#define USE_CLOCK 0
#define HAS_STDIO 0
#define HAS_PRINTF 1
#define SEED_METHOD SEED_VOLATILE
#define CORE_TICKS uint64_t
#define ee_u8 uint8_t
#define ee_u16 uint16_t
#define ee_u32 uint32_t
#define ee_s16 int16_t
#define ee_s32 int32_t
#define ee_ptr_int uintptr_t
#define ee_size_t size_t
#define COMPILER_FLAGS FLAGS_STR

#define align_mem(x) (void *)(((ee_ptr_int)(x) + sizeof(ee_u32) - 1) & -sizeof(ee_u32))

#ifdef __GNUC__
# define COMPILER_VERSION "GCC"__VERSION__
#else
# define COMPILER_VERSION "unknown"
#endif

#define MEM_METHOD MEM_STATIC
#define MEM_LOCATION "STATIC"

#define MAIN_HAS_NOARGC 0
#define MAIN_HAS_NORETURN 0

#define MULTITHREAD 1
#define USE_PTHREAD 0
#define USE_FORK 0
#define USE_SOCKET 0
#define default_num_contexts MULTITHREAD

#ifndef ITERATIONS
#define ITERATIONS 1
#endif

#ifndef CPU_FREQ_HZ
#define CPU_FREQ_HZ 100000000ULL
#endif

typedef int core_portable;
void portable_init(core_portable *p, int *argc, char *argv[]);
static inline void portable_fini(core_portable *p) { (void)p; }

int ee_printf(const char *fmt, ...);

#endif
