/* Window identity through SDL3 (linked into the GUI by the gfx package): the
   app id desktops match to crabforge.desktop, and the window icon. */

#include <stdbool.h>
#include <stdint.h>

extern bool SDL_SetAppMetadata(const char *appname, const char *appversion, const char *appidentifier);
extern void **SDL_GetWindows(int *count);
extern void *SDL_CreateSurfaceFrom(int width, int height, uint32_t format, void *pixels, int pitch);
extern bool SDL_SetWindowIcon(void *window, void *icon);
extern void SDL_DestroySurface(void *surface);
extern void SDL_free(void *mem);

#define SDL_PIXELFORMAT_ABGR8888 0x16762004u /* bytes R, G, B, A on little-endian */

/* Before gfx::open, so the window is created with it. */
int32_t cf_set_app_metadata(const uint8_t *name, const uint8_t *version, const uint8_t *id)
{
    return SDL_SetAppMetadata((const char *)name, (const char *)version, (const char *)id) ? 1 : 0;
}

/* Sets the icon of every open window from w x h RGBA8 pixels. */
int32_t cf_set_window_icon(const uint8_t *rgba, int32_t w, int32_t h)
{
    int count = 0;
    void **windows = SDL_GetWindows(&count);
    if (!windows) return 0;
    void *surface = SDL_CreateSurfaceFrom(w, h, SDL_PIXELFORMAT_ABGR8888, (void *)rgba, w * 4);
    int32_t ok = surface != 0 && count > 0;
    for (int i = 0; surface && i < count; i++)
        if (!SDL_SetWindowIcon(windows[i], surface)) ok = 0;
    if (surface) SDL_DestroySurface(surface);
    SDL_free(windows);
    return ok;
}
