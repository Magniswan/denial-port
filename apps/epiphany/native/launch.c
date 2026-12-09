/* SPDX-License-Identifier: GPL-3.0-or-later */
#define _GNU_SOURCE
#include <dirent.h>
#include <err.h>
#include <errno.h>
#include <libgen.h>
#include <limits.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

static char *join(const char *dir, const char *name) {
    char *path;
    if (asprintf(&path, "%s/%s", dir, name) < 0) err(1, "path");
    return path;
}

/* Keep the firmware directory (and its submounts) visible while adding a
 * missing entry on a read-only filesystem. All mounts belong to this app. */
static void shadow_directory(const char *path) {
    char temporary[] = "/tmp/denial-web.XXXXXX";
    if (!mkdtemp(temporary)) err(1, "mkdtemp");
    if (mount(path, temporary, NULL, MS_BIND | MS_REC, NULL)) {
        int saved = errno;
        rmdir(temporary);
        errno = saved;
        err(1, "preserve %s", path);
    }
    if (mount("tmpfs", path, "tmpfs", MS_NOSUID | MS_NODEV, "mode=0755"))
        err(1, "private %s", path);
    char *lower = join(path, ".denial-firmware");
    if (mkdir(lower, 0700) || mount(temporary, lower, NULL, MS_MOVE, NULL) || rmdir(temporary))
        err(1, "restore %s", path);
    DIR *dir = opendir(lower);
    if (!dir) err(1, "%s", lower);
    struct dirent *entry;
    while ((entry = readdir(dir))) {
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
        char *link = join(path, entry->d_name);
        char *target = join(".denial-firmware", entry->d_name);
        if (symlink(target, link)) err(1, "preserve %s", link);
        free(target);
        free(link);
    }
    closedir(dir);
    free(lower);
}

/* Install the first absent pathname component in a private tmpfs. Existing
 * mountpoints can take a simple bind mount without rebuilding their parent. */
static void expose(const char *parent, const char *relative, const char *source) {
    char *target = join(parent, relative);
    if (access(target, F_OK) == 0) {
        if (mount(source, target, NULL, MS_BIND, NULL)) err(1, "bind %s", target);
        free(target);
        return;
    }
    if (errno != ENOENT) err(1, "%s", target);
    free(target);
    char *next = strdup(relative);
    if (!next) err(1, "strdup");
    char *tail = strchr(next, '/');
    if (tail) *tail++ = '\0';
    target = join(parent, next);
    if (access(target, F_OK) != 0) {
        if (errno != ENOENT) err(1, "%s", target);
        shadow_directory(parent);
        /* A dangling firmware symlink may occupy the spot in our new view. */
        if (unlink(target) && errno != ENOENT) err(1, "%s", target);
        if (tail && mkdir(target, 0755)) err(1, "%s", target);
        if (!tail && symlink(source, target)) err(1, "%s", target);
    }
    if (tail) expose(target, tail, source);
    free(target);
    free(next);
}

static const char *required(const char *key) {
    const char *value = getenv(key);
    if (!value || !*value) errx(1, "missing %s", key);
    return value;
}

int main(int argc, char **argv) {
    const char *name = basename(argv[0]);
    if (!strcmp(name, "WebKitWebProcess") || !strcmp(name, "WebKitNetworkProcess") ||
        !strcmp(name, "WebKitGPUProcess") || !strcmp(name, "ephy-profile-migrator")) {
        int renderer = !strcmp(name, "WebKitWebProcess") || !strcmp(name, "WebKitGPUProcess");
        const char *dir = !strcmp(name, "ephy-profile-migrator") ?
                          required("DENIAL_WEB_BUNDLE") : required("DENIAL_WEB_PROCESSES");
        char *program = join(dir, !strcmp(name, "ephy-profile-migrator") ? "libexec/ephy-profile-migrator" : name);
        char **args = calloc((size_t)argc + 9, sizeof(*args));
        if (!args) err(1, "calloc");
        int i = 0;
        args[i++] = (char *)required("DENIAL_WEB_LOADER");
        args[i++] = "--inhibit-cache";
        args[i++] = "--library-path";
        const char *preload = getenv(renderer ? "DENIAL_WEB_PROCESS_PRELOAD" : "DENIAL_WEB_COMMON_PRELOAD");
        args[i++] = (char *)required(renderer && preload ? "DENIAL_WEB_PROCESS_LIBS" : "DENIAL_WEB_LIBS");
        if (preload) {
            args[i++] = "--preload";
            args[i++] = (char *)preload;
            if (renderer) {
                setenv("DENIAL_WEB_PROCESS_NAME", name, 1);
                setenv("EGL_PLATFORM", "gbm", 1);
            }
        }
        args[i++] = program;
        memcpy(args + i, argv + 1, (size_t)argc * sizeof(char *));
        execv(args[0], args);
        err(127, "%s", program);
    }

    char *self = realpath("/proc/self/exe", NULL);
    if (!self) err(1, "resolve browser bundle");
    char *bundle = dirname(self);
    if (unshare(CLONE_NEWNS) || mount(NULL, "/", NULL, MS_PRIVATE | MS_REC, NULL))
        err(1, "browser mount namespace");
    expose("/usr/lib", "aarch64-linux-gnu/webkit2gtk-4.1", join(bundle, "helpers"));
    expose("/etc", "ssl/certs/ca-certificates.crt", join(bundle, "data/ca-certificates.crt"));
    if (setenv("DENIAL_WEB_BUNDLE", bundle, 1)) err(1, "bundle environment");
    char **args = calloc((size_t)argc + 2, sizeof(*args));
    if (!args) err(1, "calloc");
    args[0] = "/bin/sh";
    args[1] = join(bundle, "start.sh");
    memcpy(args + 2, argv + 1, (size_t)argc * sizeof(char *));
    execv(args[0], args);
    err(127, "start browser");
}
