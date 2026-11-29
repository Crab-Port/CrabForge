/* crabforge_gui.exe as a Windows GUI program: no console window opens beside
   it when it starts from Explorer, the Start menu or a shortcut, and main()
   stays the entry point. MSVC and clang read these linker directives (MinGW
   would need -mwindows instead). crabforge_gui.build lists this file for
   Windows only, so the CLI and the test programs stay console programs. */
#if defined(_WIN32)
#include <stdio.h>
#include <wchar.h>
#include <windows.h>

#if defined(_MSC_VER) || defined(__clang__)
#pragma comment(linker, "/SUBSYSTEM:WINDOWS")
#pragma comment(linker, "/ENTRY:mainCRTStartup")
#endif

/* With no console, an error the runtime prints to stderr before stopping
   would vanish: it goes to %LOCALAPPDATA%\CrabForge\crash.log instead, unless
   whoever started the program gave it a stderr of its own (a redirect). */
static void cf_stderr_to_crash_log(void)
{
    HANDLE h = GetStdHandle(STD_ERROR_HANDLE);
    if (h != NULL && h != INVALID_HANDLE_VALUE && GetFileType(h) != FILE_TYPE_UNKNOWN) return;
    wchar_t path[MAX_PATH];
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", path, MAX_PATH);
    if (n == 0 || n > MAX_PATH - 32) return;
    wcscat(path, L"\\CrabForge");
    CreateDirectoryW(path, NULL);
    wcscat(path, L"\\crash.log");
    if (_wfreopen(path, L"a", stderr)) setvbuf(stderr, NULL, _IONBF, 0);
}

#if defined(_MSC_VER) && !defined(__clang__)
#pragma section(".CRT$XCU", read)
__declspec(allocate(".CRT$XCU")) void (*cf_crash_log_init)(void) = cf_stderr_to_crash_log;
#else
__attribute__((constructor)) static void cf_crash_log_init(void) { cf_stderr_to_crash_log(); }
#endif
#else
typedef int cf_windowed_unused; /* a translation unit needs a declaration */
#endif
