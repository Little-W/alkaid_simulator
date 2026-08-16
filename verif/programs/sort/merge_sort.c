#include <stdint.h>

#define SORT_TEMP_LENGTH 101u
static int32_t sort_temp[SORT_TEMP_LENGTH];

static void merge_ranges(int32_t *data, uint32_t left, uint32_t middle,
                         uint32_t right)
{
    uint32_t first = left;
    uint32_t second = middle;
    uint32_t output = left;

    while (first < middle && second < right) {
        sort_temp[output++] = data[first] <= data[second]
                                  ? data[first++] : data[second++];
    }
    while (first < middle) sort_temp[output++] = data[first++];
    while (second < right) sort_temp[output++] = data[second++];
    for (uint32_t index = left; index < right; index++) data[index] = sort_temp[index];
}

static void sort_data(int32_t *data, uint32_t length)
{
    for (uint32_t width = 1u; width < length; width *= 2u) {
        for (uint32_t left = 0u; left < length; left += 2u * width) {
            uint32_t middle = left + width < length ? left + width : length;
            uint32_t right = left + 2u * width < length ? left + 2u * width : length;
            merge_ranges(data, left, middle, right);
        }
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x4d455247u);
    return 0;
}
