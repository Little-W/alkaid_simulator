#include <stddef.h>

#pragma GCC push_options
#pragma GCC optimize ("O0")

void *memset(void *dst, int value, size_t count)
{
    unsigned char *ptr = (unsigned char *)dst;
    unsigned char byte = (unsigned char)value;

    while (count--) {
        *ptr++ = byte;
    }

    return dst;
}

void *memcpy(void *dst, const void *src, size_t count)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;

    while (count--) {
        *d++ = *s++;
    }

    return dst;
}

void *memmove(void *dst, const void *src, size_t count)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;

    if (d == s || count == 0) {
        return dst;
    }

    if (d < s) {
        while (count--) {
            *d++ = *s++;
        }
    } else {
        d += count;
        s += count;
        while (count--) {
            *--d = *--s;
        }
    }

    return dst;
}

int memcmp(const void *lhs, const void *rhs, size_t count)
{
    const unsigned char *a = (const unsigned char *)lhs;
    const unsigned char *b = (const unsigned char *)rhs;

    while (count--) {
        if (*a != *b) {
            return (int)*a - (int)*b;
        }
        a++;
        b++;
    }

    return 0;
}

size_t strlen(const char *str)
{
    const char *p = str;

    while (*p) {
        p++;
    }

    return (size_t)(p - str);
}

char *strcpy(char *dst, const char *src)
{
    char *ret = dst;

    while ((*dst++ = *src++) != '\0') {
    }

    return ret;
}

char *strncpy(char *dst, const char *src, size_t count)
{
    char *ret = dst;

    while (count && *src) {
        *dst++ = *src++;
        count--;
    }

    while (count--) {
        *dst++ = '\0';
    }

    return ret;
}

int strcmp(const char *lhs, const char *rhs)
{
    while (*lhs && (*lhs == *rhs)) {
        lhs++;
        rhs++;
    }

    return (unsigned char)*lhs - (unsigned char)*rhs;
}

int strncmp(const char *lhs, const char *rhs, size_t count)
{
    while (count && *lhs && (*lhs == *rhs)) {
        lhs++;
        rhs++;
        count--;
    }

    if (count == 0) {
        return 0;
    }

    return (unsigned char)*lhs - (unsigned char)*rhs;
}

char *strchr(const char *str, int ch)
{
    char needle = (char)ch;

    while (*str) {
        if (*str == needle) {
            return (char *)str;
        }
        str++;
    }

    return (needle == '\0') ? (char *)str : (char *)0;
}

#pragma GCC pop_options
