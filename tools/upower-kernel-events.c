// Buildroot uses mdev, so no udev daemon rebroadcasts power-supply events.
// Only this UPower process listens directly to the kernel's netlink channel.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>

struct udev;
struct udev_monitor;

struct udev_monitor *udev_monitor_new_from_netlink(struct udev *context,
                                                 const char *name) {
    typedef struct udev_monitor *(*create_monitor)(struct udev *, const char *);
    create_monitor original = (create_monitor)dlsym(RTLD_NEXT, "udev_monitor_new_from_netlink");
    if (!original) return NULL;
    return original(context, name && strcmp(name, "udev") == 0 ? "kernel" : name);
}
