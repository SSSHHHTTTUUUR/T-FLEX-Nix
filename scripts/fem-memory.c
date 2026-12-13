// Linux: следим только за новым процессом Wine, запускающим FEMEngine.
// pidfd сохраняет привязку к процессу даже при повторном использовании PID.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static long read_kib(const char *path, const char *key)
{
    FILE *f = fopen(path, "re");
    if (!f)
        return -1;
    char line[256];
    long value = -1;
    while (fgets(line, sizeof line, f))
        if (!strncmp(line, key, strlen(key)) &&
            sscanf(line + strlen(key), "%ld", &value) == 1)
            break;
    fclose(f);
    return value;
}

// MemAvailable не включает подкачку. Учитываем только файлы подкачки,
// чтобы заполненная zram не считалась независимым запасом памяти.
static long file_swap_free(FILE *f)
{
    char line[8192], type[32];
    long size, used, total = 0;
    while (fgets(line, sizeof line, f))
        if (sscanf(line, "%*s %31s %ld %ld", type, &size, &used) == 3 &&
            !strcmp(type, "file") && size > used)
            total += size - used;
    return total;
}

static int limited_scope(void)
{
    FILE *f = fopen("/proc/self/cgroup", "re");
    if (!f)
        return 0;
    char group[4096], path[4200];
    int ok = fscanf(f, "0::%4095s", group) == 1;
    fclose(f);
    if (!ok || !strstr(group, "/app-tflex.slice/"))
        return 0;
    snprintf(path, sizeof path, "/sys/fs/cgroup%s/memory.max", group);
    if (read_kib(path, "") <= 0)
        return 0;
    snprintf(path, sizeof path, "/sys/fs/cgroup%s/memory.swap.max", group);
    f = fopen(path, "re");
    if (!f)
        return 0;
    char value[32];
    ok = fgets(value, sizeof value, f) && !strcmp(value, "max\n");
    fclose(f);
    return ok;
}

static int reserve_exhausted(long avail, long reserve, long hard, int adaptive,
                             long disk_free, long pressure)
{
    if (avail >= reserve)
        return 0;
    // PSI full avg10 — доля времени простоя всех задач за 10 секунд, в %.
    return !adaptive || avail < 512L * 1024 || disk_free < hard + reserve ||
           pressure < 0 || pressure >= 5;
}

static void report(pid_t pid, const char *event, long used, long avail, const char *message)
{
    const char *path = getenv("TFLEX_FEM_LOG");
    int fd = path ? open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600) : -1;
    dprintf(fd < 0 ? 2 : fd, "%ld pid=%d %s used_kib=%ld available_kib=%ld\n",
            time(NULL), pid, event, used, avail);
    if (fd >= 0)
        close(fd);
    if (message && fork() == 0) {
        unsetenv("LD_PRELOAD");
        unsetenv("LD_LIBRARY_PATH");
        execlp("notify-send", "notify-send", "-u", "critical", "T-FLEX Анализ", message, NULL);
        _exit(127);
    }
}

static void monitor(pid_t pid, long soft, long hard, long reserve)
{
    // Не удерживать сокеты Wine и файлы проекта после завершения решателя.
    if (close_range(3, ~0U, 0) < 0)
        _exit(1);
    signal(SIGCHLD, SIG_IGN);
    int fd = syscall(SYS_pidfd_open, pid, 0);
    if (getppid() != pid)
        _exit(0);
    if (fd < 0) {
        report(pid, "pidfd-error", -1, -1, "Не удалось включить защиту памяти.");
        _exit(1);
    }
    struct pollfd watch = { .fd = fd, .events = POLLIN };
    char path[64];
    snprintf(path, sizeof path, "/proc/%d/status", pid);
    long peak = 0, avail = -1;
    const char *mode = getenv("TFLEX_FEM_RESERVE");
    int adaptive = (!mode || !strcmp(mode, "auto")) && limited_scope();
    int warned = 0, logged_swap = 0;
    for (;;) {
        long rss = read_kib(path, "VmRSS:");
        long swap = read_kib(path, "VmSwap:");
        avail = read_kib("/proc/meminfo", "MemAvailable:");
        if (rss < 0 || swap < 0 || avail < 0) {
            if (poll(&watch, 1, 100) == 0)
                report(pid, "read-error", peak, avail, "Недоступны данные о памяти решателя.");
            break;
        }
        long used = rss + swap;
        if (!peak)
            report(pid, "start", used, avail, NULL);
        if (used > peak)
            peak = used;
        long disk_free = 0, pressure = -1;
        if (adaptive && avail < reserve && used < hard) {
            FILE *swaps = fopen("/proc/swaps", "re");
            if (swaps) {
                disk_free = file_swap_free(swaps);
                fclose(swaps);
            }
            pressure = read_kib("/proc/pressure/memory", "full avg10=");
        }
        if (used >= hard || reserve_exhausted(avail, reserve, hard, adaptive, disk_free, pressure)) {
            int limit = used >= hard;
            if (syscall(SYS_pidfd_send_signal, fd, SIGKILL, NULL, 0) == 0)
                report(pid, limit ? "limit" : "reserve", used, avail,
                       limit ? "Расчёт остановлен. Достигнут лимит памяти решателя."
                             : "Расчёт остановлен. Мало доступной памяти системы.");
            else if (errno != ESRCH)
                report(pid, "signal-error", used, avail, "Не удалось остановить решатель.");
            break;
        }
        if (!logged_swap && avail < reserve) {
            logged_swap = 1;
            report(pid, "swap-reserve", used, avail, NULL);
        }
        // Размер сетки при запуске неизвестен. Предупреждаем по факту расхода.
        if (!warned && used >= soft) {
            warned = 1;
            report(pid, "warning", used, avail, "Решатель приблизился к лимиту памяти.");
        }
        int rc;
        do {
            rc = poll(&watch, 1, 100);
        } while (rc < 0 && errno == EINTR);
        if (rc != 0)
            break;
    }
    report(pid, "peak", peak, avail, NULL);
    _exit(0);
}

static const char *filename(const char *s)
{
    const char *p = strrchr(s, '/');
    if (p)
        s = p + 1;
    p = strrchr(s, '\\');
    return p ? p + 1 : s;
}

__attribute__((constructor)) static void guard(int argc, char **argv, char **env)
{
    (void)env;
    if (argc < 2 || strcasecmp(filename(argv[1]), "FEMEngine.exe"))
        return;
    const char *name = filename(argv[0]);
    if (strcmp(name, "wine") && strcmp(name, "wine64"))
        return;
    const char *config = getenv("TFLEX_FEM_LIMITS");
    long soft, hard, reserve;
    if (!config || sscanf(config, "%ld:%ld:%ld", &soft, &hard, &reserve) != 3 ||
        soft <= 0 || hard <= soft || reserve <= 0 || hard > 1048576 || reserve > 1048576)
        return;
    unsetenv("TFLEX_FEM_LIMITS");
    pid_t pid = getpid();
    pid_t child = fork();
    if (child == 0)
        monitor(pid, soft * 1024, hard * 1024, reserve * 1024);
    if (child < 0)
        perror("T-FLEX: FEM memory guard");
}
