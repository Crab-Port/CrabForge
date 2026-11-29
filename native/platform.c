/* What Goose's os module does not offer yet: file size and modification time. */

#include <stdint.h>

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
