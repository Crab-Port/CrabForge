/* The system's file and folder pickers through SDL3 (already linked into the GUI by the
   gfx package): the xdg portal or zenity on Linux, the shell dialog on
   Windows. SDL calls back, possibly from another thread; the GUI polls. */

#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

typedef void (*SDL_DialogFileCallback)(void *userdata, const char *const *filelist, int filter);
typedef struct { const char *name; const char *pattern; } SDL_DialogFileFilter;
extern void SDL_ShowOpenFolderDialog(SDL_DialogFileCallback callback, void *userdata, void *window,
                                     const char *default_location, bool allow_many);
extern void SDL_ShowOpenFileDialog(SDL_DialogFileCallback callback, void *userdata, void *window,
                                   const SDL_DialogFileFilter *filters, int nfilters,
                                   const char *default_location, bool allow_many);
extern void SDL_ShowSaveFileDialog(SDL_DialogFileCallback callback, void *userdata, void *window,
                                   const SDL_DialogFileFilter *filters, int nfilters,
                                   const char *default_location);

enum { IDLE = 0, PENDING = 1, CHOSEN = 2, CANCELLED = 3 };
static _Atomic int state = IDLE;
static char chosen[4096];

static void on_chosen(void *userdata, const char *const *files, int filter)
{
    (void)userdata;
    (void)filter;
    if (files && files[0] && strlen(files[0]) < sizeof chosen) {
        strcpy(chosen, files[0]);
        atomic_store(&state, CHOSEN);
    } else {
        atomic_store(&state, CANCELLED);
    }
}

/* SDL keeps the filter pointers until it calls back, so they live here. */
static char filter_name[128], filter_pattern[128];
static SDL_DialogFileFilter filter;

/* kind: 0 pick a folder, 1 open a file, 2 save a file. The filter (a name and
   a pattern such as "wav;wave") is optional: empty strings mean none. */
int32_t cf_dialog(int32_t kind, const uint8_t *start, const uint8_t *name, const uint8_t *pattern)
{
    int expected = IDLE;
    if (!atomic_compare_exchange_strong(&state, &expected, PENDING)) return 0;
    const char *at = start && start[0] ? (const char *)start : 0;
    int nfilters = 0;
    if (pattern && pattern[0] && strlen((const char *)pattern) < sizeof filter_pattern
        && strlen((const char *)name) < sizeof filter_name) {
        strcpy(filter_name, (const char *)name);
        strcpy(filter_pattern, (const char *)pattern);
        filter.name = filter_name;
        filter.pattern = filter_pattern;
        nfilters = 1;
    }
    if (kind == 0) SDL_ShowOpenFolderDialog(on_chosen, 0, 0, at, false);
    else if (kind == 1) SDL_ShowOpenFileDialog(on_chosen, 0, 0, nfilters ? &filter : 0, nfilters, at, false);
    else SDL_ShowSaveFileDialog(on_chosen, 0, 0, nfilters ? &filter : 0, nfilters, at);
    return 1;
}

/* 0 nothing yet (or no dialog), -1 cancelled, else the path's length in out. */
int32_t cf_dialog_poll(uint8_t *out, int64_t cap)
{
    int s = atomic_load(&state);
    if (s == CANCELLED) { atomic_store(&state, IDLE); return -1; }
    if (s != CHOSEN) return 0;
    int32_t n = (int32_t)strlen(chosen);
    if (n >= cap) { atomic_store(&state, IDLE); return -1; }
    memcpy(out, chosen, (size_t)n);
    atomic_store(&state, IDLE);
    return n;
}
