#ifndef DHRYSTONE_ORIGINAL_SYS_TIMES_H
#define DHRYSTONE_ORIGINAL_SYS_TIMES_H

struct tms {
    int tms_utime;
    int tms_stime;
    int tms_cutime;
    int tms_cstime;
};

int times(struct tms *buf);

#endif
