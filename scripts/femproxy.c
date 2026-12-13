/*
 * FEMProxy.exe — обход сбоя второго порта решателя T-FLEX Анализ под Wine.
 *
 * Подтверждённая последовательность (WINEDEBUG=+winsock, FEMEngine.exe):
 * решатель печатает оба порта, bind+listen+accept read-порта и только
 * потом bind write-порта. Ранний connect к ещё не открытому write-порту
 * занимает его, bind возвращает STATUS_ACCESS_DENIED (0xc0000022),
 * решатель печатает «Engine exception: I/O error» и выходит.
 *
 * Прокси слушает оба порта клиента на 127.0.0.1 и печатает их только
 * после listen. Настоящий FEMEngine.exe (файл рядом, не изменяется)
 * запускается на двух других локальных портах. Байты не подменяются.
 * После read-соединения write не пробуется connect-ом: ждём
 * MIB_TCP_STATE_LISTEN этого pid в GetExtendedTcpTable и только потом
 * один connect. Неудача write — новый процесс и новая пара портов.
 *
 * Сборка: scripts/build-femproxy.sh
 * Самопроверка сокетов (без решателя): FEMProxy.exe --self-test
 * Успех сокетов — не приёмка численного расчёта.
 */
#define WIN32_LEAN_AND_MEAN
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0601
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <shellapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>

#define CLIENT_ACCEPT_MS 120000
#define SOLVER_CONNECT_MS 20000
#define SOLVER_DRAIN_MS 30000
#define SOLVER_ATTEMPTS 8

static FILE *lg;
static HANDLE g_job = NULL;
static HANDLE g_proc = NULL;
static volatile LONG g_stop = 0;
static int g_handler = 0;
static SOCKET g_close[8];
static int g_nclose = 0;

static void logf_(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    if (lg) {
        vfprintf(lg, fmt, ap);
        fputc('\n', lg);
        fflush(lg);
    }
    va_end(ap);
}

static int stopping(void) {
    return InterlockedCompareExchange(&g_stop, 0, 0) != 0;
}

static void track(SOCKET s) {
    if (s != INVALID_SOCKET && g_nclose < 8)
        g_close[g_nclose++] = s;
}

static void close_sock(SOCKET *sp) {
    SOCKET s;
    int i;
    if (!sp || *sp == INVALID_SOCKET)
        return;
    s = *sp;
    for (i = 0; i < g_nclose; i++) {
        if (g_close[i] == s)
            g_close[i] = INVALID_SOCKET;
    }
    closesocket(s);
    *sp = INVALID_SOCKET;
}

static void close_tracked(void) {
    int i;
    for (i = 0; i < g_nclose; i++) {
        if (g_close[i] != INVALID_SOCKET) {
            closesocket(g_close[i]);
            g_close[i] = INVALID_SOCKET;
        }
    }
}

static void no_inherit(HANDLE h) {
    if (h && h != INVALID_HANDLE_VALUE)
        SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0);
}

static FILE *open_log(void) {
    wchar_t dir[MAX_PATH], path[MAX_PATH];
    DWORD n = GetTempPathW(MAX_PATH, dir);
    if (!n || n >= MAX_PATH)
        return NULL;
    _snwprintf(path, MAX_PATH, L"%lsfem-proxy.log", dir);
    return _wfopen(path, L"a");
}

static int send_all(SOCKET s, const char *buf, int len) {
    int off = 0;
    while (off < len) {
        int n = send(s, buf + off, len - off, 0);
        if (n <= 0)
            return -1;
        off += n;
    }
    return 0;
}

static SOCKET listener_on(unsigned short port) {
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in a;
    if (s == INVALID_SOCKET)
        return s;
    no_inherit((HANDLE)s);
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = htons(port);
    if (bind(s, (struct sockaddr *)&a, sizeof a) != 0) {
        logf_("bind 127.0.0.1:%u failed %d", port, WSAGetLastError());
        closesocket(s);
        return INVALID_SOCKET;
    }
    if (listen(s, 8) != 0) {
        logf_("listen %u failed %d", port, WSAGetLastError());
        closesocket(s);
        return INVALID_SOCKET;
    }
    return s;
}

/* Порт остаётся занятым, пока сокет не закрыт. Клиентские слушатели
 * остаются на 127.0.0.1; резерв — тоже loopback, это лучшее усилие,
 * не wildcard. */
static int reserve_port(SOCKET *held) {
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in a;
    int len = sizeof a;
    int port = 0;
    if (s == INVALID_SOCKET)
        return 0;
    no_inherit((HANDLE)s);
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;
    if (bind(s, (struct sockaddr *)&a, sizeof a) != 0) {
        closesocket(s);
        return 0;
    }
    if (getsockname(s, (struct sockaddr *)&a, &len) != 0) {
        closesocket(s);
        return 0;
    }
    port = ntohs(a.sin_port);
    *held = s;
    return port;
}

static SOCKET connect_once(unsigned short port) {
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in a;
    if (s == INVALID_SOCKET)
        return s;
    no_inherit((HANDLE)s);
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = htons(port);
    if (connect(s, (struct sockaddr *)&a, sizeof a) != 0) {
        closesocket(s);
        return INVALID_SOCKET;
    }
    return s;
}

/* Только read-порт, который решатель уже слушает. На write connect
 * как проба запрещён: он бьёт в порт до bind. */
static SOCKET connect_retry(unsigned short port, HANDLE proc, int ms) {
    DWORD start = GetTickCount();
    for (;;) {
        SOCKET s;
        if (stopping())
            return INVALID_SOCKET;
        if (proc && WaitForSingleObject(proc, 0) == WAIT_OBJECT_0)
            return INVALID_SOCKET;
        s = connect_once(port);
        if (s != INVALID_SOCKET)
            return s;
        if (GetTickCount() - start >= (DWORD)ms)
            return INVALID_SOCKET;
        Sleep(50);
    }
}

/* LISTEN у pid на port. connect не вызывает. dwLocalPort — network order. */
static int pid_listens(DWORD pid, unsigned short port) {
    MIB_TCPTABLE_OWNER_PID *table = NULL;
    DWORD size = 0;
    DWORD err = ERROR_INVALID_PARAMETER;
    int tries;
    int found = 0;

    if (pid == 0 || port == 0)
        return 0;
    for (tries = 0; tries < 5; tries++) {
        size = 0;
        err = GetExtendedTcpTable(NULL, &size, FALSE, AF_INET,
                                  TCP_TABLE_OWNER_PID_LISTENER, 0);
        if (err != ERROR_INSUFFICIENT_BUFFER || size < sizeof(DWORD)) {
            free(table);
            return 0;
        }
        free(table);
        table = (MIB_TCPTABLE_OWNER_PID *)malloc(size);
        if (!table)
            return 0;
        err = GetExtendedTcpTable(table, &size, FALSE, AF_INET,
                                  TCP_TABLE_OWNER_PID_LISTENER, 0);
        if (err == NO_ERROR)
            break;
        if (err != ERROR_INSUFFICIENT_BUFFER) {
            free(table);
            return 0;
        }
    }
    if (err != NO_ERROR || !table || size <= sizeof(DWORD)) {
        free(table);
        return 0;
    }
    {
        DWORD max_rows = (DWORD)((size - (DWORD)sizeof(DWORD)) / sizeof(MIB_TCPROW_OWNER_PID));
        DWORD n = table->dwNumEntries;
        DWORD i;
        if (n > max_rows)
            n = max_rows;
        for (i = 0; i < n; i++) {
            MIB_TCPROW_OWNER_PID *row = &table->table[i];
            unsigned short lp = ntohs((unsigned short)(row->dwLocalPort & 0xffffu));
            if (row->dwOwningPid == pid && lp == port &&
                row->dwState == (DWORD)MIB_TCP_STATE_LISTEN) {
                found = 1;
                break;
            }
        }
    }
    free(table);
    return found;
}

/* Ждёт LISTEN write-порта у pid решателя. connect не вызывает. */
static int wait_listen(DWORD pid, HANDLE proc, unsigned short port, int ms) {
    DWORD start = GetTickCount();
    for (;;) {
        if (stopping())
            return 0;
        if (proc && WaitForSingleObject(proc, 0) == WAIT_OBJECT_0)
            return 0;
        if (pid_listens(pid, port))
            return 1;
        if (GetTickCount() - start >= (DWORD)ms) {
            if (stopping())
                return 0;
            if (proc && WaitForSingleObject(proc, 0) == WAIT_OBJECT_0)
                return 0;
            return pid_listens(pid, port);
        }
        Sleep(50);
    }
}

static SOCKET accept_to(SOCKET ls, int ms) {
    DWORD start = GetTickCount();
    if (ms < 0)
        ms = 0;
    for (;;) {
        fd_set f;
        struct timeval tv;
        DWORD elapsed;
        int left;
        int slice;
        int r;
        SOCKET s;
        if (stopping())
            return INVALID_SOCKET;
        elapsed = GetTickCount() - start;
        if (elapsed >= (DWORD)ms)
            return INVALID_SOCKET;
        left = (int)((DWORD)ms - elapsed);
        slice = left > 200 ? 200 : left;
        FD_ZERO(&f);
        FD_SET(ls, &f);
        tv.tv_sec = slice / 1000;
        tv.tv_usec = (slice % 1000) * 1000;
        r = select((int)ls + 1, &f, NULL, NULL, &tv);
        if (r > 0) {
            s = accept(ls, NULL, NULL);
            if (s != INVALID_SOCKET)
                no_inherit((HANDLE)s);
            return s;
        }
        if (r < 0)
            return INVALID_SOCKET;
    }
}

typedef struct {
    SOCKET from;
    SOCKET to;
    volatile LONG64 bytes;
    const char *tag;
    volatile LONG ended; /* 1 — чистый EOF, -1 — обрыв, 0 — ещё идёт */
} Pump;

static DWORD WINAPI pump_fn(LPVOID arg) {
    Pump *p = (Pump *)arg;
    char buf[65536];
    for (;;) {
        int n = recv(p->from, buf, (int)sizeof buf, 0);
        if (n <= 0) {
            shutdown(p->to, SD_SEND);
            logf_("%s eof err=%d", p->tag, n < 0 ? WSAGetLastError() : 0);
            InterlockedExchange(&p->ended, n == 0 ? 1 : -1);
            break;
        }
        if (send_all(p->to, buf, n) != 0) {
            shutdown(p->to, SD_SEND);
            logf_("%s send failed %d", p->tag, WSAGetLastError());
            InterlockedExchange(&p->ended, -1);
            break;
        }
        InterlockedExchangeAdd64(&p->bytes, n);
    }
    return 0;
}

/* Единственное место, где закрывается job и убивается процесс. */
static void release_solver(PROCESS_INFORMATION *pi) {
    HANDLE proc = g_proc;
    HANDLE extra = NULL;
    if (pi && pi->hProcess && pi->hProcess != g_proc)
        extra = pi->hProcess;
    if (proc) {
        if (WaitForSingleObject(proc, 0) == WAIT_TIMEOUT) {
            TerminateProcess(proc, 1);
            WaitForSingleObject(proc, 5000);
        }
        CloseHandle(proc);
    }
    if (extra) {
        if (WaitForSingleObject(extra, 0) == WAIT_TIMEOUT) {
            TerminateProcess(extra, 1);
            WaitForSingleObject(extra, 5000);
        }
        CloseHandle(extra);
    }
    g_proc = NULL;
    if (pi) {
        pi->hProcess = NULL;
        if (pi->hThread) {
            CloseHandle(pi->hThread);
            pi->hThread = NULL;
        }
    }
    if (g_job) {
        CloseHandle(g_job);
        g_job = NULL;
    }
}

static BOOL WINAPI on_ctrl(DWORD type) {
    (void)type;
    InterlockedExchange(&g_stop, 1);
    return TRUE;
}

/* Потоки, которые уже завершились, в множество не входят — иначе
 * WaitForMultipleObjects возвращается сразу и цикл крутится без паузы.
 * proc_open == 0, когда процесс уже учтён и ждать его дескриптор нельзя. */
static DWORD wait_live(HANDLE proc, int proc_open, HANDLE *threads, int nthreads,
                       DWORD timeout) {
    HANDLE hs[5];
    int n = 0;
    int i;
    if (proc_open && proc)
        hs[n++] = proc;
    for (i = 0; i < nthreads; i++) {
        if (threads[i] && WaitForSingleObject(threads[i], 0) == WAIT_TIMEOUT && n < 5)
            hs[n++] = threads[i];
    }
    if (n == 0)
        return WAIT_TIMEOUT;
    return WaitForMultipleObjects((DWORD)n, hs, FALSE, timeout);
}

static int threads_running(HANDLE *threads, int n) {
    int i;
    for (i = 0; i < n; i++) {
        if (threads[i] && WaitForSingleObject(threads[i], 0) == WAIT_TIMEOUT)
            return 1;
    }
    return 0;
}

/* Сокеты уже закрыты, либо потоки уже вышли. Иначе INFINITE не сдвинется. */
static void join_threads(HANDLE *threads, int n) {
    HANDLE live[4];
    int k = 0;
    int i;
    for (i = 0; i < n; i++) {
        if (threads[i] && WaitForSingleObject(threads[i], 0) == WAIT_TIMEOUT && k < 4)
            live[k++] = threads[i];
    }
    if (k > 0)
        WaitForMultipleObjects((DWORD)k, live, TRUE, SOLVER_DRAIN_MS);
    for (i = 0; i < n; i++) {
        if (!threads[i])
            continue;
        if (WaitForSingleObject(threads[i], 0) == WAIT_TIMEOUT)
            WaitForSingleObject(threads[i], INFINITE);
        CloseHandle(threads[i]);
        threads[i] = NULL;
    }
}

static int engine_path(wchar_t *out, DWORD cap) {
    DWORD n = GetModuleFileNameW(NULL, out, cap);
    wchar_t *slash;
    if (!n || n >= cap)
        return 0;
    slash = wcsrchr(out, L'\\');
    if (!slash)
        return 0;
    if ((size_t)(slash + 1 - out) + 13 >= cap)
        return 0;
    wcscpy(slash + 1, L"FEMEngine.exe");
    if (GetFileAttributesW(out) == INVALID_FILE_ATTRIBUTES)
        return 0;
    return 1;
}

static int put_w(wchar_t *dst, size_t cap, size_t *used, wchar_t ch) {
    if (*used + 1 >= cap)
        return 0;
    dst[(*used)++] = ch;
    dst[*used] = L'\0';
    return 1;
}

static int put_nw(wchar_t *dst, size_t cap, size_t *used, wchar_t ch, unsigned n) {
    while (n--) {
        if (!put_w(dst, cap, used, ch))
            return 0;
    }
    return 1;
}

/* Аргумент в кавычках по правилам CommandLineToArgvW: внутренние кавычки
 * экранируются, обратные слэши перед кавычкой (и перед нашей закрывающей)
 * удваиваются. */
static int append_quoted(wchar_t *dst, size_t cap, size_t *used, const wchar_t *arg) {
    const wchar_t *p;
    if (!put_w(dst, cap, used, L' ') || !put_w(dst, cap, used, L'"'))
        return 0;
    p = arg ? arg : L"";
    for (;;) {
        unsigned nbs = 0;
        while (*p == L'\\') {
            nbs++;
            p++;
        }
        if (*p == L'\0') {
            if (!put_nw(dst, cap, used, L'\\', nbs * 2))
                return 0;
            break;
        }
        if (*p == L'"') {
            if (!put_nw(dst, cap, used, L'\\', nbs * 2 + 1) ||
                !put_w(dst, cap, used, L'"'))
                return 0;
            p++;
            continue;
        }
        if (!put_nw(dst, cap, used, L'\\', nbs) || !put_w(dst, cap, used, *p))
            return 0;
        p++;
    }
    return put_w(dst, cap, used, L'"');
}

static int build_cmd(wchar_t *cmd, size_t cap, const wchar_t *engine,
                      int read_port, int write_port, int argcw, wchar_t **argvw) {
    size_t used = 0;
    int i, nw;
    nw = _snwprintf(cmd, cap, L"\"%ls\" %d %d", engine, read_port, write_port);
    if (nw < 0 || (size_t)nw >= cap)
        return 0;
    used = (size_t)nw;
    for (i = 3; i < argcw; i++) {
        if (!append_quoted(cmd, cap, &used, argvw[i]))
            return 0;
    }
    return 1;
}

/* Процесс создаётся suspended. Resume — после того, как вызывающий
 * отпустит зарезервированные порты. */
static int launch_solver(const wchar_t *cmd, PROCESS_INFORMATION *pi) {
    STARTUPINFOW su;
    SECURITY_ATTRIBUTES sa;
    wchar_t tmpdir[MAX_PATH], reallog[MAX_PATH];
    HANDLE hlog = INVALID_HANDLE_VALUE;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION lim;
    wchar_t *mutable;

    memset(pi, 0, sizeof *pi);
    memset(&su, 0, sizeof su);
    su.cb = sizeof su;
    memset(&sa, 0, sizeof sa);
    sa.nLength = sizeof sa;
    sa.bInheritHandle = TRUE;
    if (GetTempPathW(MAX_PATH, tmpdir))
        _snwprintf(reallog, MAX_PATH, L"%lsfem-real.log", tmpdir);
    else
        wcscpy(reallog, L"fem-real.log");
    hlog = CreateFileW(reallog, FILE_APPEND_DATA,
                        FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_ALWAYS,
                        FILE_ATTRIBUTE_NORMAL, NULL);
    if (hlog != INVALID_HANDLE_VALUE) {
        su.dwFlags |= STARTF_USESTDHANDLES;
        su.hStdOutput = hlog;
        su.hStdError = hlog;
        su.hStdInput = NULL;
    }
    mutable = _wcsdup(cmd);
    if (!mutable) {
        if (hlog != INVALID_HANDLE_VALUE)
            CloseHandle(hlog);
        return 0;
    }
    if (!CreateProcessW(NULL, mutable, NULL, NULL, TRUE, CREATE_SUSPENDED,
                         NULL, NULL, &su, pi)) {
        logf_("CreateProcess failed %lu", GetLastError());
        free(mutable);
        if (hlog != INVALID_HANDLE_VALUE)
            CloseHandle(hlog);
        memset(pi, 0, sizeof *pi);
        return 0;
    }
    free(mutable);
    if (hlog != INVALID_HANDLE_VALUE)
        CloseHandle(hlog);
    g_proc = pi->hProcess;
    g_job = CreateJobObjectW(NULL, NULL);
    if (g_job) {
        memset(&lim, 0, sizeof lim);
        lim.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (!SetInformationJobObject(g_job, JobObjectExtendedLimitInformation,
                                      &lim, sizeof lim) ||
            !AssignProcessToJobObject(g_job, pi->hProcess)) {
            logf_("job object failed %lu", GetLastError());
        }
    }
    logf_("solver pid=%lu", pi->dwProcessId);
    return 1;
}

static int resume_solver(PROCESS_INFORMATION *pi) {
    DWORD r;
    DWORD err = 0;
    if (!pi || !pi->hThread)
        return 0;
    r = ResumeThread(pi->hThread);
    if (r == (DWORD)-1)
        err = GetLastError();
    CloseHandle(pi->hThread);
    pi->hThread = NULL;
    if (r == (DWORD)-1) {
        logf_("ResumeThread failed %lu", err);
        return 0;
    }
    return 1;
}

static int self_test_quote(void) {
    wchar_t *extras[8];
    wchar_t *av[11];
    wchar_t cmd[4096];
    wchar_t **got = NULL;
    int ngot = 0;
    int i;
    int ok = 1;
    extras[0] = L"plain";
    extras[1] = L"has space";
    extras[2] = L"a\"b";
    extras[3] = L"trail\\";
    extras[4] = L"q\\\"x";
    extras[5] = L"";
    extras[6] = L"a\\b";
    extras[7] = L"end\\\\";
    av[0] = L"FEMProxy.exe";
    av[1] = L"9";
    av[2] = L"8";
    for (i = 0; i < 8; i++)
        av[3 + i] = extras[i];
    if (!build_cmd(cmd, 4096, L"C:\\Program Files\\FEMEngine.exe", 1, 2, 11, av))
        return 1;
    got = CommandLineToArgvW(cmd, &ngot);
    if (!got)
        return 1;
    if (ngot != 11 || wcscmp(got[0], L"C:\\Program Files\\FEMEngine.exe") != 0 ||
        wcscmp(got[1], L"1") != 0 || wcscmp(got[2], L"2") != 0)
        ok = 0;
    for (i = 0; ok && i < 8; i++) {
        if (wcscmp(got[3 + i], extras[i]) != 0)
            ok = 0;
    }
    LocalFree(got);
    if (!ok)
        logf_("self-test quote failed");
    return ok ? 0 : 1;
}

static int self_test(void) {
    SOCKET held = INVALID_SOCKET;
    SOCKET ls = INVALID_SOCKET;
    SOCKET cs = INVALID_SOCKET;
    SOCKET ss = INVALID_SOCKET;
    int port;
    int rc = 1;
    char outb[4] = {'p', 'i', 'n', 'g'};
    char inb[4];
    int n;

    if (self_test_quote() != 0)
        return 1;
    port = reserve_port(&held);
    if (!port)
        return 1;
    closesocket(held);
    held = INVALID_SOCKET;
    ls = listener_on((unsigned short)port);
    if (ls == INVALID_SOCKET)
        return 1;
    if (!pid_listens(GetCurrentProcessId(), (unsigned short)port)) {
        logf_("self-test listen pid not in tcp table");
        goto done;
    }
    cs = connect_once((unsigned short)port);
    ss = accept_to(ls, 2000);
    if (cs == INVALID_SOCKET || ss == INVALID_SOCKET)
        goto done;
    if (send_all(cs, outb, 4) != 0)
        goto done;
    n = recv(ss, inb, 4, 0);
    if (n != 4 || memcmp(inb, outb, 4) != 0)
        goto done;
    printf("femproxy self-test ok\n");
    fflush(stdout);
    rc = 0;
done:
    if (cs != INVALID_SOCKET)
        closesocket(cs);
    if (ss != INVALID_SOCKET)
        closesocket(ss);
    if (ls != INVALID_SOCKET)
        closesocket(ls);
    return rc;
}

int main(void) {
    int code = 1;
    int wsa = 0;
    int argcw = 0;
    int in_port = 0;
    int out_port = 0;
    int attempt;
    int ok = 0;
    int nthreads = 0;
    int i;
    wchar_t **argvw = NULL;
    wchar_t engine[32768];
    wchar_t cmd[32768];
    WSADATA wsa_data;
    SOCKET lin = INVALID_SOCKET, lout = INVALID_SOCKET;
    SOCKET sin = INVALID_SOCKET, sout = INVALID_SOCKET;
    SOCKET cin = INVALID_SOCKET, cout = INVALID_SOCKET;
    PROCESS_INFORMATION pi;
    Pump pumps[4];
    HANDLE threads[4];

    memset(&pi, 0, sizeof pi);
    memset(pumps, 0, sizeof pumps);
    for (i = 0; i < 4; i++)
        threads[i] = NULL;

    lg = open_log();
    logf_("=== proxy start ===");
    if (WSAStartup(MAKEWORD(2, 2), &wsa_data) != 0)
        goto done;
    wsa = 1;
    argvw = CommandLineToArgvW(GetCommandLineW(), &argcw);
    if (!argvw)
        goto done;
    if (argcw >= 2 && wcscmp(argvw[1], L"--self-test") == 0) {
        code = self_test();
        goto done;
    }
    if (argcw < 3) {
        logf_("need read and write ports");
        goto done;
    }
    in_port = _wtoi(argvw[1]);
    out_port = _wtoi(argvw[2]);
    if (in_port <= 0 || in_port > 65535 || out_port <= 0 || out_port > 65535 ||
        in_port == out_port) {
        logf_("bad ports");
        goto done;
    }
    if (!engine_path(engine, 32768)) {
        logf_("FEMEngine.exe not found beside proxy");
        goto done;
    }
    if (!SetConsoleCtrlHandler(on_ctrl, TRUE)) {
        logf_("SetConsoleCtrlHandler failed %lu", GetLastError());
        goto done;
    }
    g_handler = 1;

    lin = listener_on((unsigned short)in_port);
    lout = listener_on((unsigned short)out_port);
    if (lin != INVALID_SOCKET)
        track(lin);
    if (lout != INVALID_SOCKET)
        track(lout);
    if (lin == INVALID_SOCKET || lout == INVALID_SOCKET) {
        logf_("client listen failed");
        goto done;
    }
    printf("FE port read: %d\nFE port write: %d\n", in_port, out_port);
    fflush(stdout);
    logf_("listening client read=%d write=%d", in_port, out_port);

    for (attempt = 0; attempt < SOLVER_ATTEMPTS && !stopping(); attempt++) {
        SOCKET hold_r = INVALID_SOCKET, hold_w = INVALID_SOCKET;
        int rin = 0, rout = 0;
        int cmd_bad = 0;
        int launched = 0;

        sin = INVALID_SOCKET;
        sout = INVALID_SOCKET;
        rin = reserve_port(&hold_r);
        rout = reserve_port(&hold_w);
        if (!rin || !rout || rin == rout) {
            logf_("port allocation failed");
            goto release_attempt;
        }
        if (!build_cmd(cmd, 32768, engine, rin, rout, argcw, argvw)) {
            logf_("command line too long");
            cmd_bad = 1;
            goto release_attempt;
        }
        logf_("solver attempt %d ports %d %d", attempt + 1, rin, rout);
        launched = launch_solver(cmd, &pi);
        /* CreateProcess уже вернулся. Отпустить порты до старта кода решателя. */
        if (hold_r != INVALID_SOCKET) {
            closesocket(hold_r);
            hold_r = INVALID_SOCKET;
        }
        if (hold_w != INVALID_SOCKET) {
            closesocket(hold_w);
            hold_w = INVALID_SOCKET;
        }
        if (!launched || !resume_solver(&pi))
            goto release_attempt;
        sin = connect_retry((unsigned short)rin, pi.hProcess, SOLVER_CONNECT_MS);
        if (sin == INVALID_SOCKET) {
            logf_("connect solver read failed");
            goto release_attempt;
        }
        no_inherit((HANDLE)sin);
        logf_("connected solver read");
        if (!wait_listen(pi.dwProcessId, pi.hProcess, (unsigned short)rout,
                         SOLVER_CONNECT_MS)) {
            logf_("solver write not listening");
            goto release_attempt;
        }
        sout = connect_once((unsigned short)rout);
        if (sout == INVALID_SOCKET) {
            logf_("connect solver write failed");
            goto release_attempt;
        }
        no_inherit((HANDLE)sout);
        track(sin);
        track(sout);
        logf_("connected solver write");
        ok = 1;

    release_attempt:
        if (hold_r != INVALID_SOCKET)
            closesocket(hold_r);
        if (hold_w != INVALID_SOCKET)
            closesocket(hold_w);
        if (ok)
            break;
        close_sock(&sin);
        close_sock(&sout);
        release_solver(&pi);
        memset(&pi, 0, sizeof pi);
        if (cmd_bad)
            break;
    }
    if (!ok || stopping()) {
        if (!ok)
            logf_("solver ports not connected");
        goto done;
    }

    cin = accept_to(lin, CLIENT_ACCEPT_MS);
    if (cin == INVALID_SOCKET) {
        logf_("accept client read failed");
        goto done;
    }
    track(cin);
    logf_("accepted client read");
    cout = accept_to(lout, CLIENT_ACCEPT_MS);
    if (cout == INVALID_SOCKET) {
        logf_("accept client write failed");
        goto done;
    }
    track(cout);
    logf_("accepted client write");

    pumps[0].from = cin;
    pumps[0].to = sin;
    pumps[0].tag = "client->solver read";
    pumps[1].from = sin;
    pumps[1].to = cin;
    pumps[1].tag = "solver->client read";
    pumps[2].from = cout;
    pumps[2].to = sout;
    pumps[2].tag = "client->solver write";
    pumps[3].from = sout;
    pumps[3].to = cout;
    pumps[3].tag = "solver->client write";
    for (i = 0; i < 4; i++) {
        threads[i] = CreateThread(NULL, 0, pump_fn, &pumps[i], 0, NULL);
        if (!threads[i]) {
            logf_("CreateThread failed %lu", GetLastError());
            nthreads = i;
            goto done;
        }
    }
    nthreads = 4;
    {
        int proc_open = 1;
        int truncated = 0;
        DWORD proc_code = 1;
        DWORD drain_start = 0;
        int draining = 0;

        while (!stopping()) {
            DWORD timeout;
            DWORD wr;
            if (!threads_running(threads, nthreads))
                break;
            if (proc_open &&
                WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0) {
                proc_open = 0;
                draining = 1;
                drain_start = GetTickCount();
                if (!GetExitCodeProcess(pi.hProcess, &proc_code))
                    proc_code = 1;
                logf_("solver exited %lu", proc_code);
                /* Сокеты не закрывать: насосы дочитывают хвост до EOF. */
                continue;
            }
            if (draining) {
                DWORD elapsed = GetTickCount() - drain_start;
                if (elapsed >= (DWORD)SOLVER_DRAIN_MS) {
                    truncated = 1;
                    logf_("drain timeout");
                    break;
                }
                timeout = SOLVER_DRAIN_MS - elapsed;
            } else {
                timeout = 200;
            }
            wr = wait_live(pi.hProcess, proc_open, threads, nthreads, timeout);
            if (wr == WAIT_FAILED) {
                logf_("wait failed %lu", GetLastError());
                truncated = 1;
                break;
            }
        }
        if (stopping())
            truncated = 1;
        /* Все четыре потока уже на EOF — не ждать CLIENT_ACCEPT_MS.
         * Живому процессу даётся только SOLVER_DRAIN_MS. */
        if (!truncated && proc_open && !threads_running(threads, nthreads) &&
            !stopping()) {
            if (WaitForSingleObject(pi.hProcess, SOLVER_DRAIN_MS) == WAIT_OBJECT_0) {
                proc_open = 0;
                if (!GetExitCodeProcess(pi.hProcess, &proc_code))
                    proc_code = 1;
                logf_("solver exited %lu", proc_code);
            }
        }
        logf_("bytes client->solver read=%lld write=%lld solver->client read=%lld write=%lld",
              (long long)pumps[0].bytes, (long long)pumps[2].bytes,
              (long long)pumps[1].bytes, (long long)pumps[3].bytes);
        if (threads_running(threads, nthreads))
            truncated = 1;
        if (!truncated && !proc_open && proc_code == 0) {
            int streams_ok = 1;
            for (i = 0; i < 4; i++) {
                if (pumps[i].ended != 1)
                    streams_ok = 0;
            }
            if (streams_ok && !stopping())
                code = 0;
        }
        if (code != 0)
            logf_("proxy failed exit=%lu truncated=%d stop=%d",
                  proc_code, truncated, stopping());
    }

done:
    if (g_handler) {
        SetConsoleCtrlHandler(on_ctrl, FALSE);
        g_handler = 0;
    }
    /* Насосы ещё в recv: сначала закрыть сокеты и дождаться потоков,
     * потом убить живой процесс. Иначе (ранний отказ) — сразу terminate. */
    if (threads_running(threads, nthreads)) {
        close_sock(&sin);
        close_sock(&sout);
        close_sock(&cin);
        close_sock(&cout);
        close_sock(&lin);
        close_sock(&lout);
        close_tracked();
        join_threads(threads, nthreads);
        nthreads = 0;
    }
    release_solver(&pi);
    close_sock(&sin);
    close_sock(&sout);
    close_sock(&cin);
    close_sock(&cout);
    close_sock(&lin);
    close_sock(&lout);
    close_tracked();
    if (nthreads > 0) {
        join_threads(threads, nthreads);
        nthreads = 0;
    }
    if (argvw) {
        LocalFree(argvw);
        argvw = NULL;
    }
    logf_("=== proxy end ===");
    if (lg) {
        fclose(lg);
        lg = NULL;
    }
    if (wsa)
        WSACleanup();
    return code;
}
