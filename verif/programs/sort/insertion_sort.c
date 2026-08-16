#include <stdint.h>

static void sort_data(int32_t *data, uint32_t length)
{
    uint32_t index;

    for (index = 1u; index < length; index++) {
        int32_t value = data[index];
        uint32_t cursor = index;

        while ((cursor != 0u) && (data[cursor - 1u] > value)) {
            data[cursor] = data[cursor - 1u];
            cursor--;
        }
        data[cursor] = value;
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x494e5352u);
    return 0;
}
