#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "jsmodules/JSCModuleExtension.h"

static pid_t worker;
static time_t deadline;
static int stopping;
static int exit_code;
static char log_path[PATH_MAX];

static time_t monotonic_seconds(void)
{
    struct timespec now = {0};
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec;
}

static void signal_worker(int signal)
{
    if (kill(-worker, signal) == -1 && errno == ESRCH)
        kill(worker, signal);
}

static void collect_worker(void)
{
    if (!worker)
        return;

    int status = 0;
    pid_t result = waitpid(worker, &status, WNOHANG);
    if (result == worker) {
        exit_code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
        worker = 0;
    } else if (result < 0 && errno == ECHILD) {
        exit_code = 125;
        worker = 0;
    } else if (monotonic_seconds() >= deadline) {
        signal_worker(stopping ? SIGKILL : SIGTERM);
        stopping = 1;
        deadline = monotonic_seconds() + 3;
    }
}

static int resolve_dir(JSContext *ctx, JSValueConst value, char dir[PATH_MAX])
{
    if (!JS_IsString(value))
        return 0;
    const char *path = JS_ToCString(ctx, value);
    if (!path)
        return 0;
    int valid = path[0] == '/' && realpath(path, dir) != NULL;
    JS_FreeCString(ctx, path);
    return valid;
}

static int append_path(char out[PATH_MAX], const char *root, const char *suffix)
{
    int length = snprintf(out, PATH_MAX, "%s/%s", root, suffix);
    return length > 0 && length < PATH_MAX;
}

static JSValue start(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    (void)self;
    collect_worker();
    if (worker)
        return JS_ThrowInternalError(ctx, "Denial 正在运行");

    char workspace[PATH_MAX], data[PATH_MAX], assets[PATH_MAX], state[PATH_MAX];
    char script[PATH_MAX], supervisor[PATH_MAX], lock[PATH_MAX], output[PATH_MAX];
    if (argc != 3 || !resolve_dir(ctx, argv[0], workspace) ||
        !resolve_dir(ctx, argv[1], data) || !JS_IsString(argv[2]))
        return JS_ThrowInternalError(ctx, "Falcon 未提供应用目录");

    const char *mode = JS_ToCString(ctx, argv[2]);
    if (!mode)
        return JS_EXCEPTION;
    const char *operation = !strcmp(mode, "probe") ? "probe" :
                            !strcmp(mode, "desktop") ? "desktop" : NULL;
    JS_FreeCString(ctx, mode);
    if (!operation)
        return JS_ThrowTypeError(ctx, "Unknown Denial operation");

    if (!append_path(assets, workspace, "assets") ||
        !append_path(script, assets, "run-denial.sh") ||
        !append_path(supervisor, assets, "display-session") ||
        !append_path(state, data, "denial") ||
        !append_path(lock, state, "launch.lock") ||
        !append_path(output, state, "latest.log"))
        return JS_ThrowInternalError(ctx, "应用目录太长");
    if (access(script, R_OK) != 0)
        return JS_ThrowInternalError(ctx, "找不到包内 Denial 启动脚本");
    if (!strcmp(operation, "desktop") && chmod(supervisor, 0700) != 0)
        return JS_ThrowInternalError(ctx, "无法执行 Denial 显示切换程序");
    if (mkdir(state, 0700) != 0 && errno != EEXIST)
        return JS_ThrowInternalError(ctx, "无法创建 Denial 数据目录");
    struct stat state_info;
    if (lstat(state, &state_info) != 0 || !S_ISDIR(state_info.st_mode) ||
        state_info.st_uid != geteuid())
        return JS_ThrowInternalError(ctx, "应用数据目录无法使用");

    const pid_t parent = getpid();
    pid_t child = fork();
    if (child < 0)
        return JS_ThrowInternalError(ctx, "无法启动 Denial");
    if (child == 0) {
        if (setsid() < 0 || prctl(PR_SET_PDEATHSIG, SIGTERM) < 0 || getppid() != parent)
            _exit(125);
        int lock_fd = open(lock, O_CREAT | O_NOFOLLOW | O_WRONLY, 0600);
        if (lock_fd < 0 || flock(lock_fd, LOCK_EX | LOCK_NB) != 0)
            _exit(75);
        int log_fd = open(output, O_CREAT | O_NOFOLLOW | O_TRUNC | O_WRONLY, 0600);
        if (log_fd < 0)
            _exit(125);
        if (dup2(log_fd, STDOUT_FILENO) < 0 || dup2(log_fd, STDERR_FILENO) < 0)
            _exit(125);
        if (log_fd > STDERR_FILENO)
            close(log_fd);
        sigset_t empty;
        sigemptyset(&empty);
        sigprocmask(SIG_SETMASK, &empty, NULL);
        execl("/bin/sh", "sh", script, assets, state, operation, (char *)NULL);
        _exit(126);
    }

    memcpy(log_path, output, strlen(output) + 1);
    worker = child;
    stopping = 0;
    deadline = monotonic_seconds() + 180;
    return JS_UNDEFINED;
}

static JSValue poll(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    (void)self;
    (void)argc;
    (void)argv;
    collect_worker();
    return JS_NewInt32(ctx, worker ? -1 : exit_code);
}

static JSValue cancel(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    (void)ctx;
    (void)self;
    (void)argc;
    (void)argv;
    collect_worker();
    if (worker && !stopping) {
        signal_worker(SIGTERM);
        stopping = 1;
        deadline = monotonic_seconds() + 3;
    }
    return JS_UNDEFINED;
}

static JSValue log_tail(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    (void)self;
    (void)argc;
    (void)argv;
    char buffer[1024];
    int fd = open(log_path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0)
        return JS_NewString(ctx, "");
    off_t size = lseek(fd, 0, SEEK_END);
    off_t start = size > (off_t)sizeof(buffer) ? size - (off_t)sizeof(buffer) : 0;
    if (size <= 0 || lseek(fd, start, SEEK_SET) < 0) {
        close(fd);
        return JS_NewString(ctx, "");
    }
    ssize_t length = read(fd, buffer, sizeof(buffer));
    close(fd);
    if (length <= 0)
        return JS_NewString(ctx, "");
    while (length && (buffer[length - 1] == '\n' || buffer[length - 1] == '\r'))
        --length;
    ssize_t first = length;
    while (first && buffer[first - 1] != '\n')
        --first;
    while (first < length && ((unsigned char)buffer[first] & 0xc0) == 0x80)
        ++first;
    return JS_NewStringLen(ctx, buffer + first, (size_t)(length - first));
}

static const JSCFunctionListEntry exports[] = {
    JS_CFUNC_DEF("start", 3, start),
    JS_CFUNC_DEF("poll", 0, poll),
    JS_CFUNC_DEF("cancel", 0, cancel),
    JS_CFUNC_DEF("log", 0, log_tail),
};

static int init(JSContext *ctx, JSModuleDef *module)
{
    return JS_SetModuleExportList(ctx, module, exports, sizeof(exports) / sizeof(exports[0]));
}

static JSModuleDef *load(JSContext *ctx, const char *name)
{
    JSModuleDef *module = JS_NewCModule(ctx, name, init);
    if (module)
        JS_AddModuleExportList(ctx, module, exports, sizeof(exports) / sizeof(exports[0]));
    return module;
}

__attribute__((visibility("default"))) void custom_init_jsapis(void)
{
    registerCModuleLoader("denial_port", load);
}
