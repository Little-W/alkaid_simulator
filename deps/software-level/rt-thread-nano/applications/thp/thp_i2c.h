#ifndef THP_I2C_H
#define THP_I2C_H

#include <stddef.h>
#include <stdint.h>

/*
 * THP_I2C_USE_HARDWARE:
 *   1: use the APB I2C0 controller routed to GPIO0.18/19.
 *   0: use software open-drain I2C on THP_I2C_GPIO_SCL_PIN/SDA_PIN.
 */
#if defined(THP_I2C_USE_HW) && !defined(THP_I2C_USE_HARDWARE)
#define THP_I2C_USE_HARDWARE THP_I2C_USE_HW
#endif

#ifndef THP_I2C_USE_HARDWARE
#define THP_I2C_USE_HARDWARE 0
#endif

#ifndef THP_I2C_GPIO_SCL_PIN
#define THP_I2C_GPIO_SCL_PIN 18
#endif

#ifndef THP_I2C_GPIO_SDA_PIN
#define THP_I2C_GPIO_SDA_PIN 19
#endif

void thp_i2c_init(void);
int thp_i2c_set_quiet(int quiet);
int thp_i2c_probe(uint8_t addr);
int thp_i2c_probe_quiet(uint8_t addr);
int thp_i2c_write(uint8_t addr, const uint8_t *data, size_t len);
int thp_i2c_read(uint8_t addr, uint8_t *data, size_t len);
int thp_i2c_write_read(uint8_t addr,
                       const uint8_t *wdata,
                       size_t wlen,
                       uint8_t *rdata,
                       size_t rlen);
int thp_i2c_write_reg8(uint8_t addr, uint8_t reg, uint8_t value);
int thp_i2c_read_reg8(uint8_t addr, uint8_t reg, uint8_t *data, size_t len);
int thp_i2c_write_control_stream(uint8_t addr,
                                 uint8_t control,
                                 const uint8_t *data,
                                 size_t len);
int thp_i2c_write_control_repeat(uint8_t addr,
                                 uint8_t control,
                                 uint8_t value,
                                 size_t len);

#endif /* THP_I2C_H */
