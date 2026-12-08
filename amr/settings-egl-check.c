#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <wayland-client.h>

typedef void *EglHandle;
typedef unsigned EglEnum;
typedef void (*EglProc)(void);
typedef EglProc (*GetProcAddress)(const char *);

static void bind_compositor(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version)
{
    (void)version;
    struct wl_compositor **compositor = data;
    if (!*compositor && !strcmp(interface, wl_compositor_interface.name))
        *compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 1);
}

static void ignore_global_removal(void *data, struct wl_registry *registry, uint32_t name)
{
    (void)data;
    (void)registry;
    (void)name;
}

static int has_extension(const char *list, const char *name)
{
    size_t len = strlen(name);
    for (const char *p = list; p && (p = strstr(p, name)); p += len)
        if ((p == list || p[-1] == ' ') && (p[len] == ' ' || p[len] == '\0'))
            return 1;
    return 0;
}

int main(int argc, char **argv)
{
    int gtk = argc == 2 && !strcmp(argv[1], "--gtk");
    if (argc != 1 && !gtk) return 2;
    void *egl = dlopen("libEGL.so.1", RTLD_NOW | RTLD_LOCAL);
    void *wayland_egl = dlopen("libwayland-egl.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!egl || !wayland_egl)
        return 1;

    GetProcAddress get_proc = (GetProcAddress)dlsym(egl, "eglGetProcAddress");
    EglHandle (*get_display)(EglEnum, void *, const int *) = NULL;
    if (get_proc)
        get_display = (typeof(get_display))get_proc("eglGetPlatformDisplayEXT");
    EglHandle (*get_display_core)(EglEnum, void *, const intptr_t *) =
        dlsym(egl, "eglGetPlatformDisplay");
    unsigned (*initialize)(EglHandle, int *, int *) = dlsym(egl, "eglInitialize");
    unsigned (*bind_api)(EglEnum) = dlsym(egl, "eglBindAPI");
    unsigned (*choose_config)(EglHandle, const int *, EglHandle *, int, int *) =
        dlsym(egl, "eglChooseConfig");
    EglHandle (*create_context)(EglHandle, EglHandle, EglHandle, const int *) =
        dlsym(egl, "eglCreateContext");
    EglHandle (*create_surface)(EglHandle, EglHandle, void *, const int *) =
        dlsym(egl, "eglCreateWindowSurface");
    unsigned (*make_current)(EglHandle, EglHandle, EglHandle, EglHandle) =
        dlsym(egl, "eglMakeCurrent");
    unsigned (*swap_buffers)(EglHandle, EglHandle) = dlsym(egl, "eglSwapBuffers");
    void *(*window_create)(struct wl_surface *, int, int) =
        dlsym(wayland_egl, "wl_egl_window_create");
    void (*window_resize)(void *, int, int, int, int) = dlsym(wayland_egl, "wl_egl_window_resize");
    if ((!get_display && !get_display_core) || !initialize || !bind_api || !choose_config || !create_context ||
        !create_surface || !make_current || !swap_buffers || !window_create || !window_resize)
        return 2;

    struct wl_display *wayland = wl_display_connect(NULL);
    if (!wayland)
        return 3;
    struct wl_compositor *compositor = NULL;
    struct wl_registry *registry = wl_display_get_registry(wayland);
    const struct wl_registry_listener listener = {bind_compositor, ignore_global_removal};
    if (!registry || wl_registry_add_listener(registry, &listener, &compositor) < 0 ||
        wl_display_roundtrip(wayland) < 0 || !compositor) {
        fprintf(stderr, "DENIAL_SETTINGS_EGL registry error=%d compositor=%p\n", wl_display_get_error(wayland), (void *)compositor);
        return 4;
    }

    EglHandle display = get_display_core ? get_display_core(0x31D8, wayland, NULL) :
        get_display(0x31D8, wayland, NULL); /* EGL_PLATFORM_WAYLAND_KHR */
    if (!display || !initialize(display, NULL, NULL) || !bind_api(0x30A0)) /* EGL_OPENGL_ES_API */
        return 5;
    unsigned (*swap_damage)(EglHandle, EglHandle, const int *, int) = NULL;
    if (gtk) {
        const char *(*query)(EglHandle, int) = dlsym(egl, "eglQueryString");
        if (!query || !get_proc) return 2;
        if (has_extension(query(display, 0x3055), "EGL_EXT_swap_buffers_with_damage")) {
            swap_damage = (typeof(swap_damage))get_proc("eglSwapBuffersWithDamageEXT");
            if (!swap_damage) return 13;
        }
    }
    const int config_attributes[] = {
        0x3033, 0x0004, /* EGL_SURFACE_TYPE, EGL_WINDOW_BIT */
        0x3040, 0x0040, /* EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT */
        0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3021, 8, 0x3038
    };
    const int context_attributes[] = {0x3098, 3, 0x3038}; /* EGL_CONTEXT_CLIENT_VERSION */
    EglHandle config = NULL;
    int count = 0;
    if (!choose_config(display, config_attributes, &config, 1, &count) || !count)
        return 6;
    EglHandle context = create_context(display, config, NULL, context_attributes);
    /* This surface never receives a shell role and does not appear on screen. */
    struct wl_surface *wayland_surface = wl_compositor_create_surface(compositor);
    if (!wayland_surface)
        return 7;
    void *window = window_create(wayland_surface, 16, 16);
    EglHandle surface = window ? create_surface(display, config, window, NULL) : NULL;
    if (!context || !surface || !make_current(display, surface, surface, context))
        return 7;

    const unsigned char *(*gl_string)(unsigned) = (typeof(gl_string))get_proc("glGetString");
    void (*gl_clear_color)(float, float, float, float) =
        (typeof(gl_clear_color))get_proc("glClearColor");
    void (*gl_clear)(unsigned) = (typeof(gl_clear))get_proc("glClear");
    void (*gl_read_pixels)(int, int, int, int, unsigned, unsigned, void *) =
        (typeof(gl_read_pixels))get_proc("glReadPixels");
    if (!gl_string || !gl_clear_color || !gl_clear || !gl_read_pixels)
        return 8;
    const char *renderer = (const char *)gl_string(0x1F01); /* GL_RENDERER */
    if (!renderer || !strstr(renderer, "Mali"))
        return 9;
    unsigned char pixel[4] = {0};
    gl_clear_color(1, 0, 0, 1);
    gl_clear(0x4000); /* GL_COLOR_BUFFER_BIT */
    gl_read_pixels(0, 0, 1, 1, 0x1908, 0x1401, pixel); /* GL_RGBA, GL_UNSIGNED_BYTE */
    if (pixel[0] != 255 || pixel[1] != 0 || pixel[2] != 0 || pixel[3] != 255 ||
        !swap_buffers(display, surface) || wl_display_roundtrip(wayland) < 0)
        return 10;
    // The app resizes its EGL window after creation. Exercise this before
    // accepting a bridge; a single successful 16x16 frame is insufficient.
    window_resize(window, 24, 20, 0, 0);
    if (!make_current(display, surface, surface, context)) return 11;
    gl_clear_color(0, 1, 0, 1);
    gl_clear(0x4000);
    gl_read_pixels(23, 19, 1, 1, 0x1908, 0x1401, pixel);
    if (pixel[0] != 0 || pixel[1] != 255 || pixel[2] != 0 || pixel[3] != 255) return 12;
    const int damage[] = {0, 0, 24, 20};
    unsigned swapped = swap_damage ? swap_damage(display, surface, damage, 1)
                                   : swap_buffers(display, surface);
    if (!swapped || wl_display_roundtrip(wayland) < 0) return 12;
    puts(renderer);
    printf("DENIAL_SETTINGS_EGL buffer-submit=ok resize=24x20 swap=%s\n",
           swap_damage ? "eglSwapBuffersWithDamageEXT" : "eglSwapBuffers");
    return 0;
}
