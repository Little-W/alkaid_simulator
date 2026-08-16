#include <stdint.h>

static void sort_data(int32_t *data, uint32_t length)
{
    register int32_t *end = data + length;

    while (end > data + 1) {
        register int32_t *current = data + 1;
        register uint32_t swapped = 0u;

        while (current < end) {
            register int32_t left = current[-1];
            register int32_t right = current[0];

            if (left > right) {
                current[-1] = right;
                current[0] = left;
                swapped = 1u;
            }
            current++;
        }
        if (swapped == 0u) break;
        end--;
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x4255424cu);
    return 0;
}
