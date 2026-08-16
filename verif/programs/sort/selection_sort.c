#include <stdint.h>

static void sort_data(int32_t *data, uint32_t length)
{
    uint32_t index;

    for (index = 0u; index < length; index++) {
        uint32_t smallest = index;
        uint32_t cursor;

        for (cursor = index + 1u; cursor < length; cursor++) {
            if (data[cursor] < data[smallest]) smallest = cursor;
        }
        if (smallest != index) {
            int32_t value = data[index];
            data[index] = data[smallest];
            data[smallest] = value;
        }
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x53454c53u);
    return 0;
}
