#include <rtthread.h>
#include <finsh.h>

#pragma GCC optimize ("Os")

#include "thp_i2c.h"
#include "thp_oled.h"
#include "thp_sensor.h"

#define THP_AUTO_STACK_SIZE 4096
#define THP_AUTO_PRIORITY   22
#define THP_AUTO_TIMESLICE  10
#define THP_AUTO_MAX_INTERVAL_S 3600U

static struct rt_semaphore s_thp_lock;
static int s_thp_lock_ready;
static struct thp_snapshot s_last_snapshot;
static int s_have_last_snapshot;
static rt_thread_t s_thp_auto_thread;
static volatile int s_thp_auto_enabled;
static unsigned int s_thp_auto_interval_s;

static void thp_lock_init_once(void)
{
    if (!s_thp_lock_ready)
    {
        rt_sem_init(&s_thp_lock, "thplk", 1, RT_IPC_FLAG_FIFO);
        s_thp_lock_ready = 1;
    }
}

static int arg_eq(const char *arg, const char *expect)
{
    return rt_strcmp(arg, expect) == 0;
}

static int parse_u32_arg(const char *arg, unsigned int *value)
{
    unsigned int acc = 0;

    if (arg == RT_NULL || *arg == '\0' || value == RT_NULL)
    {
        return -1;
    }

    while (*arg != '\0')
    {
        if (*arg < '0' || *arg > '9')
        {
            return -1;
        }
        acc = acc * 10U + (unsigned int)(*arg - '0');
        if (acc > THP_AUTO_MAX_INTERVAL_S)
        {
            return -1;
        }
        arg++;
    }

    if (acc == 0)
    {
        return -1;
    }

    *value = acc;
    return 0;
}

static int arg_is_zero(const char *arg)
{
    return arg != RT_NULL && arg[0] == '0' && arg[1] == '\0';
}

static int parse_interval_arg(const char *arg, unsigned int *interval_s)
{
    if (arg_is_zero(arg))
    {
        *interval_s = 0;
        return 0;
    }

    return parse_u32_arg(arg, interval_s);
}

static void print_centi(int value)
{
    unsigned int abs_value;

    if (value < 0)
    {
        abs_value = (unsigned int)(-value);
        rt_kprintf("-%u.%02u", abs_value / 100U, abs_value % 100U);
    }
    else
    {
        abs_value = (unsigned int)value;
        rt_kprintf("%u.%02u", abs_value / 100U, abs_value % 100U);
    }
}

static void print_sample(const char *prefix, const struct thp_sample *sample, int oled_ret)
{
    rt_kprintf("[%s] ", prefix);
    if (sample == RT_NULL || !sample->valid)
    {
        rt_kprintf("offline");
    }
    else
    {
        rt_kprintf("%s temp=", sample->sensor);
        print_centi(sample->temp_centi);
        rt_kprintf(" C humidity=");
        print_centi(sample->humid_centi);
        rt_kprintf(" %%RH");
        if (sample->pressure_valid)
        {
            rt_kprintf(" pressure=%d Pa", sample->pressure_pa);
        }
        if (sample->gas_valid)
        {
            rt_kprintf(" gas=%d ohm", sample->gas_ohm);
        }
    }

    if (oled_ret != 0)
    {
        rt_kprintf(" oled=offline");
    }
    rt_kprintf("\n");
}

static void print_snapshot(const char *prefix, const struct thp_snapshot *snapshot, int oled_ret)
{
    if (snapshot == RT_NULL || snapshot->valid_count <= 0)
    {
        rt_kprintf("[%s] no supported environment sensor found on sensor I2C bus", prefix);
        if (oled_ret != 0)
        {
            rt_kprintf(" oled=offline");
        }
        rt_kprintf("\n");
        return;
    }

    if (snapshot->hdc3020.valid)
    {
        print_sample(prefix, &snapshot->hdc3020, oled_ret);
        oled_ret = 0;
    }
    if (snapshot->aht30.valid)
    {
        print_sample(prefix, &snapshot->aht30, oled_ret);
        oled_ret = 0;
    }
    if (snapshot->bme280.valid)
    {
        print_sample(prefix, &snapshot->bme280, oled_ret);
        oled_ret = 0;
    }
    if (snapshot->bme680.valid)
    {
        print_sample(prefix, &snapshot->bme680, oled_ret);
    }
}

static int thp_refresh(const char *prefix, int print_result, int auto_enabled, int quiet)
{
    struct thp_snapshot snapshot;
    int sensor_ret;
    int oled_ret;
    int old_sensor_quiet;
    int old_i2c_quiet;

    thp_lock_init_once();
    if (rt_sem_take(&s_thp_lock, RT_WAITING_FOREVER) != RT_EOK)
    {
        return -1;
    }

    old_sensor_quiet = thp_sensor_set_quiet(quiet);
    old_i2c_quiet = thp_i2c_set_quiet(quiet);

    sensor_ret = thp_sensor_read_all(&snapshot);
    oled_ret = thp_oled_show_snapshot(&snapshot, auto_enabled);

    if (snapshot.valid_count > 0)
    {
        s_last_snapshot = snapshot;
        s_have_last_snapshot = 1;
    }
    else
    {
        s_have_last_snapshot = 0;
    }

    if (print_result)
    {
        print_snapshot(prefix, &snapshot, oled_ret);
    }

    thp_i2c_set_quiet(old_i2c_quiet);
    thp_sensor_set_quiet(old_sensor_quiet);

    rt_sem_release(&s_thp_lock);
    return (sensor_ret == 0) ? 0 : -1;
}

static void thp_auto_wait_interval(void)
{
    unsigned int remain_ms = s_thp_auto_interval_s * 1000U;

    while (s_thp_auto_enabled && remain_ms > 0)
    {
        unsigned int step_ms = remain_ms > 100U ? 100U : remain_ms;

        rt_thread_mdelay((rt_int32_t)step_ms);
        remain_ms -= step_ms;
    }
}

static void thp_auto_thread_entry(void *parameter)
{
    (void)parameter;

    while (s_thp_auto_enabled)
    {
        (void)thp_refresh("thp:auto", 0, 1, 1);
        thp_auto_wait_interval();
    }

    s_thp_auto_thread = RT_NULL;
}

static int thp_auto_start(unsigned int interval_s)
{
    thp_lock_init_once();

    s_thp_auto_interval_s = interval_s;
    s_thp_auto_enabled = 1;

    if (s_thp_auto_thread != RT_NULL)
    {
        rt_kprintf("[thp] OLED background refresh interval=%u s\n", interval_s);
        return 0;
    }

    s_thp_auto_thread = rt_thread_create("thpauto",
                                         thp_auto_thread_entry,
                                         RT_NULL,
                                         THP_AUTO_STACK_SIZE,
                                         THP_AUTO_PRIORITY,
                                         THP_AUTO_TIMESLICE);
    if (s_thp_auto_thread == RT_NULL)
    {
        s_thp_auto_enabled = 0;
        rt_kprintf("[thp] failed to create background refresh thread\n");
        return -1;
    }

    rt_thread_startup(s_thp_auto_thread);
    rt_kprintf("[thp] OLED background refresh interval=%u s\n", interval_s);
    return 0;
}

static int thp_auto_stop(void)
{
    int was_enabled = s_thp_auto_enabled || (s_thp_auto_thread != RT_NULL);

    s_thp_auto_enabled = 0;

    thp_lock_init_once();
    if (rt_sem_take(&s_thp_lock, RT_WAITING_FOREVER) == RT_EOK)
    {
        (void)thp_oled_show_message("THP AUTO:off", "MSH control");
        rt_sem_release(&s_thp_lock);
    }

    rt_kprintf("[thp] OLED background refresh %s\n", was_enabled ? "stopped" : "already off");
    return 0;
}

static void thp_print_usage(void)
{
    rt_kprintf("usage:\n");
    rt_kprintf("  thp [read|once]        read once, print result and refresh OLED\n");
    rt_kprintf("  thp <seconds>          refresh OLED periodically in background\n");
    rt_kprintf("  thp auto <seconds>     refresh OLED periodically in background\n");
    rt_kprintf("  thp off|stop           stop background OLED refresh\n");
    rt_kprintf("  thp status|reset\n");
}

static void thp_print_status(void)
{
    rt_kprintf("[thp] sensor=%s auto=%s interval=%u s\n",
               thp_sensor_active_name(),
               s_thp_auto_enabled ? "on" : "off",
               s_thp_auto_interval_s);
    if (s_have_last_snapshot)
    {
        print_snapshot("thp:last", &s_last_snapshot, 0);
    }
}

static int thp_cmd(int argc, char **argv)
{
    if (argc <= 1 || arg_eq(argv[1], "once") || arg_eq(argv[1], "read"))
    {
        return thp_refresh("thp", 1, 0, 0);
    }

    if (arg_eq(argv[1], "off") || arg_eq(argv[1], "stop") || arg_eq(argv[1], "disable"))
    {
        return thp_auto_stop();
    }

    if (arg_eq(argv[1], "auto") || arg_eq(argv[1], "interval"))
    {
        unsigned int interval_s;

        if (argc < 3 || parse_interval_arg(argv[2], &interval_s) != 0)
        {
            thp_print_usage();
            return -1;
        }
        if (interval_s == 0)
        {
            return thp_auto_stop();
        }
        return thp_auto_start(interval_s);
    }

    if (arg_eq(argv[1], "status"))
    {
        thp_print_status();
        return 0;
    }

    if (arg_eq(argv[1], "reset"))
    {
        thp_sensor_reset();
        s_have_last_snapshot = 0;
        rt_kprintf("[thp] sensor state reset\n");
        return 0;
    }

    if (argc == 2)
    {
        unsigned int interval_s;

        if (parse_interval_arg(argv[1], &interval_s) == 0)
        {
            if (interval_s == 0)
            {
                return thp_auto_stop();
            }
            return thp_auto_start(interval_s);
        }
    }

    thp_print_usage();
    return -1;
}
MSH_CMD_EXPORT_ALIAS(thp_cmd, thp, read temperature humidity and pressure sensors then update OLED);

static int thp_app_init(void)
{
    thp_lock_init_once();
    return 0;
}
INIT_APP_EXPORT(thp_app_init);
