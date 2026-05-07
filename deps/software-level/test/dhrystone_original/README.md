# Dhrystone Original Source

`dhry.h`, `dhry_1.c`, and `dhry_2.c` are imported byte-for-byte from Netlib's
`https://www.netlib.org/benchmark/dhry-c` shell archive, which is the
Dhrystone C 2.1 distribution by Reinhold P. Weicker.

The benchmark source files are compiled directly. Platform glue for this
simulator lives in `dhrystone_port.c` and provides `malloc`, `scanf`, `times`,
`printf`, rv32im-compatible floating-point helper stubs for unreachable
original report code, integer cycle-based score reporting, and simulation exit
handling.
