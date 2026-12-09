// Private Wayland client bridge for the verified Orange GBM Mali runtime.
// EGL renders into GBM buffers; linux-dmabuf transfers them to Denial without
// CPU pixel readback. Buffer ownership returns only on wl_buffer.release.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <poll.h>
#include <limits.h>
#include <wayland-client.h>
#include <gbm.h>
#include "dmabuf.h"

typedef void *Handle;
typedef unsigned Boolean;
typedef void (*Proc)(void);
static void *vendor;
static struct wl_display *wayland;
static struct wl_event_queue *queue;
static struct zwp_linux_dmabuf_v1 *dmabuf;
static struct gbm_device *device;
static Handle egl_display;
static int drm_fd = -1;
static int tracing(void) { return getenv("DENIAL_SETTINGS_TRACE") != NULL; }
struct window { struct wl_surface *surface; int width, height; };
struct frame {
    struct gbm_bo *bo;
    struct gbm_surface *gbm;
    struct wl_buffer *buffer;
    struct frame *next;
};
struct surface {
    Handle egl;
    Handle display, config;
    int attributes[33];
    int width, height;
    struct gbm_surface *gbm;
    struct window *window;
    struct frame *frames;
    struct surface *next;
};
static struct surface *surfaces;
static struct surface *find_surface(Handle value) {
    for (struct surface *s = surfaces; s; s = s->next)
        if ((Handle)s == value) return s;
    return NULL;
}
static Handle native_surface(Handle value) {
    struct surface *s = find_surface(value);
    return s ? s->egl : value;
}

static void *symbol(const char *name) {
    if (!vendor) vendor = dlopen("libmali.so.1", RTLD_NOW | RTLD_GLOBAL);
    return vendor ? dlsym(vendor, name) : NULL;
}
static Proc extension(const char *name) {
    Proc (*get)(const char *) = symbol("eglGetProcAddress");
    return get ? get(name) : NULL;
}
static const int *narrow(const intptr_t *source, int result[33]) {
    if (!source) return NULL;
    for (int i = 0; i < 32; i += 2) {
        if (source[i] == 0x3038) { result[i] = 0x3038; return result; }
        if (source[i] < INT_MIN || source[i] > INT_MAX ||
            source[i + 1] < INT_MIN || source[i + 1] > INT_MAX) return NULL;
        result[i] = (int)source[i]; result[i + 1] = (int)source[i + 1];
    }
    return NULL;
}
// EGL 1.5 entry points backed by the vendor's supported KHR equivalents.
Handle eglCreateSync(Handle d, unsigned type, const intptr_t *attributes) {
    Handle (*create)(Handle, unsigned, const int *) = (typeof(create))extension("eglCreateSyncKHR");
    int a[33]; const int *p = narrow(attributes, a);
    return create && (!attributes || p) ? create(d, type, p) : NULL;
}
Boolean eglDestroySync(Handle d, Handle sync) {
    unsigned (*destroy)(Handle, Handle) = (typeof(destroy))extension("eglDestroySyncKHR");
    return destroy ? destroy(d, sync) : 0;
}
int eglClientWaitSync(Handle d, Handle sync, int flags, uint64_t time) {
    int (*wait)(Handle, Handle, int, uint64_t) = (typeof(wait))extension("eglClientWaitSyncKHR");
    return wait ? wait(d, sync, flags, time) : 0;
}
Boolean eglWaitSync(Handle d, Handle sync, int flags) {
    unsigned (*wait)(Handle, Handle, int) = (typeof(wait))extension("eglWaitSyncKHR");
    return wait ? wait(d, sync, flags) : 0;
}
Boolean eglGetSyncAttrib(Handle d, Handle sync, int attribute, intptr_t *result) {
    unsigned (*get)(Handle, Handle, int, int *) = (typeof(get))extension("eglGetSyncAttribKHR");
    int value = 0;
    if (!get || !result || !get(d, sync, attribute, &value)) return 0;
    *result = value; return 1;
}
Handle eglCreateImage(Handle d, Handle c, unsigned target, Handle buffer, const intptr_t *attributes) {
    Handle (*create)(Handle, Handle, unsigned, Handle, const int *) = (typeof(create))extension("eglCreateImageKHR");
    int a[33]; const int *p = narrow(attributes, a);
    return create && (!attributes || p) ? create(d, c, target, buffer, p) : NULL;
}
Boolean eglDestroyImage(Handle d, Handle image) {
    unsigned (*destroy)(Handle, Handle) = (typeof(destroy))extension("eglDestroyImageKHR");
    return destroy ? destroy(d, image) : 0;
}
Handle eglCreatePlatformPixmapSurface(Handle d, Handle c, void *p, const intptr_t *a) {
    (void)d; (void)c; (void)p; (void)a;
    return NULL; // this bridge only supports Wayland window surfaces
}

static void format(void *data, struct zwp_linux_dmabuf_v1 *object, uint32_t value) {
    (void)data; (void)object; (void)value;
}
static void modifier(void *data, struct zwp_linux_dmabuf_v1 *object,
                     uint32_t value, uint32_t hi, uint32_t lo) {
    (void)data; (void)object; (void)value; (void)hi; (void)lo;
}
static const struct zwp_linux_dmabuf_v1_listener formats = {format, modifier};
static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    (void)data;
    if (!dmabuf && !strcmp(interface, "zwp_linux_dmabuf_v1") && version >= 2) {
        dmabuf = wl_registry_bind(registry, name, &zwp_linux_dmabuf_v1_interface,
                                 version < 3 ? version : 3);
        zwp_linux_dmabuf_v1_add_listener(dmabuf, &formats, NULL);
    }
}
static void removed(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data; (void)registry; (void)name;
}
static const struct wl_registry_listener registry_listener = {global, removed};

static Handle display_for(struct wl_display *display) {
    if (egl_display) return display == wayland ? egl_display : NULL;
    if (!symbol("eglGetProcAddress")) return NULL;
    const char *node = getenv("DENIAL_SETTINGS_DRM_DEVICE");
    if (!node || !*node) return NULL; // supplied from the verified session profile
    drm_fd = open(node, O_RDWR | O_CLOEXEC);
    if (drm_fd < 0) { perror("DENIAL_SETTINGS_GPU open DRM"); return NULL; }
    device = gbm_create_device(drm_fd);
    if (!device) { fprintf(stderr, "DENIAL_SETTINGS_GPU gbm_create_device failed drm=%s\n", node); close(drm_fd); drm_fd = -1; return NULL; }
    wayland = display;
    queue = wl_display_create_queue(wayland);
    if (!queue) return NULL;
    // A proxy wrapper ensures registry children use our queue from creation.
    struct wl_display *wrapper = wl_proxy_create_wrapper(wayland);
    wl_proxy_set_queue((struct wl_proxy *)wrapper, queue);
    struct wl_registry *registry = wl_display_get_registry(wrapper);
    wl_proxy_wrapper_destroy(wrapper);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    int status = wl_display_roundtrip_queue(wayland, queue);
    wl_registry_destroy(registry);
    if (status < 0 || !dmabuf) { fprintf(stderr, "DENIAL_SETTINGS_GPU dmabuf unavailable status=%d\n", status); return NULL; }
    Proc (*address)(const char *) = symbol("eglGetProcAddress");
    Handle (*get)(unsigned, void *, const int *) = address ?
        (typeof(get))address("eglGetPlatformDisplayEXT") : NULL;
    egl_display = get ? get(0x31D7, device, NULL) : NULL; // EGL_PLATFORM_GBM_KHR
    fprintf(stderr, "DENIAL_SETTINGS_GPU gbm=%p display=%p drm=%s\n", (void *)device, egl_display, node);
    return egl_display;
}

static Handle gbm_display(void *device, const int *attrs) {
    Handle (*get)(unsigned, void *, const int *) = (typeof(get))extension("eglGetPlatformDisplayEXT");
    return get ? get(0x31D7, device, attrs) : NULL;
}

Handle eglGetDisplay(void *display) { return display_for(display); }
Handle eglGetPlatformDisplay(unsigned platform, void *display, const intptr_t *attrs) {
    if (platform == 0x31D7) { // EGL_PLATFORM_GBM_KHR
        int translated[33];
        const int *p = narrow(attrs, translated);
        return attrs && !p ? NULL : gbm_display(display, p);
    }
    return platform == 0x31D8 ? display_for(display) : NULL;
}
Handle eglGetPlatformDisplayEXT(unsigned platform, void *display, const int *attrs) {
    if (platform == 0x31D7) return gbm_display(display, attrs);
    return platform == 0x31D8 ? display_for(display) : NULL;
}
const char *eglQueryString(Handle display, int name) {
    const char *(*query)(Handle, int) = symbol("eglQueryString");
    if (!display && name == 0x3055) {
        const char *extensions = query ? query(NULL, name) : NULL;
        if (extensions && strstr(extensions, "EGL_KHR_platform_gbm"))
            return "EGL_EXT_client_extensions EGL_EXT_platform_base EGL_KHR_platform_wayland EGL_EXT_platform_wayland EGL_KHR_platform_gbm";
        return "EGL_EXT_client_extensions EGL_EXT_platform_base EGL_KHR_platform_wayland EGL_EXT_platform_wayland";
    }
    return query ? query(display, name) : NULL;
}

Boolean eglChooseConfig(Handle display, const int *attrs, Handle *configs, int size, int *count) {
    unsigned (*choose)(Handle, const int *, Handle *, int, int *) = symbol("eglChooseConfig");
    int translated[65], n = 0;
    for (; attrs && n < 62 && attrs[n] != 0x3038; n += 2) {
        translated[n] = attrs[n];
        translated[n + 1] = attrs[n + 1];
        // Native rendering is supplied by this Wayland/dmabuf bridge. The
        // underlying GBM vendor cannot advertise that window-system service.
        if (attrs[n] == 0x302D && attrs[n + 1] == 1) translated[n + 1] = -1;
    }
    translated[n] = 0x3038;
    unsigned result = choose ? choose(display, attrs ? translated : NULL, configs, size, count) : 0;
    if (tracing()) {
        fprintf(stderr, "DENIAL_SETTINGS_TRACE choose=%u count=%d size=%d attrs=", result, count ? *count : -1, size);
        for (int i = 0; attrs && i < 64 && attrs[i] != 0x3038; i += 2)
            fprintf(stderr, "%x:%x,", attrs[i], attrs[i + 1]);
        fputc('\n', stderr);
    }
    return result;
}
Boolean eglGetConfigAttrib(Handle display, Handle config, int attribute, int *value) {
    unsigned (*get)(Handle, Handle, int, int *) = symbol("eglGetConfigAttrib");
    unsigned result = get ? get(display, config, attribute, value) : 0;
    if (result && value && attribute == 0x302D) *value = 1;
    return result;
}
Handle eglCreateContext(Handle display, Handle config, Handle share, const int *attrs) {
    Handle (*create)(Handle, Handle, Handle, const int *) = symbol("eglCreateContext");
    Handle context = create ? create(display, config, share, attrs) : NULL;
    if (tracing()) fprintf(stderr, "DENIAL_SETTINGS_TRACE create-context=%p\n", context);
    return context;
}

void *wl_egl_window_create(struct wl_surface *surface, int width, int height) {
    if (!surface || width <= 0 || height <= 0) return NULL;
    struct window *window = calloc(1, sizeof(*window));
    if (window) *window = (struct window){surface, width, height};
    return window;
}
void wl_egl_window_destroy(struct window *window) { free(window); }
void wl_egl_window_resize(struct window *window, int width, int height, int dx, int dy) {
    (void)dx; (void)dy;
    if (window && width > 0 && height > 0) { window->width = width; window->height = height; }
}
void wl_egl_window_get_attached_size(struct window *window, int *width, int *height) {
    if (width) *width = window->width;
    if (height) *height = window->height;
}

Handle eglCreateWindowSurface(Handle display, Handle config, void *native, const int *attrs) {
    Handle (*create)(Handle, Handle, void *, const int *) = symbol("eglCreateWindowSurface");
    int (*attribute)(Handle, Handle, int, int *) = symbol("eglGetConfigAttrib");
    struct window *window = native;
    if (tracing()) fprintf(stderr, "DENIAL_SETTINGS_TRACE create-window=%dx%d\n", window ? window->width : 0, window ? window->height : 0);
    if (!window || !create || !attribute) return NULL;
    struct surface *surface = calloc(1, sizeof(*surface));
    if (!surface) return NULL;
    int n = 0;
    while (attrs && n < 30 && attrs[n] != 0x3038) {
        surface->attributes[n] = attrs[n];
        // GBM uses a back buffer; wgpu performs its own final blit before swap.
        surface->attributes[n + 1] = attrs[n] == 0x3086 ? 0x3084 : attrs[n + 1];
        n += 2;
    }
    surface->attributes[n] = 0x3038;
    int visual = 0;
    attribute(display, config, 0x302E, &visual); // EGL_NATIVE_VISUAL_ID
    if (!visual) visual = GBM_FORMAT_ARGB8888;
    surface->gbm = gbm_surface_create(device, window->width, window->height,
                                     (uint32_t)visual, GBM_BO_USE_RENDERING | GBM_BO_USE_LINEAR);
    surface->egl = surface->gbm ? create(display, config, surface->gbm, surface->attributes) : NULL;
    if (!surface->egl) {
        if (surface->gbm) gbm_surface_destroy(surface->gbm);
        free(surface);
        return NULL;
    }
    surface->window = window;
    surface->display = display;
    surface->config = config;
    surface->width = window->width;
    surface->height = window->height;
    surface->next = surfaces;
    surfaces = surface;
    return surface;
}
Handle eglCreatePlatformWindowSurface(Handle d, Handle c, void *w, const intptr_t *a) {
    int attrs[33];
    if (!a) return eglCreateWindowSurface(d, c, w, NULL);
    for (int i = 0; i < 32; i += 2) {
        attrs[i] = (int)a[i];
        if (a[i] == 0x3038) return eglCreateWindowSurface(d, c, w, attrs);
        attrs[i + 1] = (int)a[i + 1];
    }
    return NULL;
}
Handle eglCreatePlatformWindowSurfaceEXT(Handle d, Handle c, void *w, const int *a) {
    return eglCreateWindowSurface(d, c, w, a);
}
static void released(void *data, struct wl_buffer *buffer) {
    (void)buffer;
    struct frame *frame = data;
    if (frame->bo) {
        gbm_surface_release_buffer(frame->gbm, frame->bo);
        frame->bo = NULL;
    }
}
static const struct wl_buffer_listener release_listener = {released};

static void free_frames(struct surface *s) {
    for (struct frame *frame = s->frames, *next; frame; frame = next) {
        next = frame->next;
        wl_buffer_destroy(frame->buffer);
        if (frame->bo) gbm_surface_release_buffer(s->gbm, frame->bo);
        free(frame);
    }
    s->frames = NULL;
}
static Boolean resize_surface(struct surface *s) {
    if (!s || (s->width == s->window->width && s->height == s->window->height)) return 1;
    Handle (*create)(Handle, Handle, void *, const int *) = symbol("eglCreateWindowSurface");
    unsigned (*destroy)(Handle, Handle) = symbol("eglDestroySurface");
    unsigned (*make)(Handle, Handle, Handle, Handle) = symbol("eglMakeCurrent");
    Handle (*context)(void) = symbol("eglGetCurrentContext");
    Handle (*current)(int) = symbol("eglGetCurrentSurface");
    int (*attribute)(Handle, Handle, int, int *) = symbol("eglGetConfigAttrib");
    int visual = 0;
    attribute(s->display, s->config, 0x302E, &visual);
    if (!visual) visual = GBM_FORMAT_ARGB8888;
    struct gbm_surface *gbm = gbm_surface_create(device, s->window->width,
        s->window->height, (uint32_t)visual, GBM_BO_USE_RENDERING | GBM_BO_USE_LINEAR);
    Handle egl = gbm ? create(s->display, s->config, gbm, s->attributes) : NULL;
    if (!egl) { if (gbm) gbm_surface_destroy(gbm); return 0; }
    Handle draw = current(0x3059), read = current(0x305A);
    if ((draw == s->egl || read == s->egl) &&
        !make(s->display, draw == s->egl ? egl : draw,
              read == s->egl ? egl : read, context())) {
        destroy(s->display, egl);
        gbm_surface_destroy(gbm);
        return 0;
    }
    destroy(s->display, s->egl);
    free_frames(s);
    gbm_surface_destroy(s->gbm);
    s->egl = egl;
    s->gbm = gbm;
    s->width = s->window->width;
    s->height = s->window->height;
    return 1;
}
Boolean eglMakeCurrent(Handle display, Handle draw, Handle read, Handle context) {
    unsigned (*make)(Handle, Handle, Handle, Handle) = symbol("eglMakeCurrent");
    if (!resize_surface(find_surface(draw)) || !resize_surface(find_surface(read))) return 0;
    unsigned result = make ? make(display, native_surface(draw), native_surface(read), context) : 0;
    static int reported;
    if (tracing() && context && result && !reported++) {
        void (*get)(unsigned, int *) = (typeof(get))extension("glGetIntegerv");
        int vertex = -1, fragment = -1, bindings = -1, draw_buffers = -1;
        if (get) { get(0x90D6, &vertex); get(0x90DA, &fragment); get(0x90DD, &bindings); get(0x8824, &draw_buffers); }
        fprintf(stderr, "DENIAL_SETTINGS_TRACE vertex-ssbo=%d fragment-ssbo=%d storage-bindings=%d draw-buffers=%d\n", vertex, fragment, bindings, draw_buffers);
    }
    return result;
}
Boolean eglQuerySurface(Handle display, Handle value, int attribute, int *result) {
    unsigned (*query)(Handle, Handle, int, int *) = symbol("eglQuerySurface");
    return query ? query(display, native_surface(value), attribute, result) : 0;
}
Boolean eglSurfaceAttrib(Handle display, Handle value, int attribute, int result) {
    unsigned (*set)(Handle, Handle, int, int) = symbol("eglSurfaceAttrib");
    return set ? set(display, native_surface(value), attribute, result) : 0;
}
Handle eglGetCurrentSurface(int which) {
    Handle (*get)(int) = symbol("eglGetCurrentSurface");
    Handle value = get ? get(which) : NULL;
    for (struct surface *s = surfaces; s; s = s->next) if (s->egl == value) return s;
    return value;
}

static Boolean wait_for_buffer(struct surface *surface) {
    if (wl_display_dispatch_queue_pending(wayland, queue) < 0) return 0;
    // Bound the wait: a stopped compositor must not hang application shutdown.
    while (!gbm_surface_has_free_buffers(surface->gbm)) {
        while (wl_display_prepare_read_queue(wayland, queue) != 0)
            if (wl_display_dispatch_queue_pending(wayland, queue) < 0) return 0;
        wl_display_flush(wayland);
        struct pollfd p = {wl_display_get_fd(wayland), POLLIN, 0};
        if (poll(&p, 1, 1000) <= 0) { wl_display_cancel_read(wayland); return 0; }
        if (wl_display_read_events(wayland) < 0 ||
            wl_display_dispatch_queue_pending(wayland, queue) < 0) return 0;
    }
    return 1;
}

typedef Boolean (*DamageProc)(Handle, Handle, const int *, int);

// GTK uses the EXT entry point when the display advertises it. All three swap
// entry points must give Mali its own EGLSurface, then commit the resulting BO.
static Boolean swap_buffers(Handle display, Handle value, const char *damage_api,
                            const int *rects, int count) {
    struct surface *surface = find_surface(value);
    Handle native = surface ? surface->egl : value;
    if (surface && !wait_for_buffer(surface)) return 0;
    Boolean swapped;
    if (damage_api) {
        DamageProc swap = (DamageProc)extension(damage_api);
        swapped = swap && swap(display, native, rects, count);
    } else {
        Boolean (*swap)(Handle, Handle) = symbol("eglSwapBuffers");
        swapped = swap && swap(display, native);
    }
    if (!swapped || !surface) return swapped;
    struct gbm_bo *bo = gbm_surface_lock_front_buffer(surface->gbm);
    if (!bo) return 0;
    // Reuse wl_buffer objects by GBM user-data; no allocation per rendered frame.
    struct frame *frame = gbm_bo_get_user_data(bo);
    if (!frame) {
        frame = calloc(1, sizeof(*frame));
        if (!frame) { gbm_surface_release_buffer(surface->gbm, bo); return 0; }
        int fd = gbm_bo_get_fd(bo);
        if (fd < 0) { free(frame); gbm_surface_release_buffer(surface->gbm, bo); return 0; }
        struct zwp_linux_buffer_params_v1 *params = zwp_linux_dmabuf_v1_create_params(dmabuf);
        // Linear allocation was explicitly requested above.
        zwp_linux_buffer_params_v1_add(params, fd, 0, 0, gbm_bo_get_stride(bo), 0, 0);
        close(fd);
        frame->buffer = zwp_linux_buffer_params_v1_create_immed(params,
            (int)gbm_bo_get_width(bo), (int)gbm_bo_get_height(bo), gbm_bo_get_format(bo), 0);
        zwp_linux_buffer_params_v1_destroy(params);
        frame->gbm = surface->gbm;
        frame->next = surface->frames;
        surface->frames = frame;
        gbm_bo_set_user_data(bo, frame, NULL);
        wl_buffer_add_listener(frame->buffer, &release_listener, frame);
    }
    frame->bo = bo;
    wl_surface_attach(surface->window->surface, frame->buffer, 0, 0);
    wl_surface_damage(surface->window->surface, 0, 0, INT32_MAX, INT32_MAX);
    wl_surface_commit(surface->window->surface);
    int result = wl_display_flush(wayland) >= 0 || errno == EAGAIN;
    static unsigned long submitted;
    if (result && (++submitted == 1 || (tracing() && submitted % 60 == 0))) {
        const char *(*gl_string)(unsigned) = (typeof(gl_string))extension("glGetString");
        const char *renderer = gl_string ? gl_string(0x1F01) : NULL; // GL_RENDERER
        fprintf(stderr, "DENIAL_SETTINGS_GPU buffer-submit=%lu size=%dx%d swap=%s renderer=%s\n",
                submitted, surface->width, surface->height, damage_api ? damage_api : "eglSwapBuffers",
                renderer ? renderer : "unknown");
    }
    return result;
}
Boolean eglSwapBuffers(Handle display, Handle value) {
    return swap_buffers(display, value, NULL, NULL, 0);
}
Boolean eglSwapBuffersWithDamageEXT(Handle display, Handle value, const int *rects, int count) {
    return swap_buffers(display, value, "eglSwapBuffersWithDamageEXT", rects, count);
}
Boolean eglSwapBuffersWithDamageKHR(Handle display, Handle value, const int *rects, int count) {
    return swap_buffers(display, value, "eglSwapBuffersWithDamageKHR", rects, count);
}
Boolean eglSetDamageRegionKHR(Handle display, Handle value, const int *rects, int count) {
    DamageProc set = (DamageProc)extension("eglSetDamageRegionKHR");
    return set && set(display, native_surface(value), rects, count);
}
Boolean eglDestroySurface(Handle display, Handle value) {
    unsigned (*destroy)(Handle, Handle) = symbol("eglDestroySurface");
    struct surface **link = &surfaces;
    while (*link && (Handle)*link != value) link = &(*link)->next;
    unsigned result = destroy ? destroy(display, native_surface(value)) : 0;
    if (*link) {
        struct surface *surface = *link;
        *link = surface->next;
        free_frames(surface);
        gbm_surface_destroy(surface->gbm);
        free(surface);
    }
    return result;
}

Proc eglGetProcAddress(const char *name) {
#define MAP(fn) if (!strcmp(name, #fn)) return (Proc)fn
    MAP(eglGetDisplay); MAP(eglGetPlatformDisplay); MAP(eglGetPlatformDisplayEXT);
    MAP(eglQueryString); MAP(eglCreateWindowSurface); MAP(eglCreatePlatformWindowSurface);
    MAP(eglCreatePlatformWindowSurfaceEXT); MAP(eglSwapBuffers); MAP(eglDestroySurface);
    MAP(eglSwapBuffersWithDamageEXT); MAP(eglSwapBuffersWithDamageKHR); MAP(eglSetDamageRegionKHR);
    MAP(eglMakeCurrent); MAP(eglQuerySurface); MAP(eglSurfaceAttrib); MAP(eglGetCurrentSurface);
    MAP(eglChooseConfig); MAP(eglGetConfigAttrib); MAP(eglCreateContext);
    MAP(eglCreateSync); MAP(eglDestroySync); MAP(eglClientWaitSync); MAP(eglWaitSync);
    MAP(eglGetSyncAttrib); MAP(eglCreateImage); MAP(eglDestroyImage); MAP(eglCreatePlatformPixmapSurface);
    Proc (*get)(const char *) = symbol("eglGetProcAddress");
    return get ? get(name) : NULL;
}
