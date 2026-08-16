#ifndef ALKAID_SORT_HARNESS_H
#define ALKAID_SORT_HARNESS_H

#include <stdint.h>

#include "program_check.h"

#define SORT_MAX_LENGTH 101u
#define SORT_GUARD_WORDS 4u

#if defined(__GNUC__) && !defined(__clang__)
/* 测试辅助代码固定采用 -O2，待测排序函数仍由当前编译配置控制。 */
#define SORT_HELPER \
    static __attribute__((optimize("O2", "no-tree-loop-distribute-patterns")))
#else
#define SORT_HELPER static
#endif

struct sort_multiset_hash {
    uint32_t sum;
    uint32_t square_sum;
    uint32_t xor_mix;
};

SORT_HELPER uint32_t sort_mix32(uint32_t value)
{
    value ^= value >> 16;
    value *= 0x7feb352du;
    value ^= value >> 15;
    value *= 0x846ca68bu;
    value ^= value >> 16;
    return value;
}

SORT_HELPER uint32_t sort_rotate_left(uint32_t value, uint32_t shift)
{
    shift &= 31u;
    return shift == 0u ? value : (value << shift) | (value >> (32u - shift));
}

SORT_HELPER struct sort_multiset_hash sort_hash_multiset(const int32_t *data,
                                                          uint32_t length)
{
    struct sort_multiset_hash hash = {0x13579bdfu, 0x2468ace0u, 0xa5a5a5a5u};
    uint32_t index;

    for (index = 0u; index < length; index++) {
        uint32_t value = sort_mix32((uint32_t)data[index] ^ 0x80000000u);

        hash.sum += value;
        hash.square_sum += value * value;
        hash.xor_mix ^= sort_rotate_left(value, value);
    }
    return hash;
}

SORT_HELPER int sort_hash_equal(struct sort_multiset_hash left,
                                struct sort_multiset_hash right)
{
    return left.sum == right.sum && left.square_sum == right.square_sum &&
           left.xor_mix == right.xor_mix;
}

SORT_HELPER uint32_t sort_random_next(uint32_t *state)
{
    uint32_t value = *state;
    value ^= value << 13;
    value ^= value >> 17;
    value ^= value << 5;
    *state = value;
    return value;
}

SORT_HELPER int32_t sort_guard(uint32_t index)
{
    return (int32_t)(0xc001c0deu ^ (index * 0x9e3779b9u));
}

SORT_HELPER void sort_reference(int32_t *data, uint32_t length)
{
    int32_t temporary[SORT_MAX_LENGTH];
    uint32_t width;

    for (width = 1u; width < length; width <<= 1u) {
        uint32_t left;
        uint32_t index;

        for (left = 0u; left < length; left += 2u * width) {
            uint32_t middle = left + width;
            uint32_t right = left + 2u * width;
            uint32_t first = left;
            uint32_t second;
            uint32_t output = left;

            if (middle > length) middle = length;
            if (right > length) right = length;
            second = middle;
            while (first < middle && second < right) {
                temporary[output++] = data[first] <= data[second]
                                          ? data[first++]
                                          : data[second++];
            }
            while (first < middle) temporary[output++] = data[first++];
            while (second < right) temporary[output++] = data[second++];
        }
        for (index = 0u; index < length; index++) data[index] = temporary[index];
    }
}

SORT_HELPER void sort_fill_case(int32_t *data, uint32_t length,
                                uint32_t pattern)
{
    static const int32_t extremes[] = {
        (int32_t)0x80000000u, (int32_t)0x7fffffffu, -1, 0, 1,
        (int32_t)0x7fffffffu, (int32_t)0x80000000u
    };
    static const uint32_t random_seeds[] = {
        0x12345678u, 0x9e3779b9u, 0xc001d00du
    };
    uint32_t random_state =
        pattern >= 6u ? random_seeds[pattern - 6u] : 0u;
    uint32_t index;

    for (index = 0u; index < length; index++) {
        switch (pattern) {
        case 0u:
            data[index] = (int32_t)index - (int32_t)(length / 2u);
            break;
        case 1u:
            data[index] = (int32_t)(length - 1u - index) -
                          (int32_t)(length / 2u);
            break;
        case 2u:
            data[index] = -17;
            break;
        case 3u:
            data[index] = (int32_t)((index * 17u + 3u) % 7u) - 3;
            break;
        case 4u:
            data[index] = 0;
            break;
        case 5u:
            data[index] = extremes[index %
                                   (sizeof(extremes) / sizeof(extremes[0]))];
            break;
        default:
            data[index] = (int32_t)sort_random_next(&random_state);
            break;
        }
    }

    if (pattern == 4u && length != 0u) {
        data[length / 2u] =
            (length & 1u) ? (int32_t)0x80000000u : (int32_t)0x7fffffffu;
    }
}

SORT_HELPER void sort_fill_legacy_case(int32_t *data)
{
    static const int32_t legacy[100] = {
        42, -7, 1024, 0, 17, -256, 99, 3, 2048, -1,
        77, 12, -99, 512, 6, 314, -271, 88, 45, -16,
        731, 23, -512, 64, 9, 1000, -3, 55, 144, -89,
        377, 21, -34, 610, 5, 987, -610, 233, 13, 159,
        -377, 2, 418, 75, -144, 258, 1, 676, -21, 109,
        34, -55, 463, 8, 286, -159, 50, 700, -2, 91,
        4, 333, -233, 18, 825, -8, 121, 49, -418, 272,
        16, 999, -75, 39, 606, -13, 243, 81, -314, 11,
        565, -45, 29, 707, -23, 153, 67, -88, 202, 31,
        890, -64, 14, 478, -109, 7, 360, -17, 96, 25
    };
    uint32_t index;

    for (index = 0u; index < 100u; index++) data[index] = legacy[index];
}

SORT_HELPER void sort_check_case(struct program_check_state *state,
                                 uint32_t case_id, int32_t *data,
                                 uint32_t length)
{
    int32_t arena[SORT_MAX_LENGTH + 2u * SORT_GUARD_WORDS];
    int32_t reference[SORT_MAX_LENGTH];
    int32_t *work = &arena[SORT_GUARD_WORDS];
    struct sort_multiset_hash before;
    uint32_t index;

    for (index = 0u; index < sizeof(arena) / sizeof(arena[0]); index++) {
        arena[index] = sort_guard(index);
    }
    for (index = 0u; index < length; index++) {
        work[index] = data[index];
        reference[index] = data[index];
    }
    before = sort_hash_multiset(work, length);
    sort_reference(reference, length);
    sort_data(work, length);

    for (index = 0u; index < SORT_GUARD_WORDS; index++) {
        program_check_eq(state, 0x10000000u + case_id * 256u + index,
                         (uint32_t)arena[index],
                         (uint32_t)sort_guard(index));
    }
    for (index = SORT_GUARD_WORDS + length;
         index < sizeof(arena) / sizeof(arena[0]); index++) {
        program_check_eq(state, 0x20000000u + case_id * 256u + index,
                         (uint32_t)arena[index],
                         (uint32_t)sort_guard(index));
    }
    program_check_true(state, 0x28000000u + case_id,
                       sort_hash_equal(before, sort_hash_multiset(work, length)));
    for (index = 0u; index < length; index++) {
        program_check_eq(state, 0x30000000u + case_id * 256u + index,
                         (uint32_t)work[index], (uint32_t)reference[index]);
        if (index != 0u) {
            program_check_true(state,
                               0x40000000u + case_id * 256u + index,
                               work[index - 1u] <= work[index]);
        }
    }
}

SORT_HELPER void sort_run_suite(uint32_t suite_tag)
{
    /*
     * 九种生成数据模式分别覆盖十种长度，再增加一组独立的 100 个元素向量，共形成要求的 91 个测试。
     * 101 个元素的工作区以及所有接受检查的向量均属于完整回归测试，不是局部冒烟测试。
     */
    static const uint32_t lengths[] = {
        0u, 1u, 2u, 3u, 31u, 32u, 33u, 99u, 100u, 101u
    };
    struct program_check_state state;
    int32_t data[SORT_MAX_LENGTH];
    uint32_t pattern;
    uint32_t length_index;
    uint32_t case_id = 0u;

    program_check_init(&state, suite_tag);
    for (pattern = 0u; pattern < 9u; pattern++) {
        for (length_index = 0u;
             length_index < sizeof(lengths) / sizeof(lengths[0]);
             length_index++) {
            uint32_t length = lengths[length_index];
            sort_fill_case(data, length, pattern);
            sort_check_case(&state, case_id, data, length);
            case_id++;
        }
    }
    sort_fill_legacy_case(data);
    sort_check_case(&state, case_id, data, 100u);
    case_id++;
    program_check_eq(&state, 0x50000000u, case_id, 91u);
    program_check_finish(&state);
}

#undef SORT_HELPER

#endif
