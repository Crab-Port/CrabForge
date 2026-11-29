/* What Goose's os module does not offer yet: file size and modification time. */

#include <stdint.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>

int32_t cf_stat(const uint8_t *path, int64_t *size, int64_t *mtime_ns)
{
    wchar_t wide[4096];
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char *)path, -1, wide, 4096))
        return 0;
    WIN32_FILE_ATTRIBUTE_DATA a;
    if (!GetFileAttributesExW(wide, GetFileExInfoStandard, &a))
        return 0;
    *size = ((int64_t)a.nFileSizeHigh << 32) | a.nFileSizeLow;
    int64_t ticks = ((int64_t)a.ftLastWriteTime.dwHighDateTime << 32) | a.ftLastWriteTime.dwLowDateTime;
    *mtime_ns = (ticks - 116444736000000000LL) * 100;   /* 100 ns ticks since 1601 -> ns since 1970 */
    return 1;
}
#else
#include <sys/stat.h>

int32_t cf_stat(const uint8_t *path, int64_t *size, int64_t *mtime_ns)
{
    struct stat st;
    if (stat((const char *)path, &st) != 0 || !S_ISREG(st.st_mode))
        return 0;
    *size = (int64_t)st.st_size;
    *mtime_ns = (int64_t)st.st_mtim.tv_sec * 1000000000LL + st.st_mtim.tv_nsec;
    return 1;
}
#endif

int32_t cf_is_windows(void)
{
#ifdef _WIN32
    return 1;
#else
    return 0;
#endif
}

/* Subprocesses: argv arrives as NUL-separated strings (count of them in argc),
   stdout/stderr go to out_path when given (NUL-terminated, may be empty). */

#ifdef _WIN32
static void cf_quote(wchar_t *dst, size_t cap, size_t *n, const wchar_t *arg)
{
    /* CommandLineToArgvW quoting rules. */
    size_t i = *n;
    if (i + 1 < cap) dst[i++] = L'"';
    for (const wchar_t *p = arg; *p && i + 4 < cap; p++) {
        size_t slashes = 0;
        while (*p == L'\\') { slashes++; p++; }
        if (*p == 0) { while (slashes-- && i + 2 < cap) { dst[i++] = L'\\'; dst[i++] = L'\\'; } break; }
        if (*p == L'"') { while (slashes-- && i + 2 < cap) { dst[i++] = L'\\'; dst[i++] = L'\\'; } dst[i++] = L'\\'; }
        else while (slashes-- && i + 1 < cap) dst[i++] = L'\\';
        dst[i++] = *p;
    }
    if (i + 1 < cap) dst[i++] = L'"';
    if (i + 1 < cap) dst[i++] = L' ';
    *n = i;
}

int64_t cf_spawn(const uint8_t *argv, int64_t argc, const uint8_t *out_path, int32_t hidden)
{
    static wchar_t cmd[32768];
    wchar_t arg[8192];
    size_t n = 0;
    const char *p = (const char *)argv;
    for (int64_t k = 0; k < argc; k++) {
        if (!MultiByteToWideChar(CP_UTF8, 0, p, -1, arg, 8192)) return -1;
        cf_quote(cmd, 32768, &n, arg);
        p += strlen(p) + 1;
    }
    if (n == 0) return -1;
    cmd[n - 1] = 0;
    STARTUPINFOW si = { sizeof si };
    PROCESS_INFORMATION pi;
    HANDLE out = INVALID_HANDLE_VALUE;
    if (out_path && out_path[0]) {
        wchar_t wpath[4096];
        if (!MultiByteToWideChar(CP_UTF8, 0, (const char *)out_path, -1, wpath, 4096)) return -1;
        SECURITY_ATTRIBUTES sa = { sizeof sa, NULL, TRUE };
        out = CreateFileW(wpath, GENERIC_WRITE, FILE_SHARE_READ, &sa, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
        if (out == INVALID_HANDLE_VALUE) return -1;
        si.dwFlags |= STARTF_USESTDHANDLES;
        si.hStdOutput = out;
        si.hStdError = out;
        si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
    }
    BOOL ok = CreateProcessW(NULL, cmd, NULL, NULL, out != INVALID_HANDLE_VALUE, hidden ? CREATE_NO_WINDOW : 0, NULL, NULL, &si, &pi);
    if (out != INVALID_HANDLE_VALUE) CloseHandle(out);
    if (!ok) return -1;
    CloseHandle(pi.hThread);
    return (int64_t)(intptr_t)pi.hProcess;
}

/* Exit code; -1 while running (when not blocking); -2 on error. */
int32_t cf_wait(int64_t handle, int32_t block)
{
    HANDLE h = (HANDLE)(intptr_t)handle;
    if (WaitForSingleObject(h, block ? INFINITE : 0) == WAIT_TIMEOUT) return -1;
    DWORD code;
    if (!GetExitCodeProcess(h, &code)) return -2;
    CloseHandle(h);
    return (int32_t)code;
}

void cf_kill(int64_t handle) { TerminateProcess((HANDLE)(intptr_t)handle, 1); }

int32_t cf_exe_path(uint8_t *out, int64_t cap)
{
    wchar_t w[4096];
    DWORD n = GetModuleFileNameW(NULL, w, 4096);
    if (n == 0 || n >= 4096) return 0;
    return WideCharToMultiByte(CP_UTF8, 0, w, (int)n, (char *)out, (int)cap, NULL, NULL);
}
#else
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

int64_t cf_spawn(const uint8_t *argv, int64_t argc, const uint8_t *out_path, int32_t hidden)
{
    (void)hidden;
    char *args[256];
    if (argc <= 0 || argc > 255) return -1;
    const char *p = (const char *)argv;
    for (int64_t k = 0; k < argc; k++) { args[k] = (char *)p; p += strlen(p) + 1; }
    args[argc] = 0;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    if (out_path && out_path[0]) {
        posix_spawn_file_actions_addopen(&fa, 1, (const char *)out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        posix_spawn_file_actions_adddup2(&fa, 1, 2);
    }
    pid_t pid;
    int rc = posix_spawnp(&pid, args[0], &fa, NULL, args, environ);
    posix_spawn_file_actions_destroy(&fa);
    return rc == 0 ? (int64_t)pid : -1;
}

int32_t cf_wait(int64_t handle, int32_t block)
{
    int status;
    pid_t r = waitpid((pid_t)handle, &status, block ? 0 : WNOHANG);
    if (r == 0) return -1;
    if (r < 0) return -2;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return 128 + (WIFSIGNALED(status) ? WTERMSIG(status) : 0);
}

void cf_kill(int64_t handle) { kill((pid_t)handle, SIGTERM); }

int32_t cf_exe_path(uint8_t *out, int64_t cap)
{
    ssize_t n = readlink("/proc/self/exe", (char *)out, (size_t)cap);
    return n > 0 && n < cap ? (int32_t)n : 0;
}
#endif
