/*
 * charge-controld: the charge limit of the kernel's battery driver, for the
 * app. Runs as root, started over the system bus.
 *
 * The kernel forgets the limit at every boot, so the setting is kept in a file
 * and written again at boot (charge-controld --apply).
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <systemd/sd-bus.h>
#include <systemd/sd-event.h>
#include <unistd.h>

#define BATTERY "/sys/class/power_supply/battery/"
#define LIMIT BATTERY "batt_full_capacity"
#define HYSTERESIS BATTERY "batt_full_capacity_hyst"
#define CONFIG_DIR "/var/lib/charge-control"
#define CONFIG CONFIG_DIR "/limit"

/* Charging resumes this far below the limit. */
#define RESUME_BELOW 5
#define NO_LIMIT 100
#define DEFAULT_LIMIT 90
/* Set in batt_misc_event while the limit holds charging back. */
#define MISC_FULL_CAPACITY 0x01000000L
#define IDLE_USEC (30 * 1000000ULL)

/* Goes before every path, for the tests. */
static const char *root = "";

static int read_text(const char *path, char *buf, size_t size)
{
    char full[256];
    ssize_t n;
    int fd;

    snprintf(full, sizeof(full), "%s%s", root, path);
    fd = open(full, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return -errno;
    n = read(fd, buf, size - 1);
    close(fd);
    if (n < 0)
        return -EIO;
    buf[n] = 0;
    buf[strcspn(buf, "\n")] = 0;
    return 0;
}

static int read_number(const char *path, long *value)
{
    char buf[64], *end;
    int r = read_text(path, buf, sizeof(buf));

    if (r < 0)
        return r;
    *value = strtol(buf, &end, 0);
    return end == buf ? -EINVAL : 0;
}

static int write_number(const char *path, long value)
{
    char full[256], buf[32];
    int fd, len, r = 0;

    snprintf(full, sizeof(full), "%s%s", root, path);
    fd = open(full, O_WRONLY | O_CLOEXEC);
    if (fd < 0)
        return -errno;
    len = snprintf(buf, sizeof(buf), "%ld\n", value);
    if (write(fd, buf, len) != len)
        r = errno ? -errno : -EIO;
    if (close(fd) < 0 && r == 0)
        r = -errno;
    return r;
}

static int valid(long limit)
{
    return limit == 80 || limit == 85 || limit == 90 || limit == 95 || limit == NO_LIMIT;
}

static long load(void)
{
    long limit;

    return read_number(CONFIG, &limit) == 0 && valid(limit) ? limit : DEFAULT_LIMIT;
}

/* Replaced whole, so that a crash leaves the old setting or the new one. */
static int save(long limit)
{
    char dir[256], path[256], temporary[256];
    FILE *f;
    int r = 0;

    snprintf(dir, sizeof(dir), "%s%s", root, CONFIG_DIR);
    snprintf(path, sizeof(path), "%s%s", root, CONFIG);
    snprintf(temporary, sizeof(temporary), "%s%s.new", root, CONFIG);
    if (mkdir(dir, 0755) < 0 && errno != EEXIST)
        return -errno;
    f = fopen(temporary, "we");
    if (!f)
        return -errno;
    if (fprintf(f, "%ld\n", limit) < 0 || fflush(f) != 0 || fsync(fileno(f)) < 0)
        r = -EIO;
    if (fclose(f) != 0 && r == 0)
        r = -EIO;
    if (r == 0 && rename(temporary, path) < 0)
        r = -errno;
    return r;
}

static int supported(void)
{
    long value;

    return read_number(LIMIT, &value) == 0 && read_number(HYSTERESIS, &value) == 0;
}

/* Whether the kernel has what is asked for; 0 is no limit to it too. */
static int applied(long limit)
{
    long now, hysteresis;

    if (read_number(LIMIT, &now) < 0 || read_number(HYSTERESIS, &hysteresis) < 0)
        return 0;
    if (limit == NO_LIMIT)
        return now == NO_LIMIT || now == 0;
    return now == limit && hysteresis == RESUME_BELOW;
}

static int apply(long limit)
{
    int r;

    if (!supported())
        return -EOPNOTSUPP;
    r = write_number(HYSTERESIS, RESUME_BELOW);
    if (r == 0)
        r = write_number(LIMIT, limit);
    if (r == 0 && !applied(limit))
        r = -EIO;
    return r;
}

/* The setting is stored only once the kernel has taken it. */
static int set_limit(long limit)
{
    int r;

    if (!valid(limit))
        return -EINVAL;
    r = apply(limit);
    return r < 0 ? r : save(limit);
}

static int plugged(void)
{
    static const char *const sources[] = { "ac", "usb", "wireless" };
    char path[96];
    long online;

    for (size_t i = 0; i < sizeof(sources) / sizeof(*sources); i++) {
        snprintf(path, sizeof(path), "/sys/class/power_supply/%s/online", sources[i]);
        if (read_number(path, &online) == 0 && online == 1)
            return 1;
    }
    return 0;
}

static void describe(char *buf, size_t size)
{
    char status[32];
    const char *what = "idle";
    long capacity = -1, misc = 0, limit = load();

    read_number(BATTERY "capacity", &capacity);
    read_number(BATTERY "batt_misc_event", &misc);
    if (read_text(BATTERY "status", status, sizeof(status)) < 0)
        status[0] = 0;
    if (misc & MISC_FULL_CAPACITY)
        what = "paused";
    else if (!strcmp(status, "Charging"))
        what = "charging";
    else if (!strcmp(status, "Full"))
        what = "full";
    else if (plugged())
        what = "plugged";
    snprintf(buf, size,
             "{\"supported\":%s,\"applied\":%s,\"limit\":%ld,\"capacity\":%ld,\"state\":\"%s\"}",
             supported() ? "true" : "false", applied(limit) ? "true" : "false", limit, capacity, what);
}

static int touched(void *userdata)
{
    sd_event_source *idle = userdata;
    uint64_t now;

    sd_event_now(sd_event_source_get_event(idle), CLOCK_MONOTONIC, &now);
    sd_event_source_set_time(idle, now + IDLE_USEC);
    return sd_event_source_set_enabled(idle, SD_EVENT_ONESHOT);
}

static int method_get_state(sd_bus_message *m, void *userdata, sd_bus_error *error)
{
    char state[192];

    (void)error;
    touched(userdata);
    describe(state, sizeof(state));
    return sd_bus_reply_method_return(m, "s", state);
}

static int method_set_limit(sd_bus_message *m, void *userdata, sd_bus_error *error)
{
    uint32_t limit;
    int r = sd_bus_message_read(m, "u", &limit);

    if (r < 0)
        return r;
    touched(userdata);
    r = set_limit(limit);
    if (r < 0)
        return sd_bus_error_set_errno(error, r);
    return sd_bus_reply_method_return(m, "");
}

static const sd_bus_vtable vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD("GetState", "", "s", method_get_state, SD_BUS_VTABLE_UNPRIVILEGED),
    /* 80, 85, 90, 95, or 100 for no limit */
    SD_BUS_METHOD("SetLimit", "u", "", method_set_limit, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_VTABLE_END
};

static int leave(sd_event_source *s, uint64_t usec, void *userdata)
{
    (void)usec;
    (void)userdata;
    return sd_event_exit(sd_event_source_get_event(s), 0);
}

static int serve(void)
{
    sd_event *event = NULL;
    sd_event_source *idle = NULL;
    sd_bus *bus = NULL;
    uint64_t now;
    int r;

    if ((r = sd_event_default(&event)) < 0 || (r = sd_event_now(event, CLOCK_MONOTONIC, &now)) < 0 ||
        (r = sd_event_add_time(event, &idle, CLOCK_MONOTONIC, now + IDLE_USEC, 0, leave, NULL)) < 0 ||
        (r = sd_bus_open_system(&bus)) < 0 ||
        (r = sd_bus_add_object_vtable(bus, NULL, "/org/asteroidos/ChargeControl",
                                      "org.asteroidos.ChargeControl1", vtable, idle)) < 0 ||
        (r = sd_bus_attach_event(bus, event, 0)) < 0 ||
        (r = sd_bus_set_exit_on_disconnect(bus, 1)) < 0 ||
        (r = sd_bus_request_name(bus, "org.asteroidos.ChargeControl", 0)) < 0 ||
        (r = sd_event_loop(event)) < 0)
        fprintf(stderr, "%s\n", strerror(-r));
    sd_bus_flush_close_unref(bus);
    sd_event_source_unref(idle);
    sd_event_unref(event);
    return r < 0 ? 1 : 0;
}

int main(int argc, char **argv)
{
    char state[192];
    int r = 0;

    if (getenv("CHARGE_CONTROL_ROOT"))
        root = getenv("CHARGE_CONTROL_ROOT");
    if (argc == 1)
        return serve();
    if (argc == 2 && !strcmp(argv[1], "--apply")) {
        r = apply(load());
    } else if (argc == 2 && !strcmp(argv[1], "--state")) {
        describe(state, sizeof(state));
        puts(state);
    } else if (argc == 3 && !strcmp(argv[1], "--set")) {
        r = set_limit(strtol(argv[2], NULL, 10));
    } else {
        fprintf(stderr, "usage: %s [--apply | --state | --set <80|85|90|95|100>]\n", argv[0]);
        return 2;
    }
    if (r < 0)
        fprintf(stderr, "%s\n", strerror(-r));
    return r < 0 ? 1 : 0;
}
