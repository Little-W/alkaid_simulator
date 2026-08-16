#include <stdint.h>

static void sort_data(int32_t *data, uint32_t length)
{
    for (uint32_t end = length; end > 1u; end--) {
        uint32_t swapped = 0u;
        for (uint32_t index = 1u; index < end; index++) {
            if (data[index - 1u] > data[index]) {
                int32_t value = data[index - 1u];
                data[index - 1u] = data[index];
                data[index] = value;
                swapped = 1u;
            }
        }
        if (swapped == 0u) break;
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x4255424cu);
    return 0;
}
