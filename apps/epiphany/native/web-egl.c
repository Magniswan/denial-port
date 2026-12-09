/* SPDX-License-Identifier: GPL-3.0-or-later */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <gbm.h>

/* The WebKit renderer requests a surfaceless EGL display. The Orange driver
 * supports offscreen contexts on a GBM display backed by the session DRM node. */
static pthread_once_t once = PTHREAD_ONCE_INIT;
static EGLDisplay display = EGL_NO_DISPLAY;

static __eglMustCastToProperFunctionPointerType vendor_proc(const char *name) {
    PFNEGLGETPROCADDRESSPROC lookup = dlsym(RTLD_NEXT, "eglGetProcAddress");
    return lookup ? lookup(name) : NULL;
}

static void open_display(void) {
    const char *node = getenv("DENIAL_SETTINGS_DRM_DEVICE");
    PFNEGLGETPLATFORMDISPLAYEXTPROC get = (PFNEGLGETPLATFORMDISPLAYEXTPROC)vendor_proc("eglGetPlatformDisplayEXT");
    struct gbm_device *(*create)(int) = dlsym(RTLD_NEXT, "gbm_create_device");
    if (!node || !get || !create) return;
    int fd = open(node, O_RDWR | O_CLOEXEC);
    if (fd < 0) return;
    struct gbm_device *device = create(fd);
    if (!device) { close(fd); return; }
    display = get(EGL_PLATFORM_GBM_KHR, device, NULL);
    if (display == EGL_NO_DISPLAY) {
        void (*destroy)(struct gbm_device *) = dlsym(RTLD_NEXT, "gbm_device_destroy");
        if (destroy) destroy(device);
        close(fd);
    }
}

EGLDisplay eglGetDisplay(EGLNativeDisplayType native) {
    if (native == EGL_DEFAULT_DISPLAY) {
        pthread_once(&once, open_display);
        return display;
    }
    PFNEGLGETDISPLAYPROC get = dlsym(RTLD_NEXT, "eglGetDisplay");
    return get ? get(native) : EGL_NO_DISPLAY;
}

EGLDisplay eglGetPlatformDisplay(EGLenum platform, void *native, const EGLAttrib *attributes) {
    if (!native && platform == EGL_PLATFORM_SURFACELESS_MESA) {
        pthread_once(&once, open_display);
        return display;
    }
    PFNEGLGETPLATFORMDISPLAYPROC get = dlsym(RTLD_NEXT, "eglGetPlatformDisplay");
    if (!get && !attributes) {
        PFNEGLGETPLATFORMDISPLAYEXTPROC ext = (PFNEGLGETPLATFORMDISPLAYEXTPROC)vendor_proc("eglGetPlatformDisplayEXT");
        return ext ? ext(platform, native, NULL) : EGL_NO_DISPLAY;
    }
    return get ? get(platform, native, attributes) : EGL_NO_DISPLAY;
}

EGLDisplay eglGetPlatformDisplayEXT(EGLenum platform, void *native, const EGLint *attributes) {
    if (!native && platform == EGL_PLATFORM_SURFACELESS_MESA) {
        pthread_once(&once, open_display);
        return display;
    }
    PFNEGLGETPLATFORMDISPLAYEXTPROC get = (PFNEGLGETPLATFORMDISPLAYEXTPROC)vendor_proc("eglGetPlatformDisplayEXT");
    return get ? get(platform, native, attributes) : EGL_NO_DISPLAY;
}

const char *eglQueryString(EGLDisplay dpy, EGLint name) {
    PFNEGLQUERYSTRINGPROC query = dlsym(RTLD_NEXT, "eglQueryString");
    const char *value = query ? query(dpy, name) : NULL;
    if (dpy == EGL_NO_DISPLAY && name == EGL_EXTENSIONS && value && strstr(value, "EGL_KHR_platform_gbm")) {
        pthread_once(&once, open_display);
        if (display != EGL_NO_DISPLAY)
            return "EGL_EXT_client_extensions EGL_EXT_platform_base EGL_KHR_platform_gbm EGL_MESA_platform_surfaceless";
    }
    return value;
}

static void record_renderer(void) {
    const GLubyte *(*get_string)(GLenum) = dlsym(RTLD_NEXT, "glGetString");
    const char *renderer = get_string ? (const char *)get_string(GL_RENDERER) : NULL;
    const char *process = getenv("DENIAL_WEB_PROCESS_NAME");
    fprintf(stderr, "DENIAL_WEB process=%s pid=%ld GL_RENDERER=%s\n",
            process ? process : "unknown", (long)getpid(), renderer ? renderer : "unknown");
}

EGLBoolean eglMakeCurrent(EGLDisplay dpy, EGLSurface draw, EGLSurface read, EGLContext ctx) {
    static pthread_once_t first_context = PTHREAD_ONCE_INIT;
    PFNEGLMAKECURRENTPROC make_current = dlsym(RTLD_NEXT, "eglMakeCurrent");
    EGLBoolean ok = make_current && make_current(dpy, draw, read, ctx);
    if (ok && ctx != EGL_NO_CONTEXT) pthread_once(&first_context, record_renderer);
    return ok;
}

__eglMustCastToProperFunctionPointerType eglGetProcAddress(const char *name) {
    /* libepoxy and ANGLE also resolve these functions through EGL. */
#define RETURN_EGL(fn) if (!strcmp(name, #fn)) return (__eglMustCastToProperFunctionPointerType)fn
    RETURN_EGL(eglGetDisplay);
    RETURN_EGL(eglGetPlatformDisplay);
    RETURN_EGL(eglGetPlatformDisplayEXT);
    RETURN_EGL(eglQueryString);
    RETURN_EGL(eglMakeCurrent);
#undef RETURN_EGL
    return vendor_proc(name);
}
