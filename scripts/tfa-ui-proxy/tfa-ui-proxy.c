/*
 * TFMesh.dll proxy for T-FLEX CAD 18 (Wine).
 *
 * T-FLEX loads TFMesh.dll early, but TFAnalysisUI.dll (the UI of express
 * analysis) is never loaded: it is not listed in Applications.ini and
 * TFAnalysis.dll does not import it. This proxy keeps the original TFMesh.dll
 * as TFMesh_real.dll and forwards its only export.
 *
 * TFMesh_real.dll is loaded synchronously in DllMain, during T-FLEX's plugin
 * load pass, so its init callback (TFRegisterInitCallback) runs before the
 * "TFMesh" application is started and registers the named callback
 * SimmetrixMeshGenerateCallback. Loading it later from a helper thread leaves
 * Apply a silent no-op. TFAnalysisUI.dll is loaded later on the CAD GUI thread
 * (via a thread hook) once the main window is ready.
 *
 * Build: ./build.sh. Install/rollback: ./enable.sh / ./disable.sh.
 */
typedef unsigned short wchar_t;
typedef void *HINSTANCE;
typedef void *HMODULE;
typedef void *HWND;
typedef void *HANDLE;
typedef void *LPVOID;
typedef int BOOL;
typedef unsigned long DWORD;
typedef unsigned int UINT;
typedef long LONG;
typedef long long LRESULT;
typedef unsigned long long WPARAM;
typedef long long LPARAM;
typedef unsigned long long ULONG_PTR;

#define WINAPI __stdcall
#define CALLBACK __stdcall
#define DLL_PROCESS_ATTACH 1
#define MAX_PATH 260
#define CP_UTF8 65001u

#define OPEN_ALWAYS 4
#define FILE_APPEND_DATA 0x00000004
#define FILE_SHARE_READ 0x00000001
#define FILE_SHARE_WRITE 0x00000002
#define FILE_ATTRIBUTE_NORMAL 0x00000080

#define WM_NULL 0x0000
#define SMTO_ABORTIFHUNG 0x0002
#define WH_CALLWNDPROC 4

typedef struct { LONG left, top, right, bottom; } RECT;
typedef LRESULT (CALLBACK *HOOKPROC)(int, WPARAM, LPARAM);

__declspec(dllimport) HMODULE WINAPI LoadLibraryW(const wchar_t *);
__declspec(dllimport) DWORD WINAPI GetCurrentThreadId(void);
__declspec(dllimport) DWORD WINAPI GetWindowThreadProcessId(HWND, DWORD *);
__declspec(dllimport) HANDLE WINAPI CreateThread(void *, ULONG_PTR,
    DWORD (WINAPI *)(void *), void *, unsigned long, unsigned long *);
__declspec(dllimport) DWORD WINAPI Sleep(DWORD);
__declspec(dllimport) DWORD WINAPI GetLastError(void);
__declspec(dllimport) DWORD WINAPI GetTickCount(void);
__declspec(dllimport) DWORD WINAPI GetCurrentProcessId(void);
__declspec(dllimport) DWORD WINAPI GetModuleFileNameW(HINSTANCE, wchar_t *, DWORD);
__declspec(dllimport) HANDLE WINAPI CreateFileA(const char *, DWORD, DWORD, void *,
                                                DWORD, DWORD, HANDLE);
__declspec(dllimport) BOOL WINAPI WriteFile(HANDLE, const void *, DWORD, DWORD *, void *);
__declspec(dllimport) int WINAPI WideCharToMultiByte(UINT, DWORD, const wchar_t *, int,
                                                     char *, int, const char *, int *);
__declspec(dllimport) BOOL WINAPI EnumWindows(BOOL (CALLBACK *)(HWND, LPARAM), LPARAM);
__declspec(dllimport) BOOL WINAPI IsWindowVisible(HWND);
__declspec(dllimport) int WINAPI GetWindowTextW(HWND, wchar_t *, int);
__declspec(dllimport) int WINAPI GetClassNameW(HWND, wchar_t *, int);
__declspec(dllimport) BOOL WINAPI GetWindowRect(HWND, RECT *);
__declspec(dllimport) LRESULT WINAPI SendMessageTimeoutW(HWND, UINT, WPARAM, LPARAM,
    UINT, UINT, ULONG_PTR *);
__declspec(dllimport) void *WINAPI SetWindowsHookExW(int, HOOKPROC, HINSTANCE, DWORD);
__declspec(dllimport) BOOL WINAPI UnhookWindowsHookEx(void *);
__declspec(dllimport) LRESULT WINAPI CallNextHookEx(void *, int, WPARAM, LPARAM);

static HINSTANCE proxy_instance;
static HANDLE log_file;
static int log_tried;

/* ---- tiny logger: C:\tfa-ui-proxy.log (append) ------------------------- */

static char line[2048];
static DWORD line_len;

static void log_flush(void)
{
    DWORD written;
    if (line_len == 0) return;
    if (!log_tried) {
        log_tried = 1;
        log_file = CreateFileA("C:\\tfa-ui-proxy.log", FILE_APPEND_DATA,
                               FILE_SHARE_READ | FILE_SHARE_WRITE, 0, OPEN_ALWAYS,
                               FILE_ATTRIBUTE_NORMAL, 0);
    }
    if (log_file && log_file != (HANDLE)-1)
        WriteFile(log_file, line, line_len, &written, 0);
    line_len = 0;
}

static void log_s(const char *s)
{
    while (*s && line_len < sizeof(line) - 4) line[line_len++] = *s++;
}

static void log_num_dec(unsigned long v)
{
    char b[24];
    int i = 23;
    b[i] = 0;
    do { b[--i] = (char)('0' + v % 10); v /= 10; } while (v && i > 0);
    log_s(b + i);
}

static void log_begin(const char *msg)
{
    line_len = 0;
    log_s("[");
    log_num_dec(GetTickCount());
    log_s("] ");
    log_s(msg);
}

static void log_end(void)
{
    log_s("\r\n");
    log_flush();
}

/* UTF-8 text of a wide string, truncated to the log line. */
static void log_w(const wchar_t *w)
{
    char b[512];
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, b, sizeof(b) - 1, 0, 0);
    if (n > 0) {
        b[n] = 0;
        log_s(b);
    }
}

/* ---- loading siblings of the proxy from its own directory --------------- */

static void sibling_path(const wchar_t *name, wchar_t *path_out)
{
    wchar_t path[MAX_PATH];
    DWORD n, i, j;
    n = GetModuleFileNameW(proxy_instance, path, MAX_PATH);
    if (n == 0 || n >= MAX_PATH) n = 0;
    for (i = n; i > 0; i--)
        if (path[i - 1] == '\\' || path[i - 1] == '/') break;
    for (j = 0; name[j] && i + j < MAX_PATH - 1; j++) path[i + j] = name[j];
    path[i + j] = 0;
    for (j = 0; path[j] && j < MAX_PATH - 1; j++) path_out[j] = path[j];
    path_out[j] = 0;
}

/* ---- readiness: visible main window of this very process ---------------- */

static HWND ready_window;

static int starts_with(const wchar_t *s, const wchar_t *prefix)
{
    while (*prefix)
        if (*s++ != *prefix++) return 0;
    return 1;
}

static BOOL CALLBACK find_main_window(HWND h, LPARAM unused)
{
    wchar_t title[512];
    RECT r;
    LRESULT result = 0;
    DWORD pid = 0;
    (void)unused;
    GetWindowThreadProcessId(h, &pid);
    if (pid != GetCurrentProcessId()) return 1;
    if (!IsWindowVisible(h)) return 1;
    if (!GetWindowRect(h, &r)) return 1;
    if (r.right - r.left < 600 || r.bottom - r.top < 400) return 1;
    if (GetWindowTextW(h, title, 512) <= 0) return 1;
    if (!starts_with(title, L"T-FLEX CAD")) return 1;
    /* The frame is up; make sure its message loop answers before we call
       LoadLibrary from this thread. */
    if (!SendMessageTimeoutW(h, WM_NULL, 0, 0, SMTO_ABORTIFHUNG, 1000, (ULONG_PTR *)&result))
        return 1;
    ready_window = h;
    return 0;
}

static DWORD attach_tid;
static HMODULE real_module;
static DWORD real_error;
static wchar_t real_path[MAX_PATH];

static wchar_t ui_path[MAX_PATH];
static volatile LONG ui_request;
static HMODULE volatile ui_module;
static DWORD volatile ui_error;
static DWORD volatile ui_load_tid;
static void *ui_hook;

/* Runs in the T-FLEX GUI thread while it dispatches our WM_NULL request. */
static LRESULT CALLBACK ui_hook_proc(int nCode, WPARAM wParam, LPARAM lParam)
{
    if (nCode >= 0 && ui_request == 1) {
        ui_request = 2;
        ui_load_tid = GetCurrentThreadId();
        ui_module = LoadLibraryW(ui_path);
        ui_error = ui_module ? 0 : GetLastError();
    }
    return CallNextHookEx(ui_hook, nCode, wParam, lParam);
}

static DWORD WINAPI loader_thread(void *unused)
{
    DWORD start = GetTickCount();
    DWORD last_log = start;
    DWORD i;
    int attempt;
    HMODULE ui;
    DWORD err = 0;
    DWORD main_tid = 0;
    (void)unused;

    log_begin("TFAnalysisUI proxy attached, pid=");
    log_num_dec(GetCurrentProcessId());
    log_s(" attach_tid=");
    log_num_dec(attach_tid);
    log_s(" loader_tid=");
    log_num_dec(GetCurrentThreadId());
    log_end();

    log_begin(real_module ? "TFMesh_real loaded synchronously: " :
                              "TFMesh_real load failed, err=");
    if (real_module) log_w(real_path); else log_num_dec(real_error);
    log_s(" tid=");
    log_num_dec(attach_tid);
    log_end();

    /* TFAnalysisUI must be loaded only after the CAD frame exists, and on the
       main GUI thread: loading it from this helper thread leaves the ribbon
       commands attached to a half-built command manager. Wait for the real
       main window for as long as the process lives; the activation dialog can
       delay it for a while. */
    for (;;) {
        EnumWindows(find_main_window, 0);
        if (ready_window) break;
        if (GetTickCount() - last_log > 30000) {
            last_log = GetTickCount();
            log_begin("still waiting for main window, elapsed ms=");
            log_num_dec(last_log - start);
            log_end();
        }
        Sleep(200);
    }
    {
        RECT r;
        wchar_t cls[128];
        GetWindowRect(ready_window, &r);
        GetClassNameW(ready_window, cls, 128);
        main_tid = GetWindowThreadProcessId(ready_window, 0);
        log_begin("main window ready: class=");
        log_w(cls);
        log_s(" rect=");
        log_num_dec((unsigned long)r.left); log_s(",");
        log_num_dec((unsigned long)r.top); log_s(",");
        log_num_dec((unsigned long)(r.right - r.left)); log_s("x");
        log_num_dec((unsigned long)(r.bottom - r.top));
        log_s(" main_tid=");
        log_num_dec(main_tid);
        log_s(" loader_tid=");
        log_num_dec(GetCurrentThreadId());
        log_end();
        /* CAD shows the frame before the last plugin pass settles; give the
           ribbon/command manager a moment, then load the UI plugin. */
        Sleep(2000);
    }

    sibling_path(L"TFAnalysisUI.dll", ui_path);
    ui_hook = SetWindowsHookExW(WH_CALLWNDPROC, ui_hook_proc, proxy_instance, main_tid);
    if (!ui_hook) {
        log_begin("SetWindowsHookExW failed, err=");
        log_num_dec(GetLastError());
        log_s(" tid=");
        log_num_dec(GetCurrentThreadId());
        log_end();
    }

    for (attempt = 1; attempt <= 20; attempt++) {
        DWORD load_tid;
        ULONG_PTR result = 0;
        if (ui_hook) {
            ui_module = 0;
            ui_error = 0;
            ui_load_tid = 0;
            ui_request = 1;
            SendMessageTimeoutW(ready_window, WM_NULL, 0, 0, SMTO_ABORTIFHUNG, 5000,
                                &result);
            if (ui_request != 2) {
                log_begin("TFAnalysisUI GUI request was not dispatched");
                log_end();
            }
            ui_request = 0;
            ui = (HMODULE)ui_module;
            err = ui ? 0 : ui_error;
            load_tid = ui_load_tid;
        } else {
            load_tid = GetCurrentThreadId();
            ui = LoadLibraryW(ui_path);
            err = ui ? 0 : GetLastError();
        }
        if (ui) {
            log_begin("TFAnalysisUI loaded: ");
            log_w(ui_path);
            log_s(" tid=");
            log_num_dec(load_tid);
            log_s(" main_tid=");
            log_num_dec(main_tid);
            log_s(" via_hook=");
            log_num_dec(ui_hook ? 1 : 0);
            log_end();
            if (ui_hook) {
                UnhookWindowsHookEx(ui_hook);
                ui_hook = 0;
            }
            return 0;
        }
        log_begin("TFAnalysisUI load failed, attempt=");
        log_num_dec((unsigned long)attempt);
        log_s(" err=");
        log_num_dec(err);
        log_end();
        for (i = 0; i < 10; i++) Sleep(100);
    }
    if (ui_hook) {
        UnhookWindowsHookEx(ui_hook);
        ui_hook = 0;
    }
    log_begin("TFAnalysisUI gave up");
    log_end();
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        proxy_instance = h;
        attach_tid = GetCurrentThreadId();
        /* Register TFMesh_real's init callback during T-FLEX's plugin load
           pass, before "TFMesh" is started; otherwise its named callback
           SimmetrixMeshGenerateCallback is never registered and Apply is a
           silent no-op. */
        sibling_path(L"TFMesh_real.dll", real_path);
        real_module = LoadLibraryW(real_path);
        real_error = real_module ? 0 : GetLastError();
        CreateThread(0, 0, loader_thread, 0, 0, 0);
    }
    return 1;
}

BOOL WINAPI DllMainCRTStartup(HINSTANCE h, DWORD reason, LPVOID reserved)
{
    return DllMain(h, reason, reserved);
}
