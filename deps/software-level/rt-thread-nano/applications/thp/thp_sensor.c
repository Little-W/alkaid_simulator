#include "thp_sensor.h"

#pragma GCC optimize ("Os")

#include <stddef.h>

#include <rtthread.h>

#include "thp_i2c.h"

#define AHT30_ADDR    0x38U
#define HDC3020_ADDR  0x44U
#define BME_ADDR0     0x76U
#define BME_ADDR1     0x77U

#define THP_NOINLINE __attribute__((noinline))

#ifndef THP_AHT30_CRC_CHECK
#define THP_AHT30_CRC_CHECK 0
#endif

#ifndef THP_SENSOR_ENABLE_BME680
#define THP_SENSOR_ENABLE_BME680 1
#endif

#ifndef THP_BME680_SPLIT_RAW_READ
#define THP_BME680_SPLIT_RAW_READ 1
#endif

struct bme280_calib
{
    uint16_t dig_t1;
    int16_t dig_t2;
    int16_t dig_t3;
    uint16_t dig_p1;
    int16_t dig_p2;
    int16_t dig_p3;
    int16_t dig_p4;
    int16_t dig_p5;
    int16_t dig_p6;
    int16_t dig_p7;
    int16_t dig_p8;
    int16_t dig_p9;
    uint8_t dig_h1;
    int16_t dig_h2;
    uint8_t dig_h3;
    int16_t dig_h4;
    int16_t dig_h5;
    int8_t dig_h6;
    int32_t t_fine;
};

struct bme680_calib
{
    uint16_t dig_t1;
    int16_t dig_t2;
    int8_t dig_t3;
    uint16_t dig_p1;
    int16_t dig_p2;
    int8_t dig_p3;
    int16_t dig_p4;
    int16_t dig_p5;
    int8_t dig_p6;
    int8_t dig_p7;
    int16_t dig_p8;
    int16_t dig_p9;
    uint8_t dig_p10;
    uint16_t dig_h1;
    uint16_t dig_h2;
    int8_t dig_h3;
    int8_t dig_h4;
    int8_t dig_h5;
    uint8_t dig_h6;
    int8_t dig_h7;
    int32_t t_fine;
};

static int s_hdc3020_ready;
static int s_aht30_ready;
static int s_bme280_ready;
static int s_bme680_ready;
static int s_no_ack_reported;
static int s_sensor_quiet;
static uint8_t s_bme280_addr;
static uint8_t s_bme680_addr;
static struct bme280_calib s_bme280_cal;
static struct bme680_calib s_bme680_cal;

int thp_sensor_set_quiet(int quiet)
{
    int old_quiet = s_sensor_quiet;

    s_sensor_quiet = quiet ? 1 : 0;
    return old_quiet;
}

static THP_NOINLINE uint8_t crc8_0x31(const uint8_t *data, size_t len)
{
    uint8_t crc = 0xFF;
    size_t i;
    int bit;

    for (i = 0; i < len; i++)
    {
        crc ^= data[i];
        for (bit = 0; bit < 8; bit++)
        {
            if (crc & 0x80)
            {
                crc = (uint8_t)((crc << 1) ^ 0x31);
            }
            else
            {
                crc <<= 1;
            }
        }
    }

    return crc;
}

static THP_NOINLINE void sample_clear(struct thp_sample *sample)
{
    if (sample == RT_NULL)
    {
        return;
    }

    sample->valid = 0;
    sample->sensor = "none";
    sample->temp_centi = 0;
    sample->humid_centi = 0;
    sample->pressure_pa = 0;
    sample->pressure_valid = 0;
    sample->gas_ohm = 0;
    sample->gas_valid = 0;
}

static THP_NOINLINE void snapshot_clear(struct thp_snapshot *snapshot)
{
    if (snapshot == RT_NULL)
    {
        return;
    }

    snapshot->valid_count = 0;
    sample_clear(&snapshot->hdc3020);
    sample_clear(&snapshot->aht30);
    sample_clear(&snapshot->bme280);
    sample_clear(&snapshot->bme680);
}

static THP_NOINLINE uint16_t u16_be(const uint8_t *data)
{
    return (uint16_t)(((uint16_t)data[0] << 8) | data[1]);
}

static THP_NOINLINE uint16_t u16_le(const uint8_t *data)
{
    return (uint16_t)(((uint16_t)data[1] << 8) | data[0]);
}

static THP_NOINLINE int16_t sign_extend_12(uint16_t value)
{
    if (value & 0x0800)
    {
        value |= 0xF000;
    }
    return (int16_t)value;
}

static THP_NOINLINE int hdc3020_read(struct thp_sample *sample)
{
    uint8_t cmd[2] = {0x24, 0x00};
    uint8_t data[6];
    uint16_t raw_temp;
    uint16_t raw_humid;

    if (thp_i2c_write(HDC3020_ADDR, cmd, sizeof(cmd)) != 0)
    {
        return -1;
    }
    rt_thread_mdelay(20);
    if (thp_i2c_read(HDC3020_ADDR, data, sizeof(data)) != 0)
    {
        return -1;
    }
    if (crc8_0x31(data, 2) != data[2] || crc8_0x31(data + 3, 2) != data[5])
    {
        return -1;
    }

    raw_temp = u16_be(data);
    raw_humid = u16_be(data + 3);
    sample->valid = 1;
    sample->sensor = "HDC3020";
    sample->temp_centi = (int)(((int64_t)raw_temp * 17500 + 32767) / 65535) - 4500;
    sample->humid_centi = (int)(((uint64_t)raw_humid * 10000 + 32767) / 65535);
    sample->pressure_valid = 0;
    sample->gas_valid = 0;
    return 0;
}

static THP_NOINLINE int hdc3020_init(void)
{
    uint8_t reset[2] = {0x30, 0xA2};
    struct thp_sample sample;

    sample_clear(&sample);
    if (thp_i2c_write(HDC3020_ADDR, reset, sizeof(reset)) != 0)
    {
        return -1;
    }
    rt_thread_mdelay(20);
    return hdc3020_read(&sample);
}

static THP_NOINLINE int aht30_read(struct thp_sample *sample)
{
    uint8_t cmd[3] = {0xAC, 0x33, 0x00};
    uint8_t data[7];
    uint32_t raw_humid;
    uint32_t raw_temp;
    int retry;

    if (thp_i2c_write(AHT30_ADDR, cmd, sizeof(cmd)) != 0)
    {
        return -1;
    }

    rt_thread_mdelay(80);
    for (retry = 0; retry < 10; retry++)
    {
        if (thp_i2c_read(AHT30_ADDR, data, sizeof(data)) != 0)
        {
            return -1;
        }
        if ((data[0] & 0x80) == 0)
        {
            break;
        }
        rt_thread_mdelay(2);
    }

    if ((data[0] & 0x80) != 0)
    {
        return -1;
    }
#if THP_AHT30_CRC_CHECK
    if (crc8_0x31(data, 6) != data[6])
    {
        return -1;
    }
#endif

    raw_humid = (((uint32_t)data[1] << 16) | ((uint32_t)data[2] << 8) | data[3]) >> 4;
    raw_temp = (((uint32_t)(data[3] & 0x0F) << 16) | ((uint32_t)data[4] << 8) | data[5]);

    sample->valid = 1;
    sample->sensor = "AHT30";
    sample->temp_centi = (int)(((uint64_t)raw_temp * 20000 + 524288) >> 20) - 5000;
    sample->humid_centi = (int)(((uint64_t)raw_humid * 10000 + 524288) >> 20);
    sample->pressure_valid = 0;
    sample->gas_valid = 0;
    return 0;
}

static THP_NOINLINE int aht30_read_status(uint8_t *status)
{
    return thp_i2c_read(AHT30_ADDR, status, 1);
}

static THP_NOINLINE int aht30_init(void)
{
    uint8_t reset = 0xBA;
    uint8_t init_cmd[3] = {0xBE, 0x08, 0x00};
    uint8_t status = 0;
    struct thp_sample sample;
    int retry;

    sample_clear(&sample);
    rt_thread_mdelay(5);
    if (aht30_read_status(&status) != 0)
    {
        rt_thread_mdelay(10);
        if (aht30_read_status(&status) != 0)
        {
            return -1;
        }
    }

    if (thp_i2c_write(AHT30_ADDR, &reset, 1) != 0)
    {
        return -1;
    }
    rt_thread_mdelay(20);
    if (aht30_read_status(&status) != 0)
    {
        return -1;
    }
    if ((status & 0x08) == 0)
    {
        if (thp_i2c_write(AHT30_ADDR, init_cmd, sizeof(init_cmd)) != 0)
        {
            return -1;
        }
        rt_thread_mdelay(10);
        if (thp_i2c_write(AHT30_ADDR, (uint8_t[]){0xAC, 0x33, 0x00}, 3) != 0)
        {
            return -1;
        }
        rt_thread_mdelay(80);
        for (retry = 0; retry < 100; retry++)
        {
            if (aht30_read_status(&status) != 0)
            {
                return -1;
            }
            if ((status & 0x80) == 0)
            {
                break;
            }
            rt_thread_mdelay(1);
        }
        if ((status & 0x08) == 0)
        {
            return -1;
        }
    }

    return aht30_read(&sample);
}

static THP_NOINLINE int bme280_read_reg(uint8_t reg, uint8_t *data, size_t len)
{
    return thp_i2c_read_reg8(s_bme280_addr, reg, data, len);
}

static THP_NOINLINE int bme280_write_reg(uint8_t reg, uint8_t value)
{
    return thp_i2c_write_reg8(s_bme280_addr, reg, value);
}

static THP_NOINLINE int bme280_load_calibration(void)
{
    uint8_t calib1[24];
    uint8_t h1;
    uint8_t calib2[7];

    if (bme280_read_reg(0x88, calib1, sizeof(calib1)) != 0)
    {
        return -1;
    }
    if (bme280_read_reg(0xA1, &h1, 1) != 0)
    {
        return -1;
    }
    if (bme280_read_reg(0xE1, calib2, sizeof(calib2)) != 0)
    {
        return -1;
    }

    s_bme280_cal.dig_t1 = u16_le(&calib1[0]);
    s_bme280_cal.dig_t2 = (int16_t)u16_le(&calib1[2]);
    s_bme280_cal.dig_t3 = (int16_t)u16_le(&calib1[4]);
    s_bme280_cal.dig_p1 = u16_le(&calib1[6]);
    s_bme280_cal.dig_p2 = (int16_t)u16_le(&calib1[8]);
    s_bme280_cal.dig_p3 = (int16_t)u16_le(&calib1[10]);
    s_bme280_cal.dig_p4 = (int16_t)u16_le(&calib1[12]);
    s_bme280_cal.dig_p5 = (int16_t)u16_le(&calib1[14]);
    s_bme280_cal.dig_p6 = (int16_t)u16_le(&calib1[16]);
    s_bme280_cal.dig_p7 = (int16_t)u16_le(&calib1[18]);
    s_bme280_cal.dig_p8 = (int16_t)u16_le(&calib1[20]);
    s_bme280_cal.dig_p9 = (int16_t)u16_le(&calib1[22]);
    s_bme280_cal.dig_h1 = h1;
    s_bme280_cal.dig_h2 = (int16_t)u16_le(&calib2[0]);
    s_bme280_cal.dig_h3 = calib2[2];
    s_bme280_cal.dig_h4 = sign_extend_12(((uint16_t)calib2[3] << 4) | (calib2[4] & 0x0F));
    s_bme280_cal.dig_h5 = sign_extend_12(((uint16_t)calib2[5] << 4) | (calib2[4] >> 4));
    s_bme280_cal.dig_h6 = (int8_t)calib2[6];
    s_bme280_cal.t_fine = 0;

    return (s_bme280_cal.dig_t1 == 0 || s_bme280_cal.dig_p1 == 0) ? -1 : 0;
}

static THP_NOINLINE int32_t bme280_compensate_temp(int32_t adc_temp)
{
    int32_t var1;
    int32_t var2;

    var1 = ((((adc_temp >> 3) - ((int32_t)s_bme280_cal.dig_t1 << 1))) *
            ((int32_t)s_bme280_cal.dig_t2)) >> 11;
    var2 = (((((adc_temp >> 4) - ((int32_t)s_bme280_cal.dig_t1)) *
              ((adc_temp >> 4) - ((int32_t)s_bme280_cal.dig_t1))) >> 12) *
            ((int32_t)s_bme280_cal.dig_t3)) >> 14;

    s_bme280_cal.t_fine = var1 + var2;
    return (s_bme280_cal.t_fine * 5 + 128) >> 8;
}

static THP_NOINLINE uint32_t bme280_compensate_pressure(int32_t adc_press)
{
    int64_t var1;
    int64_t var2;
    int64_t press;

    var1 = (int64_t)s_bme280_cal.t_fine - 128000;
    var2 = var1 * var1 * (int64_t)s_bme280_cal.dig_p6;
    var2 = var2 + ((var1 * (int64_t)s_bme280_cal.dig_p5) << 17);
    var2 = var2 + (((int64_t)s_bme280_cal.dig_p4) << 35);
    var1 = ((var1 * var1 * (int64_t)s_bme280_cal.dig_p3) >> 8) +
           ((var1 * (int64_t)s_bme280_cal.dig_p2) << 12);
    var1 = (((((int64_t)1) << 47) + var1) * (int64_t)s_bme280_cal.dig_p1) >> 33;

    if (var1 == 0)
    {
        return 0;
    }

    press = 1048576 - adc_press;
    press = (((press << 31) - var2) * 3125) / var1;
    var1 = (((int64_t)s_bme280_cal.dig_p9) * (press >> 13) * (press >> 13)) >> 25;
    var2 = (((int64_t)s_bme280_cal.dig_p8) * press) >> 19;
    press = ((press + var1 + var2) >> 8) + (((int64_t)s_bme280_cal.dig_p7) << 4);

    return (uint32_t)((press + 128) >> 8);
}

static THP_NOINLINE uint32_t bme280_compensate_humidity(int32_t adc_humid)
{
    int32_t value;

    value = s_bme280_cal.t_fine - 76800;
    value = (((((adc_humid << 14) - (((int32_t)s_bme280_cal.dig_h4) << 20) -
                (((int32_t)s_bme280_cal.dig_h5) * value)) + 16384) >> 15) *
             (((((((value * ((int32_t)s_bme280_cal.dig_h6)) >> 10) *
                  (((value * ((int32_t)s_bme280_cal.dig_h3)) >> 11) + 32768)) >> 10) +
                2097152) * ((int32_t)s_bme280_cal.dig_h2) + 8192) >> 14));

    value = value - (((((value >> 15) * (value >> 15)) >> 7) *
                      ((int32_t)s_bme280_cal.dig_h1)) >> 4);
    if (value < 0)
    {
        value = 0;
    }
    if (value > 419430400)
    {
        value = 419430400;
    }

    return (uint32_t)(value >> 12);
}

static THP_NOINLINE int bme280_read(struct thp_sample *sample)
{
    uint8_t status;
    uint8_t data[8];
    int timeout = 100;
    int32_t adc_press;
    int32_t adc_temp;
    int32_t adc_humid;
    uint32_t humid_q10;

    if (bme280_write_reg(0xF2, 0x05) != 0)
    {
        return -1;
    }
    if (bme280_write_reg(0xF4, 0xB5) != 0)
    {
        return -1;
    }

    do
    {
        rt_thread_mdelay(2);
        if (bme280_read_reg(0xF3, &status, 1) != 0)
        {
            return -1;
        }
        timeout -= 2;
    }
    while ((status & 0x08) && timeout > 0);

    if (timeout <= 0)
    {
        return -1;
    }
    if (bme280_read_reg(0xF7, data, sizeof(data)) != 0)
    {
        return -1;
    }

    adc_press = ((int32_t)data[0] << 12) | ((int32_t)data[1] << 4) | (data[2] >> 4);
    adc_temp = ((int32_t)data[3] << 12) | ((int32_t)data[4] << 4) | (data[5] >> 4);
    adc_humid = ((int32_t)data[6] << 8) | data[7];

    sample->valid = 1;
    sample->sensor = "BME280";
    sample->temp_centi = bme280_compensate_temp(adc_temp);
    sample->pressure_pa = (int)bme280_compensate_pressure(adc_press);
    sample->pressure_valid = 1;
    humid_q10 = bme280_compensate_humidity(adc_humid);
    sample->humid_centi = (int)((humid_q10 * 100U + 512U) >> 10);
    sample->gas_valid = 0;
    return 0;
}

static THP_NOINLINE int bme280_init_at(uint8_t addr)
{
    uint8_t chip_id = 0;

    s_bme280_addr = addr;
    if (bme280_read_reg(0xD0, &chip_id, 1) != 0)
    {
        return -1;
    }
    if (chip_id != 0x60)
    {
        return -1;
    }

    (void)bme280_write_reg(0xE0, 0xB6);
    rt_thread_mdelay(10);
    if (bme280_load_calibration() != 0)
    {
        return -1;
    }
    if (bme280_write_reg(0xF2, 0x05) != 0)
    {
        return -1;
    }
    if (bme280_write_reg(0xF5, 0x00) != 0)
    {
        return -1;
    }

    return 0;
}

static THP_NOINLINE int bme680_read_reg(uint8_t reg, uint8_t *data, size_t len)
{
    return thp_i2c_read_reg8(s_bme680_addr, reg, data, len);
}

static THP_NOINLINE int bme680_write_reg(uint8_t reg, uint8_t value)
{
    return thp_i2c_write_reg8(s_bme680_addr, reg, value);
}

static THP_NOINLINE int bme680_read_reg_checked(uint8_t reg, uint8_t *data, size_t len)
{
    return bme680_read_reg(reg, data, len);
}

static THP_NOINLINE int bme680_write_reg_checked(uint8_t reg, uint8_t value)
{
    return bme680_write_reg(reg, value);
}

static THP_NOINLINE int bme680_read_bytes(uint8_t reg, uint8_t *data, size_t len)
{
#if THP_BME680_SPLIT_RAW_READ
    size_t i;

    for (i = 0; i < len; i++)
    {
        if (bme680_read_reg_checked((uint8_t)(reg + i), &data[i], 1) != 0)
        {
            return -1;
        }
    }
    return 0;
#else
    return bme680_read_reg_checked(reg, data, len);
#endif
}

static THP_NOINLINE int bme680_load_calibration(void)
{
    uint8_t calib1[23];
    uint8_t calib2[14];

    if (bme680_read_reg_checked(0x8A, calib1, sizeof(calib1)) != 0)
    {
        return -1;
    }
    if (bme680_read_reg_checked(0xE1, calib2, sizeof(calib2)) != 0)
    {
        return -1;
    }

    s_bme680_cal.dig_t1 = (uint16_t)(((uint16_t)calib2[9] << 8) | calib2[8]);
    s_bme680_cal.dig_t2 = (int16_t)(((uint16_t)calib1[1] << 8) | calib1[0]);
    s_bme680_cal.dig_t3 = (int8_t)calib1[2];
    s_bme680_cal.dig_p1 = (uint16_t)(((uint16_t)calib1[5] << 8) | calib1[4]);
    s_bme680_cal.dig_p2 = (int16_t)(((uint16_t)calib1[7] << 8) | calib1[6]);
    s_bme680_cal.dig_p3 = (int8_t)calib1[8];
    s_bme680_cal.dig_p4 = (int16_t)(((uint16_t)calib1[11] << 8) | calib1[10]);
    s_bme680_cal.dig_p5 = (int16_t)(((uint16_t)calib1[13] << 8) | calib1[12]);
    s_bme680_cal.dig_p7 = (int8_t)calib1[14];
    s_bme680_cal.dig_p6 = (int8_t)calib1[15];
    s_bme680_cal.dig_p8 = (int16_t)(((uint16_t)calib1[19] << 8) | calib1[18]);
    s_bme680_cal.dig_p9 = (int16_t)(((uint16_t)calib1[21] << 8) | calib1[20]);
    s_bme680_cal.dig_p10 = calib1[22];
    s_bme680_cal.dig_h2 = (uint16_t)(((uint16_t)calib2[0] << 4) | (calib2[1] >> 4));
    s_bme680_cal.dig_h1 = (uint16_t)(((uint16_t)calib2[2] << 4) | (calib2[1] & 0x0F));
    s_bme680_cal.dig_h3 = (int8_t)calib2[3];
    s_bme680_cal.dig_h4 = (int8_t)calib2[4];
    s_bme680_cal.dig_h5 = (int8_t)calib2[5];
    s_bme680_cal.dig_h6 = calib2[6];
    s_bme680_cal.dig_h7 = (int8_t)calib2[7];
    s_bme680_cal.t_fine = 0;

    return (s_bme680_cal.dig_t1 == 0 || s_bme680_cal.dig_p1 == 0) ? -1 : 0;
}

static THP_NOINLINE int32_t bme680_compensate_temp(uint32_t adc_temp)
{
    int64_t var1;
    int64_t var2;
    int64_t var3;
    int32_t temp;

    var1 = ((int32_t)adc_temp >> 3) - ((int32_t)s_bme680_cal.dig_t1 << 1);
    var2 = (var1 * (int32_t)s_bme680_cal.dig_t2) >> 11;
    var3 = ((var1 >> 1) * (var1 >> 1)) >> 12;
    var3 = (var3 * ((int32_t)s_bme680_cal.dig_t3 << 4)) >> 14;
    s_bme680_cal.t_fine = (int32_t)(var2 + var3);
    temp = (int32_t)(((s_bme680_cal.t_fine * 5) + 128) >> 8);

    if (temp < -4000)
    {
        temp = -4000;
    }
    else if (temp > 8500)
    {
        temp = 8500;
    }

    return temp;
}

static THP_NOINLINE uint32_t bme680_compensate_pressure(uint32_t adc_press)
{
    int32_t var1;
    int32_t var2;
    int32_t var3;
    uint32_t pressure;

    var1 = (s_bme680_cal.t_fine >> 1) - 64000;
    var2 = ((((var1 >> 2) * (var1 >> 2)) >> 11) * (int32_t)s_bme680_cal.dig_p6) >> 2;
    var2 = var2 + ((var1 * (int32_t)s_bme680_cal.dig_p5) << 1);
    var2 = (var2 >> 2) + ((int32_t)s_bme680_cal.dig_p4 << 16);
    var1 = (((((var1 >> 2) * (var1 >> 2)) >> 13) * ((int32_t)s_bme680_cal.dig_p3 << 5)) >> 3) +
           (((int32_t)s_bme680_cal.dig_p2 * var1) >> 1);
    var1 = var1 >> 18;
    var1 = ((32768 + var1) * (int32_t)s_bme680_cal.dig_p1) >> 15;
    if (var1 == 0)
    {
        return 0;
    }

    pressure = 1048576U - adc_press;
    pressure = (uint32_t)((pressure - (uint32_t)(var2 >> 12)) * 3125U);
    if (pressure >= 0x40000000U)
    {
        pressure = (uint32_t)((pressure / (uint32_t)var1) << 1);
    }
    else
    {
        pressure = (uint32_t)((pressure << 1) / (uint32_t)var1);
    }

    var1 = ((int32_t)s_bme680_cal.dig_p9 * (int32_t)(((pressure >> 3) * (pressure >> 3)) >> 13)) >> 12;
    var2 = ((int32_t)(pressure >> 2) * (int32_t)s_bme680_cal.dig_p8) >> 13;
    var3 = ((int32_t)(pressure >> 8) * (int32_t)(pressure >> 8) * (int32_t)(pressure >> 8) *
            (int32_t)s_bme680_cal.dig_p10) >> 17;
    pressure = (uint32_t)((int32_t)pressure + ((var1 + var2 + var3 +
                                                ((int32_t)s_bme680_cal.dig_p7 << 7)) >> 4));

    return pressure;
}

static THP_NOINLINE uint32_t bme680_compensate_humidity(uint32_t adc_humid)
{
    int32_t var1;
    int32_t var2;
    int32_t var3;
    int32_t var4;
    int32_t var5;
    int32_t var6;
    int32_t temp_scaled;
    int32_t term_h3;
    int32_t term_h4;
    int32_t term_h5_inner;
    int32_t term_h5;
    int32_t term_h7;
    uint32_t calc_hum;

    temp_scaled = ((s_bme680_cal.t_fine * 5) + 128) >> 8;

    term_h3 = (temp_scaled * (int32_t)s_bme680_cal.dig_h3) / 100;
    var1 = (int32_t)(adc_humid - ((uint32_t)s_bme680_cal.dig_h1 * 16U)) -
           (term_h3 >> 1);

    term_h4 = (temp_scaled * (int32_t)s_bme680_cal.dig_h4) / 100;
    term_h5_inner = (temp_scaled * (int32_t)s_bme680_cal.dig_h5) / 100;
    term_h5 = ((temp_scaled * term_h5_inner) >> 6) / 100;
    var2 = ((int32_t)s_bme680_cal.dig_h2 *
            (term_h4 + term_h5 + (int32_t)(1 << 14))) >> 10;

    var3 = var1 * var2;
    var4 = (int32_t)s_bme680_cal.dig_h6 << 7;
    term_h7 = (temp_scaled * (int32_t)s_bme680_cal.dig_h7) / 100;
    var4 = (var4 + term_h7) >> 4;
    var5 = ((var3 >> 14) * (var3 >> 14)) >> 10;
    var6 = (var4 * var5) >> 1;
    calc_hum = (uint32_t)((((var3 + var6) >> 10) * 1000) >> 12);

    if (calc_hum > 100000U)
    {
        calc_hum = 100000U;
    }

    return calc_hum;
}

static THP_NOINLINE int bme680_read(struct thp_sample *sample)
{
    uint8_t status = 0;
    uint8_t data[8];
    uint8_t gas[2];
    int retry;
    uint32_t adc_press;
    uint32_t adc_temp;
    uint32_t adc_humid;
    uint32_t adc_gas;
    uint8_t gas_range;
    uint8_t gas_valid;
    uint32_t humid_milli;

    if (bme680_write_reg_checked(0x74, 0xB5) != 0)
    {
        return -1;
    }

    for (retry = 0; retry < 50; retry++)
    {
        rt_thread_mdelay(2);
        if (bme680_read_reg_checked(0x1D, &status, 1) != 0)
        {
            return -1;
        }
        if (status & 0x80)
        {
            break;
        }
    }
    if ((status & 0x80) == 0)
    {
        return -1;
    }

    if (bme680_read_bytes(0x1F, data, sizeof(data)) != 0)
    {
        return -1;
    }
    if (bme680_read_bytes(0x2A, gas, sizeof(gas)) != 0)
    {
        return -1;
    }

    adc_press = (((uint32_t)data[0] << 16) | ((uint32_t)data[1] << 8) | data[2]) >> 4;
    adc_temp = (((uint32_t)data[3] << 16) | ((uint32_t)data[4] << 8) | data[5]) >> 4;
    adc_humid = ((uint32_t)data[6] << 8) | data[7];
    adc_gas = (((uint32_t)gas[0] << 2) | ((uint32_t)gas[1] >> 6));
    gas_range = gas[1] & 0x0FU;
    gas_valid = (uint8_t)(((gas[1] & 0x20U) != 0U) && ((gas[1] & 0x10U) != 0U));

    sample->valid = 1;
    sample->sensor = "BME680";
    sample->temp_centi = bme680_compensate_temp(adc_temp);
    sample->pressure_pa = (int)bme680_compensate_pressure(adc_press);
    sample->pressure_valid = 1;
    humid_milli = bme680_compensate_humidity(adc_humid);
    sample->humid_centi = (int)((humid_milli + 5U) / 10U);
    sample->gas_valid = 0;
    return 0;
}

static THP_NOINLINE int bme680_init_at(uint8_t addr)
{
    uint8_t chip_id = 0;

    s_bme680_addr = addr;
    if (bme680_read_reg_checked(0xD0, &chip_id, 1) != 0)
    {
        return -1;
    }
    if (chip_id != 0x61)
    {
        return -1;
    }

    (void)bme680_write_reg_checked(0xE0, 0xB6);
    rt_thread_mdelay(10);
    if (bme680_load_calibration() != 0)
    {
        return -1;
    }
    if (bme680_write_reg_checked(0x72, 0x05) != 0)
    {
        return -1;
    }
    if (bme680_write_reg_checked(0x75, 0x00) != 0)
    {
        return -1;
    }
    if (bme680_write_reg_checked(0x70, 0x00) != 0)
    {
        return -1;
    }
    if (bme680_write_reg_checked(0x71, 0x00) != 0)
    {
        return -1;
    }

    return 0;
}

static THP_NOINLINE int read_hdc3020(struct thp_sample *sample)
{
    if (!s_hdc3020_ready)
    {
        if (hdc3020_init() == 0)
        {
            s_hdc3020_ready = 1;
        }
    }
    if (!s_hdc3020_ready || hdc3020_read(sample) != 0)
    {
        s_hdc3020_ready = 0;
        sample_clear(sample);
        return -1;
    }
    return 0;
}

static THP_NOINLINE int read_aht30(struct thp_sample *sample)
{
    if (!s_aht30_ready)
    {
        if (aht30_init() == 0)
        {
            s_aht30_ready = 1;
        }
    }
    if (!s_aht30_ready || aht30_read(sample) != 0)
    {
        s_aht30_ready = 0;
        sample_clear(sample);
        return -1;
    }
    return 0;
}

static THP_NOINLINE int read_bme280(struct thp_sample *sample)
{
    if (!s_bme280_ready)
    {
        if (bme280_init_at(BME_ADDR1) == 0)
        {
            s_bme280_ready = 1;
        }
        else
        {
            if (bme280_init_at(BME_ADDR0) == 0)
            {
                s_bme280_ready = 1;
            }
        }
    }
    if (!s_bme280_ready || bme280_read(sample) != 0)
    {
        s_bme280_ready = 0;
        sample_clear(sample);
        return -1;
    }
    return 0;
}

static THP_NOINLINE int read_bme680(struct thp_sample *sample)
{
#if THP_SENSOR_ENABLE_BME680
    if (!s_bme680_ready)
    {
        if (bme680_init_at(BME_ADDR0) == 0)
        {
            s_bme680_ready = 1;
        }
        else
        {
            if (bme680_init_at(BME_ADDR1) == 0)
            {
                s_bme680_ready = 1;
            }
        }
    }
    if (!s_bme680_ready || bme680_read(sample) != 0)
    {
        s_bme680_ready = 0;
        sample_clear(sample);
        return -1;
    }
    return 0;
#else
    sample_clear(sample);
    return -1;
#endif
}

int thp_sensor_init(void)
{
    struct thp_snapshot snapshot;

    return thp_sensor_read_all(&snapshot);
}

void thp_sensor_reset(void)
{
    s_hdc3020_ready = 0;
    s_aht30_ready = 0;
    s_bme280_ready = 0;
    s_bme680_ready = 0;
    s_no_ack_reported = 0;
}

const char *thp_sensor_active_name(void)
{
    if (s_hdc3020_ready || s_aht30_ready || s_bme280_ready || s_bme680_ready)
    {
        return "HDC3020/AHT30/BME280/BME680";
    }

    return "none";
}

int thp_sensor_has_active(void)
{
    return s_hdc3020_ready || s_aht30_ready || s_bme280_ready || s_bme680_ready;
}

int thp_sensor_read_all(struct thp_snapshot *snapshot)
{
    if (snapshot == RT_NULL)
    {
        return -1;
    }

    thp_i2c_init();
    snapshot_clear(snapshot);

    if (read_hdc3020(&snapshot->hdc3020) == 0)
    {
        snapshot->valid_count++;
    }
    if (read_aht30(&snapshot->aht30) == 0)
    {
        snapshot->valid_count++;
    }
    if (read_bme280(&snapshot->bme280) == 0)
    {
        snapshot->valid_count++;
    }
    if (read_bme680(&snapshot->bme680) == 0)
    {
        snapshot->valid_count++;
    }

    if (snapshot->valid_count == 0 && !s_no_ack_reported)
    {
        s_no_ack_reported = 1;
    }

    return (snapshot->valid_count > 0) ? 0 : -1;
}

int thp_sensor_read(struct thp_sample *sample)
{
    struct thp_snapshot snapshot;

    sample_clear(sample);
    if (sample == RT_NULL)
    {
        return -1;
    }

    if (thp_sensor_read_all(&snapshot) != 0)
    {
        return -1;
    }
    if (snapshot.hdc3020.valid)
    {
        *sample = snapshot.hdc3020;
        return 0;
    }
    if (snapshot.aht30.valid)
    {
        *sample = snapshot.aht30;
        return 0;
    }
    if (snapshot.bme280.valid)
    {
        *sample = snapshot.bme280;
        return 0;
    }
    if (snapshot.bme680.valid)
    {
        *sample = snapshot.bme680;
        return 0;
    }

    return -1;
}
