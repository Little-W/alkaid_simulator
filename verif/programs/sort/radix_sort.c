#include <stdint.h>

#define SORT_TEMP_LENGTH 101u
#define RADIX_BUCKETS 256u
static int32_t sort_temp[SORT_TEMP_LENGTH];
static uint32_t radix_count[RADIX_BUCKETS];

static void sort_data(int32_t *data, uint32_t length)
{
    for (uint32_t shift = 0u; shift < 32u; shift += 8u) {
        for (uint32_t bucket = 0u; bucket < RADIX_BUCKETS; bucket++) radix_count[bucket] = 0u;
        for (uint32_t index = 0u; index < length; index++) {
            uint32_t key = ((uint32_t)data[index]) ^ 0x80000000u;
            radix_count[(key >> shift) & 0xffu]++;
        }
        for (uint32_t bucket = 1u; bucket < RADIX_BUCKETS; bucket++) {
            radix_count[bucket] += radix_count[bucket - 1u];
        }
        for (uint32_t index = length; index > 0u; index--) {
            uint32_t key = ((uint32_t)data[index - 1u]) ^ 0x80000000u;
            sort_temp[--radix_count[(key >> shift) & 0xffu]] = data[index - 1u];
        }
        for (uint32_t index = 0u; index < length; index++) data[index] = sort_temp[index];
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x52414458u);
    return 0;
}
