#include "thp_i2c.h"

#pragma GCC optimize ("Os")

#include <rtthread.h>

#include "board.h"
#include "i2c.h"
#include "pinmux.h"

#ifndef THP_I2C_FREQ_HZ
#define THP_I2C_FREQ_HZ 100000UL
#endif

#ifndef THP_I2C_TIMEOUT_CYCLES
#define THP_I2C_TIMEOUT_CYCLES 100000UL
#endif

#ifndef THP_I2C_TIMEOUT_MS
#define THP_I2C_TIMEOUT_MS 20
#endif

#define THP_NOINLINE __attribute__((noinline))

static int s_i2c_ready;
static int s_i2c_quiet;

#if THP_I2C_USE_HARDWARE

#define THP_I2C_ACK (1U << 3)
#define THP_I2C0    ((I2C_TypeDef *)I2C0_BASE)

static THP_NOINLINE uint16_t hw_prescaler(void)
{
    uint32_t div = 5UL * THP_I2C_FREQ_HZ;
    uint32_t pre;

    if (div == 0)
    {
        return 0;
    }

    pre = CPU_FREQ_HZ / div;
    if (pre > 0)
    {
        pre--;
    }
    if (pre > 0xFFFFUL)
    {
        pre = 0xFFFFUL;
    }

    return (uint16_t)pre;
}

static THP_NOINLINE void hw_clear_irq(void)
{
    THP_I2C0->CMD = I2C_CLR_INT;
}

static THP_NOINLINE rt_tick_t hw_timeout_ticks(void)
{
    rt_tick_t ticks = rt_tick_from_millisecond(THP_I2C_TIMEOUT_MS);

    return ticks == 0 ? 1 : ticks;
}

static THP_NOINLINE int hw_timeout_expired(rt_tick_t start, rt_tick_t timeout_ticks, uint32_t spins)
{
    if (spins >= THP_I2C_TIMEOUT_CYCLES)
    {
        return 1;
    }

    return (rt_tick_t)(rt_tick_get() - start) >= timeout_ticks;
}

static THP_NOINLINE void hw_reset_controller(void)
{
    THP_I2C0->CTR = 0;
    THP_I2C0->CMD = I2C_CLR_INT;
    THP_I2C0->CTR = I2C_CTR_EN;
    THP_I2C0->CMD = I2C_CLR_INT;
}

static THP_NOINLINE int hw_wait_done(uint8_t *status_out)
{
    rt_tick_t start = rt_tick_get();
    rt_tick_t timeout_ticks = hw_timeout_ticks();
    uint32_t spins = 0;
    uint8_t status;

    while (1)
    {
        status = (uint8_t)THP_I2C0->STATUS;
        if ((status & (I2C_STATUS_IF | I2C_STATUS_AL)) != 0)
        {
            if (status_out != RT_NULL)
            {
                *status_out = status;
            }
            hw_clear_irq();
            return (status & I2C_STATUS_AL) ? -2 : 0;
        }
        spins++;
        if (hw_timeout_expired(start, timeout_ticks, spins))
        {
            break;
        }
    }

    if (status_out != RT_NULL)
    {
        *status_out = (uint8_t)THP_I2C0->STATUS;
    }
    hw_reset_controller();
    return -1;
}

static THP_NOINLINE void backend_stop(void)
{
    rt_tick_t start = rt_tick_get();
    rt_tick_t timeout_ticks = hw_timeout_ticks();
    uint32_t spins = 0;
    uint8_t status;

    hw_clear_irq();
    THP_I2C0->CMD = I2C_STOP;
    while (1)
    {
        status = (uint8_t)THP_I2C0->STATUS;
        if ((status & I2C_STATUS_IF) != 0)
        {
            hw_clear_irq();
            return;
        }
        if ((status & I2C_STATUS_BUSY) == 0)
        {
            return;
        }
        spins++;
        if (hw_timeout_expired(start, timeout_ticks, spins))
        {
            break;
        }
    }

    hw_reset_controller();
}

static THP_NOINLINE int hw_write_cmd(uint8_t data, uint8_t command)
{
    uint8_t status = 0;
    int ret;

    hw_clear_irq();
    THP_I2C0->TX = data;
    THP_I2C0->CMD = command;
    ret = hw_wait_done(&status);
    if (ret != 0)
    {
        return -1;
    }
    if ((status & I2C_STATUS_RXACK) != 0)
    {
        return -1;
    }
    return 0;
}

static THP_NOINLINE int backend_read_byte(uint8_t *data, int send_ack, int send_stop)
{
    uint8_t command = I2C_READ;
    uint8_t status = 0;
    int ret;

    if (!send_ack)
    {
        command |= THP_I2C_ACK;
    }
    if (send_stop)
    {
        command |= I2C_STOP;
    }

    hw_clear_irq();
    THP_I2C0->CMD = command;
    ret = hw_wait_done(&status);
    if (ret != 0)
    {
        return -1;
    }

    *data = (uint8_t)THP_I2C0->RX;
    return 0;
}

static THP_NOINLINE int backend_write_byte(uint8_t data, int send_stop)
{
    uint8_t command = I2C_WRITE;

    if (send_stop)
    {
        command |= I2C_STOP;
    }
    return hw_write_cmd(data, command);
}

static THP_NOINLINE int backend_address(uint8_t addr, int read, int send_stop)
{
    uint8_t byte = (uint8_t)((addr << 1) | (read ? 1U : 0U));
    uint8_t command = I2C_START | I2C_WRITE;

    if (send_stop)
    {
        command |= I2C_STOP;
    }
    return hw_write_cmd(byte, command);
}

static THP_NOINLINE void backend_init(void)
{
    uint16_t pre = hw_prescaler();

    pinmux_select_i2c0();
    i2c_setup(THP_I2C0, pre, I2C_CTR_EN);
    hw_clear_irq();
}

#else

#ifndef THP_I2C_SOFT_DELAY_US
#if THP_I2C_FREQ_HZ > 0
#define THP_I2C_SOFT_DELAY_US ((500000UL + THP_I2C_FREQ_HZ - 1UL) / THP_I2C_FREQ_HZ)
#else
#define THP_I2C_SOFT_DELAY_US 5UL
#endif
#endif

#ifndef THP_I2C_SOFT_STRETCH_TIMEOUT_US
#define THP_I2C_SOFT_STRETCH_TIMEOUT_US 5000UL
#endif

#define THP_I2C_SCL_MASK (1UL << THP_I2C_GPIO_SCL_PIN)
#define THP_I2C_SDA_MASK (1UL << THP_I2C_GPIO_SDA_PIN)
#define THP_I2C_LINES_MASK (THP_I2C_SCL_MASK | THP_I2C_SDA_MASK)

static THP_NOINLINE void soft_delay_us(uint32_t us)
{
    volatile uint32_t loops;
    uint32_t cycles_per_us = CPU_FREQ_HZ / 1000000UL;

    if (cycles_per_us == 0)
    {
        cycles_per_us = 1;
    }

    loops = (cycles_per_us * us) / 4U;
    if (loops < us)
    {
        loops = us;
    }

    while (loops--)
    {
        __asm__ volatile ("nop");
    }
}

static THP_NOINLINE void soft_delay_half(void)
{
    soft_delay_us((uint32_t)THP_I2C_SOFT_DELAY_US);
}

static THP_NOINLINE int soft_read_line(uint32_t mask)
{
    return (GPIO0->PADIN & mask) != 0;
}

static THP_NOINLINE void soft_release_line(uint32_t mask)
{
    GPIO0->PADDIR &= ~mask;
    GPIO0->PADOUT |= mask;
}

static THP_NOINLINE void soft_drive_low(uint32_t mask)
{
    GPIO0->PADOUT &= ~mask;
    GPIO0->PADDIR |= mask;
}

static THP_NOINLINE int soft_scl_release_wait(void)
{
    uint32_t timeout = THP_I2C_SOFT_STRETCH_TIMEOUT_US;

    soft_release_line(THP_I2C_SCL_MASK);
    do
    {
        if (soft_read_line(THP_I2C_SCL_MASK))
        {
            return 0;
        }
        soft_delay_us(1);
    }
    while (--timeout);

    return -1;
}

static THP_NOINLINE void soft_scl_low(void)
{
    soft_drive_low(THP_I2C_SCL_MASK);
    soft_delay_half();
}

static THP_NOINLINE void soft_sda_low(void)
{
    soft_drive_low(THP_I2C_SDA_MASK);
}

static THP_NOINLINE void soft_sda_release(void)
{
    soft_release_line(THP_I2C_SDA_MASK);
}

static THP_NOINLINE int soft_start(void)
{
    soft_sda_release();
    if (soft_scl_release_wait() != 0)
    {
        return -1;
    }
    soft_delay_half();
    soft_sda_low();
    soft_delay_half();
    soft_scl_low();
    return 0;
}

static THP_NOINLINE void backend_stop(void)
{
    soft_sda_low();
    soft_delay_half();
    if (soft_scl_release_wait() == 0)
    {
        soft_delay_half();
    }
    soft_sda_release();
    soft_delay_half();
}

static THP_NOINLINE int soft_write_bit(int value)
{
    if (value)
    {
        soft_sda_release();
    }
    else
    {
        soft_sda_low();
    }
    soft_delay_half();
    if (soft_scl_release_wait() != 0)
    {
        soft_scl_low();
        return -1;
    }
    soft_delay_half();
    soft_scl_low();
    return 0;
}

static THP_NOINLINE int soft_read_bit(int *value)
{
    soft_sda_release();
    soft_delay_half();
    if (soft_scl_release_wait() != 0)
    {
        soft_scl_low();
        return -1;
    }
    soft_delay_half();
    *value = soft_read_line(THP_I2C_SDA_MASK) ? 1 : 0;
    soft_scl_low();
    return 0;
}

static THP_NOINLINE int soft_write_byte_raw(uint8_t data)
{
    int bit;
    int ack;

    for (bit = 7; bit >= 0; bit--)
    {
        if (soft_write_bit((data >> bit) & 1U) != 0)
        {
            return -1;
        }
    }

    soft_sda_release();
    soft_delay_half();
    if (soft_scl_release_wait() != 0)
    {
        soft_scl_low();
        return -1;
    }
    soft_delay_half();
    ack = !soft_read_line(THP_I2C_SDA_MASK);
    soft_scl_low();

    if (!ack)
    {
        return -1;
    }
    return 0;
}

static THP_NOINLINE int soft_ack_cycle(int send_ack)
{
    if (send_ack)
    {
        soft_sda_low();
    }
    else
    {
        soft_sda_release();
    }
    soft_delay_half();
    if (soft_scl_release_wait() != 0)
    {
        soft_scl_low();
        soft_sda_release();
        return -1;
    }
    soft_delay_half();
    soft_scl_low();
    soft_sda_release();
    return 0;
}

static THP_NOINLINE int soft_read_byte_raw(uint8_t *data, int send_ack)
{
    uint8_t value = 0;
    int bit_value;
    int bit;

    for (bit = 0; bit < 8; bit++)
    {
        if (soft_read_bit(&bit_value) != 0)
        {
            return -1;
        }
        value = (uint8_t)((value << 1) | (uint8_t)bit_value);
    }

    if (soft_ack_cycle(send_ack) != 0)
    {
        return -1;
    }

    *data = value;
    return 0;
}

static THP_NOINLINE int backend_address(uint8_t addr, int read, int send_stop)
{
    uint8_t byte = (uint8_t)((addr << 1) | (read ? 1U : 0U));
    int ret;

    if (soft_start() != 0)
    {
        if (send_stop)
        {
            backend_stop();
        }
        return -1;
    }

    ret = soft_write_byte_raw(byte);
    if (send_stop || ret != 0)
    {
        backend_stop();
    }
    return ret;
}

static THP_NOINLINE int backend_write_byte(uint8_t data, int send_stop)
{
    int ret = soft_write_byte_raw(data);

    if (send_stop || ret != 0)
    {
        backend_stop();
    }
    return ret;
}

static THP_NOINLINE int backend_read_byte(uint8_t *data, int send_ack, int send_stop)
{
    int ret = soft_read_byte_raw(data, send_ack);

    if (send_stop || ret != 0)
    {
        backend_stop();
    }
    return ret;
}

static THP_NOINLINE void soft_recover_bus(void)
{
    int i;

    soft_sda_release();
    soft_release_line(THP_I2C_SCL_MASK);
    soft_delay_us(50);
    if (soft_read_line(THP_I2C_SDA_MASK))
    {
        return;
    }

    for (i = 0; i < 9; i++)
    {
        soft_scl_low();
        if (soft_scl_release_wait() != 0)
        {
            break;
        }
        soft_delay_half();
        if (soft_read_line(THP_I2C_SDA_MASK))
        {
            break;
        }
    }
}

static THP_NOINLINE void backend_init(void)
{
    pinmux_select_gpio0(THP_I2C_LINES_MASK);
    GPIO0->PADDIR &= ~THP_I2C_LINES_MASK;
    GPIO0->PADOUT |= THP_I2C_LINES_MASK;

    soft_recover_bus();
    backend_stop();
}

#endif

static THP_NOINLINE void thp_i2c_ensure_ready(void)
{
    if (!s_i2c_ready)
    {
        thp_i2c_init();
    }
}

void thp_i2c_init(void)
{
    backend_init();
    s_i2c_ready = 1;
}

int thp_i2c_set_quiet(int quiet)
{
    int old_quiet = s_i2c_quiet;

    s_i2c_quiet = quiet ? 1 : 0;
    return old_quiet;
}

int thp_i2c_probe(uint8_t addr)
{
    thp_i2c_ensure_ready();
    return backend_address(addr, 0, 1);
}

int thp_i2c_probe_quiet(uint8_t addr)
{
    int ret;
    int old_quiet;

    old_quiet = thp_i2c_set_quiet(1);
    ret = thp_i2c_probe(addr);
    thp_i2c_set_quiet(old_quiet);
    return ret;
}

int thp_i2c_write(uint8_t addr, const uint8_t *data, size_t len)
{
    size_t i;

    if (len != 0 && data == RT_NULL)
    {
        return -1;
    }

    thp_i2c_ensure_ready();
    if (backend_address(addr, 0, len == 0) != 0)
    {
        if (len != 0)
        {
            backend_stop();
        }
        return -1;
    }

    for (i = 0; i < len; i++)
    {
        if (backend_write_byte(data[i], i + 1U == len) != 0)
        {
            backend_stop();
            return -1;
        }
    }

    return 0;
}

int thp_i2c_read(uint8_t addr, uint8_t *data, size_t len)
{
    size_t i;

    if (len == 0)
    {
        return 0;
    }
    if (data == RT_NULL)
    {
        return -1;
    }

    thp_i2c_ensure_ready();
    if (backend_address(addr, 1, 0) != 0)
    {
        backend_stop();
        return -1;
    }

    for (i = 0; i < len; i++)
    {
        if (backend_read_byte(&data[i], i + 1U < len, i + 1U == len) != 0)
        {
            backend_stop();
            return -1;
        }
    }

    return 0;
}

int thp_i2c_write_read(uint8_t addr,
                       const uint8_t *wdata,
                       size_t wlen,
                       uint8_t *rdata,
                       size_t rlen)
{
    size_t i;

    if (rlen == 0)
    {
        return thp_i2c_write(addr, wdata, wlen);
    }
    if ((wlen != 0 && wdata == RT_NULL) || rdata == RT_NULL)
    {
        return -1;
    }

    thp_i2c_ensure_ready();
    if (wlen != 0)
    {
        if (backend_address(addr, 0, 0) != 0)
        {
            backend_stop();
            return -1;
        }

        for (i = 0; i < wlen; i++)
        {
            if (backend_write_byte(wdata[i], 0) != 0)
            {
                backend_stop();
                return -1;
            }
        }
    }

    if (backend_address(addr, 1, 0) != 0)
    {
        backend_stop();
        return -1;
    }

    for (i = 0; i < rlen; i++)
    {
        if (backend_read_byte(&rdata[i], i + 1U < rlen, i + 1U == rlen) != 0)
        {
            backend_stop();
            return -1;
        }
    }

    return 0;
}

int thp_i2c_write_reg8(uint8_t addr, uint8_t reg, uint8_t value)
{
    uint8_t data[2];

    data[0] = reg;
    data[1] = value;
    return thp_i2c_write(addr, data, sizeof(data));
}

int thp_i2c_read_reg8(uint8_t addr, uint8_t reg, uint8_t *data, size_t len)
{
    return thp_i2c_write_read(addr, &reg, 1, data, len);
}

int thp_i2c_write_control_stream(uint8_t addr,
                                 uint8_t control,
                                 const uint8_t *data,
                                 size_t len)
{
    size_t i;

    if (len != 0 && data == RT_NULL)
    {
        return -1;
    }

    thp_i2c_ensure_ready();
    if (backend_address(addr, 0, 0) != 0)
    {
        backend_stop();
        return -1;
    }
    if (backend_write_byte(control, len == 0) != 0)
    {
        backend_stop();
        return -1;
    }

    for (i = 0; i < len; i++)
    {
        if (backend_write_byte(data[i], i + 1U == len) != 0)
        {
            backend_stop();
            return -1;
        }
    }

    return 0;
}

int thp_i2c_write_control_repeat(uint8_t addr,
                                 uint8_t control,
                                 uint8_t value,
                                 size_t len)
{
    size_t i;

    thp_i2c_ensure_ready();
    if (backend_address(addr, 0, 0) != 0)
    {
        backend_stop();
        return -1;
    }
    if (backend_write_byte(control, len == 0) != 0)
    {
        backend_stop();
        return -1;
    }

    for (i = 0; i < len; i++)
    {
        if (backend_write_byte(value, i + 1U == len) != 0)
        {
            backend_stop();
            return -1;
        }
    }

    return 0;
}
