#ifndef THP_SENSOR_H
#define THP_SENSOR_H

#include <stdint.h>

struct thp_sample
{
    int valid;
    const char *sensor;
    int temp_centi;
    int humid_centi;
    int pressure_pa;
    int pressure_valid;
    int gas_ohm;
    int gas_valid;
};

struct thp_snapshot
{
    int valid_count;
    struct thp_sample hdc3020;
    struct thp_sample aht30;
    struct thp_sample bme280;
    struct thp_sample bme680;
};

int thp_sensor_init(void);
int thp_sensor_set_quiet(int quiet);
int thp_sensor_read(struct thp_sample *sample);
int thp_sensor_read_all(struct thp_snapshot *snapshot);
const char *thp_sensor_active_name(void);
int thp_sensor_has_active(void);
void thp_sensor_reset(void);

#endif /* THP_SENSOR_H */
