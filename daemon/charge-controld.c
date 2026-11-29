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

#define NAME "org.asteroidos.ChargeControl"
#define BATTERY "/sys/class/power_supply/battery/"
#define LIMIT BATTERY "batt_full_capacity"
#define HYSTERESIS BATTERY "batt_full_capacity_hyst"
#define CONFIG_DIR "/var/lib/charge-control"
#define CONFIG CONFIG_DIR "/setting"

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
    ssize_t n;
    int fd, len, r = 0;

    snprintf(full, sizeof(full), "%s%s", root, path);
    fd = open(full, O_WRONLY | O_CLOEXEC);
    if (fd < 0)
        return -errno;
    len = snprintf(buf, sizeof(buf), "%ld\n", value);
    n = write(fd, buf, len);
    if (n != len)
        r = n < 0 ? -errno : -EIO;
    if (close(fd) < 0 && r == 0)
        r = -errno;
    return r;
}

/* What the user chose. Turned off, it keeps the limit to go back to. */
struct setting {
    int enabled;
    long limit;
};

static int valid(long limit)
{
    return limit == 80 || limit == 85 || limit == 90 || limit == 95;
}

static struct setting load(void)
{
    struct setting s = { 1, DEFAULT_LIMIT }, stored;
    char buf[64], state[8];

    if (read_text(CONFIG, buf, sizeof(buf)) == 0 &&
        sscanf(buf, "%7s %ld", state, &stored.limit) == 2 && valid(stored.limit) &&
        (!strcmp(state, "on") || !strcmp(state, "off"))) {
        s.enabled = !strcmp(state, "on");
        s.limit = stored.limit;
    }
    return s;
}

static long kernel_limit(struct setting s)
{
    return s.enabled ? s.limit : NO_LIMIT;
}

/* Replaced whole, so that a crash leaves the old setting or the new one. */
static int save(struct setting s)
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
    if (fprintf(f, "%s %ld\n", s.enabled ? "on" : "off", s.limit) < 0 || fflush(f) != 0 || fsync(fileno(f)) < 0)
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
static int applied(struct setting s)
{
    long now, hysteresis;

    if (read_number(LIMIT, &now) < 0 || read_number(HYSTERESIS, &hysteresis) < 0)
        return 0;
    if (!s.enabled)
        return now == NO_LIMIT || now == 0;
    return now == s.limit && hysteresis == RESUME_BELOW;
}

static int apply(struct setting s)
{
    int r;

    if (!supported())
        return -EOPNOTSUPP;
    r = write_number(HYSTERESIS, RESUME_BELOW);
    if (r == 0)
        r = write_number(LIMIT, kernel_limit(s));
    if (r == 0 && !applied(s))
        r = -EIO;
    return r;
}

/* Stored only once the kernel has taken it, and taken back if it cannot be. */
static int set(struct setting s)
{
    struct setting before = load();
    int r;

    if (!valid(s.limit))
        return -EINVAL;
    r = apply(s);
    if (r == 0)
        r = save(s);
    if (r < 0 && supported())
        apply(before);
    return r;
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
    struct setting s = load();
    long capacity = -1, misc = 0;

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
             "{\"supported\":%s,\"applied\":%s,\"enabled\":%s,\"limit\":%ld,\"capacity\":%ld,\"state\":\"%s\"}",
             supported() ? "true" : "false", applied(s) ? "true" : "false", s.enabled ? "true" : "false",
             s.limit, capacity, what);
}

static int touched(sd_event_source *idle)
{
    uint64_t now;

    sd_event_now(sd_event_source_get_event(idle), CLOCK_MONOTONIC, &now);
    sd_event_source_set_time(idle, now + IDLE_USEC);
    return sd_event_source_set_enabled(idle, SD_EVENT_ONESHOT);
}

static int method_get_state(sd_bus_message *m, void *userdata, sd_bus_error *error)
{
    char state[224];

    (void)error;
    touched(userdata);
    /* as when the write at boot failed */
    if (supported() && !applied(load())) {
        int r = apply(load());

        if (r < 0)
            fprintf(stderr, "the limit was not taken: %s\n", strerror(-r));
    }
    describe(state, sizeof(state));
    return sd_bus_reply_method_return(m, "s", state);
}

static int method_set(sd_bus_message *m, void *userdata, sd_bus_error *error)
{
    struct setting s;
    uint32_t limit;
    int enabled, r = sd_bus_message_read(m, "bu", &enabled, &limit);

    if (r < 0)
        return r;
    touched(userdata);
    s.enabled = enabled;
    s.limit = limit;
    r = set(s);
    if (r < 0)
        return sd_bus_error_set_errno(error, r);
    return sd_bus_reply_method_return(m, "");
}

static const sd_bus_vtable vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD("GetState", "", "s", method_get_state, SD_BUS_VTABLE_UNPRIVILEGED),
    /* enabled, and 80, 85, 90 or 95 */
    SD_BUS_METHOD("Set", "bu", "", method_set, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_VTABLE_END
};

static int leave(sd_event_source *s, uint64_t usec, void *userdata)
{
    sd_bus *bus = *(sd_bus **)userdata;

    (void)usec;
    /* Given back first, so that a later call starts the service again, and
     * what came before is still answered. */
    sd_bus_release_name(bus, NAME);
    while (sd_bus_process(bus, NULL) > 0)
        ;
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
        (r = sd_event_add_time(event, &idle, CLOCK_MONOTONIC, now + IDLE_USEC, 0, leave, &bus)) < 0 ||
        (r = sd_bus_open_system(&bus)) < 0 ||
        (r = sd_bus_add_object_vtable(bus, NULL, "/org/asteroidos/ChargeControl",
                                      "org.asteroidos.ChargeControl1", vtable, idle)) < 0 ||
        (r = sd_bus_attach_event(bus, event, 0)) < 0 ||
        (r = sd_bus_set_exit_on_disconnect(bus, 1)) < 0 ||
        (r = sd_bus_request_name(bus, NAME, 0)) < 0 ||
        (r = sd_event_loop(event)) < 0)
        fprintf(stderr, "%s\n", strerror(-r));
    sd_bus_flush_close_unref(bus);
    sd_event_source_unref(idle);
    sd_event_unref(event);
    return r < 0 ? 1 : 0;
}

int main(int argc, char **argv)
{
    char state[224];
    struct setting s;
    int r = 0;

    if (getenv("CHARGE_CONTROL_ROOT"))
        root = getenv("CHARGE_CONTROL_ROOT");
    s = load();
    if (argc == 1)
        return serve();
    if (argc == 2 && !strcmp(argv[1], "--apply")) {
        r = apply(s);
    } else if (argc == 2 && !strcmp(argv[1], "--state")) {
        describe(state, sizeof(state));
        puts(state);
    } else if (argc == 3 && !strcmp(argv[1], "--set")) {
        s.enabled = strcmp(argv[2], "off") != 0;
        if (s.enabled)
            s.limit = strtol(argv[2], NULL, 10);
        r = set(s);
    } else {
        fprintf(stderr, "usage: %s [--apply | --state | --set <80|85|90|95|off>]\n", argv[0]);
        return 2;
    }
    if (r < 0)
        fprintf(stderr, "%s\n", strerror(-r));
    return r < 0 ? 1 : 0;
}
