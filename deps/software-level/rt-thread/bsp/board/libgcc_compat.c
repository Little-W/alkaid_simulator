int __ffsdi2(long long value)
{
    int bit = 1;

    if (value == 0) {
        return 0;
    }

    while ((value & 1LL) == 0) {
        value >>= 1;
        bit++;
    }

    return bit;
}
