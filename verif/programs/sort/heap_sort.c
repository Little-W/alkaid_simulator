#include <stdint.h>

static void sift_down(int32_t *data, uint32_t root, uint32_t length)
{
    while ((root * 2u + 1u) < length) {
        uint32_t child = root * 2u + 1u;
        if ((child + 1u) < length && data[child] < data[child + 1u]) child++;
        if (data[root] >= data[child]) return;
        int32_t value = data[root];
        data[root] = data[child];
        data[child] = value;
        root = child;
    }
}

static void sort_data(int32_t *data, uint32_t length)
{
    for (uint32_t index = length / 2u; index > 0u; index--) {
        sift_down(data, index - 1u, length);
    }
    for (uint32_t end = length; end > 1u; end--) {
        int32_t value = data[0];
        data[0] = data[end - 1u];
        data[end - 1u] = value;
        sift_down(data, 0u, end - 1u);
    }
}

#include "sort_harness.h"

int main(void)
{
    sort_run_suite(0x48454150u);
    return 0;
}
