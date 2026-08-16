#include <stdint.h>

static void quick_sort_range(int32_t *data, int32_t left, int32_t right)
{
    while (left < right) {
        int32_t lower = left;
        int32_t upper = right;
        int32_t pivot = data[left + (right - left) / 2];

        while (lower <= upper) {
            while (data[lower] < pivot) lower++;
            while (data[upper] > pivot) upper--;
            if (lower <= upper) {
                int32_t value = data[lower];
                data[lower++] = data[upper];
                data[upper--] = value;
            }
        }
        if ((upper - left) < (right - lower)) {
            if (left < upper) quick_sort_range(data, left, upper);
            left = lower;
        } else {
            if (lower < right) quick_sort_range(data, lower, right);
            right = upper;
        }
    }
}

static void sort_data(int32_t *data, uint32_t length)
{
    if (length > 1u) quick_sort_range(data, 0, (int32_t)length - 1);
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x5155494bu);
    return 0;
}
