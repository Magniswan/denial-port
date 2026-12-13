#define _GNU_SOURCE
#include "bridge.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <sys/eventfd.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xf86drmMode.h>
#include <drm_fourcc.h>

static struct bridge *shared;
static int notify, touch = -1, home = -1;
static uint32_t *buffers[4];
static unsigned count;
static int back_fd;

// Same JQuick input queue as Falcon's injectKey command. Dispatch a
// complete key pair, scoped to the instance that owns the Wayland window.
extern _Bool inject(int action,int key,int repeat)
    __asm__("_ZN6JQuick14injectKeyEventENS_9KeyActionE9JKKeyCodei");
static void *back_events(void *unused) {
    eventfd_t count;
    for (;;) {
        if (eventfd_read(back_fd,&count)<0) {
            if (errno==EINTR) continue;
            break;
        }
        enum { DOWN=1, UP=2, JK_KEYCODE_BACK=1 };
        inject(DOWN,JK_KEYCODE_BACK,0);
        inject(UP,JK_KEYCODE_BACK,0);
    }
    return NULL;
}

// Falcon's delayed JS finalizers and DAL callbacks can outlive a page.
// Keep code for native AMR modules mapped until this miniapp exits.
void *dlopen(const char *path, int flags) {
    void *(*load)(const char *,int) = dlsym(RTLD_NEXT, "dlopen");
    if (!load) return NULL;
    if (path && strstr(path, "/mini_app/pkg/") &&
        (strstr(path, "/libs/libjsapi_") || strstr(path, "/libs/libbusiness_")))
        flags |= RTLD_NODELETE;
    return load(path,flags);
}

// Falcon 4.8.6 registers these two gesture recognizers in its GreenUI
// dispatch table. Decline the gestures only in this windowed instance.
// Ordinary taps and application scroll views still get the full touch stream.
int no_shade(void *self, void *event)
    __asm__("_ZN7greenui15TopSwipeGesture12onTouchEventERNS_11MotionEventE");
int no_shade(void *self, void *event) { return 0; }
int no_back(void *self, void *event)
    __asm__("_ZN7greenui20LeftSwipeBackGesture12onTouchEventERNS_11MotionEventE");
int no_back(void *self, void *event) { return 0; }

__attribute__((constructor)) static void attach(void) {
    int fd;
    const char *args = getenv("DENIAL_FALCON_FDS");
    if (!args || sscanf(args, "%d,%d,%d,%d,%d", &fd, &notify, &touch, &home, &back_fd) != 5) _exit(120);
    unsetenv("LD_PRELOAD");
    unsetenv("DENIAL_FALCON_FDS");
    shared = mmap(NULL, sizeof *shared, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (shared == MAP_FAILED) _exit(121);
    close(fd);
    fcntl(notify, F_SETFD, FD_CLOEXEC);
    fcntl(touch, F_SETFD, FD_CLOEXEC);
    fcntl(home, F_SETFD, FD_CLOEXEC);
    fcntl(back_fd, F_SETFD, FD_CLOEXEC);
    pthread_t thread;
    if (pthread_create(&thread,NULL,back_events,NULL)) _exit(122);
    pthread_detach(thread);
}

static int redirected_open(const char *path, int flags, va_list args) {
    mode_t mode = 0;
    if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE)
        mode = va_arg(args, int);
    if (touch >= 0 && !strncmp(path, "/dev/input/", 11)) {
        char actual[PATH_MAX];
        if (realpath(path, actual)) {
            int fd = -1;
            if (!strcmp(actual, "/dev/input/event4")) fd = touch;
            if (!strcmp(actual, "/dev/input/event2")) fd = home;
            if (fd >= 0) {
                dprintf(2, "STOCK input %s\n", actual);
                return fcntl(fd, F_DUPFD_CLOEXEC, 3);
            }
        }
    }
    return openat(AT_FDCWD, path, flags, mode);
}
#define OPEN_WRAPPER(fn) int fn(const char *path, int flags, ...) { \
    va_list args; va_start(args, flags); \
    int fd = redirected_open(path, flags, args); \
    va_end(args); return fd; }
OPEN_WRAPPER(open64)
OPEN_WRAPPER(open)

// Keep Falcon's dumb-buffer allocation and renderer. Map the same storage
// a second time without registering a framebuffer for physical scanout.
int drmModeAddFB2(int fd, uint32_t w, uint32_t h, uint32_t format,
                  const uint32_t handles[4], const uint32_t pitches[4],
                  const uint32_t offsets[4], uint32_t *id, uint32_t flags) {
    dprintf(2, "STOCK buffer %ux%u format=%08x pitch=%u\n", w,h,format,pitches[0]);
    if (w != STRIDE || h != HEIGHT || pitches[0] != STRIDE * 4 || offsets[0] ||
        (format != DRM_FORMAT_XRGB8888 && format != DRM_FORMAT_ARGB8888) ||
        count == 4) { errno = EINVAL; return -1; }
    struct drm_mode_map_dumb map = { .handle = handles[0] };
    if (ioctl(fd, DRM_IOCTL_MODE_MAP_DUMB, &map)) { perror("STOCK map"); return -1; }
    void *p = mmap(NULL, pitches[0]*h, PROT_READ, MAP_SHARED, fd, map.offset);
    if (p == MAP_FAILED) { perror("STOCK mmap"); return -1; }
    buffers[count++] = p;
    *id = count;
    return 0;
}

static int present(uint32_t id) {
    if (!id || id > count) return 0;
    for (int i = 0; i < 3; ++i) {
        if (atomic_exchange(&shared->frames[i].in_use, 1)) continue;
        for (int y = 0; y < HEIGHT; ++y)
            memcpy(shared->frames[i].pixels[y], buffers[id-1] + y*STRIDE + LEFT, WIDTH*4);
        int old = atomic_exchange(&shared->latest, i);
        if (old >= 0) atomic_store(&shared->frames[old].in_use, 0);
        uint64_t one = 1;
        while (write(notify, &one, sizeof one)<0 && errno==EINTR) {}
        break;
    }
    return 0;
}
int drmModeSetPlane(int fd, uint32_t plane, uint32_t crtc, uint32_t id, uint32_t flags,
                    int32_t x, int32_t y, uint32_t w, uint32_t h,
                    uint32_t sx, uint32_t sy, uint32_t sw, uint32_t sh) {
    return present(id);
}
int drmModeSetCrtc(int fd, uint32_t crtc, uint32_t id, uint32_t x, uint32_t y,
                   uint32_t *connectors, int n, drmModeModeInfoPtr mode) {
    return present(id);
}
int drmModeObjectSetProperty(int fd, uint32_t object, uint32_t type,
                             uint32_t prop, uint64_t value) { return 0; }
