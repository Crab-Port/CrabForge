/* The system's folder picker through SDL3 (already linked into the GUI by the
   gfx package): the xdg portal or zenity on Linux, the shell dialog on
   Windows. SDL calls back, possibly from another thread; the GUI polls. */

#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

typedef void (*SDL_DialogFileCallback)(void *userdata, const char *const *filelist, int filter);
extern void SDL_ShowOpenFolderDialog(SDL_DialogFileCallback callback, void *userdata, void *window,
                                     const char *default_location, bool allow_many);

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

int32_t cf_folder_dialog(const uint8_t *start)
{
    int expected = IDLE;
    if (!atomic_compare_exchange_strong(&state, &expected, PENDING)) return 0;
    SDL_ShowOpenFolderDialog(on_chosen, 0, 0, start && start[0] ? (const char *)start : 0, false);
    return 1;
}

/* 0 nothing yet (or no dialog), -1 cancelled, else the path's length in out. */
int32_t cf_folder_dialog_poll(uint8_t *out, int64_t cap)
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
