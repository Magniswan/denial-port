#include <limits.h>
#include <stdint.h>
#include <stddef.h>
#include <dlfcn.h>
#include <string.h>
#include <pthread.h>
#include <stdlib.h>
#include <stdio.h>
#include <ctype.h>
#include <fcntl.h>
#include <unistd.h>

extern void *eglCreateSyncKHR(void *, unsigned, const int *);
extern unsigned eglDestroySyncKHR(void *, void *);
extern int eglClientWaitSyncKHR(void *, void *, int, uint64_t);
extern unsigned eglWaitSyncKHR(void *, void *, int);

void *eglCreateSync(void *display, unsigned type, const intptr_t *attrs) {
    if (!attrs) return eglCreateSyncKHR(display, type, NULL);
    int narrow[33];
    for (int i = 0; i < 32; i += 2) {
        if (attrs[i] == 0x3038) {
            narrow[i] = 0x3038;
            return eglCreateSyncKHR(display, type, narrow);
        }
        if (attrs[i] > INT_MAX || attrs[i] < INT_MIN ||
            attrs[i+1] > INT_MAX || attrs[i+1] < INT_MIN) return NULL;
        narrow[i] = attrs[i];
        narrow[i+1] = attrs[i+1];
    }
    return NULL;
}
unsigned eglDestroySync(void *d, void *s) { return eglDestroySyncKHR(d, s); }
int eglClientWaitSync(void *d, void *s, int flags, uint64_t time) { return eglClientWaitSyncKHR(d, s, flags, time); }
unsigned eglWaitSync(void *d, void *s, int flags) { return eglWaitSyncKHR(d, s, flags); }

typedef void (*egl_proc)(void);
static egl_proc (*vendor_address)(const char *);
static pthread_once_t load_vendor_once = PTHREAD_ONCE_INIT;

static void load_vendor(void) {
    void *vendor = dlopen("libmali.so.1", RTLD_LAZY | RTLD_NOLOAD);
    if (vendor) vendor_address = (egl_proc (*)(const char *))dlsym(vendor, "eglGetProcAddress");
}

// Impeller's GLES2 binding path uploads ordinary uniforms while the actual
// GLES3 context continues to compile the engine's ESSL 300 shaders.
#include "mali-engine-gl.h"
#include "mali-plain-uniforms.h"
#include "mali-shader-errors.h"

egl_proc eglGetProcAddress(const char *name) {
    if (!strcmp(name, "eglGetProcAddress")) return (egl_proc)eglGetProcAddress;
    if (!strcmp(name, "eglCreateSync")) return (egl_proc)eglCreateSync;
    if (!strcmp(name, "eglDestroySync")) return (egl_proc)eglDestroySync;
    if (!strcmp(name, "eglClientWaitSync")) return (egl_proc)eglClientWaitSync;
    if (!strcmp(name, "eglWaitSync")) return (egl_proc)eglWaitSync;
    pthread_once(&load_vendor_once, load_vendor);
    if (vendor_address) {
        if (!strcmp(name, "glCompileShader")) return (egl_proc)compile_shader;
        if (!strcmp(name, "glLinkProgram")) return (egl_proc)link_program;
        if (!strcmp(name, "glShaderSource")) return (egl_proc)plain_shader;
        if (!strcmp(name, "glGetString")) return (egl_proc)filtered_string;
        if (!strcmp(name, "glGetStringi")) return (egl_proc)filtered_string_i;
        if (!strcmp(name, "glGetIntegerv")) return (egl_proc)filtered_integer;
    }
    return vendor_address ? vendor_address(name) : NULL;
}
