#ifndef THP_OLED_H
#define THP_OLED_H

#include "thp_sensor.h"

int thp_oled_init(void);
int thp_oled_show_sample(const struct thp_sample *sample, int auto_enabled);
int thp_oled_show_snapshot(const struct thp_snapshot *snapshot, int auto_enabled);
int thp_oled_show_message(const char *line0, const char *line1);

#endif /* THP_OLED_H */
