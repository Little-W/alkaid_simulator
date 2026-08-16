#include <stdint.h>

static void sort_data(int32_t *data, uint32_t length)
{
    for (uint32_t gap = length / 2u; gap > 0u; gap /= 2u) {
        for (uint32_t index = gap; index < length; index++) {
            int32_t value = data[index];
            uint32_t cursor = index;
            while (cursor >= gap && data[cursor - gap] > value) {
                data[cursor] = data[cursor - gap];
                cursor -= gap;
            }
            data[cursor] = value;
        }
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x5348454cu);
    return 0;
}
