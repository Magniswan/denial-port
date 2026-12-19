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
static int worker_result = -1;
static time_t deadline;
static int stopping;
static int exit_code;
static char log_path[PATH_MAX];
static char status_path[PATH_MAX];
static char details_path[PATH_MAX];
static char launcher_dir[PATH_MAX];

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

static void report_start_failure(const char code[4])
{
    ssize_t n;
    do {
        n = write(3, code, 3);
    } while (n < 0 && errno == EINTR);
    _exit(atoi(code));
}

static void collect_worker(void)
{
    if (!worker)
        return;

    int status = 0;
    pid_t result = waitpid(worker, &status, WNOHANG);
    if (result == worker || (result < 0 && errno == ECHILD)) {
        exit_code = result == worker ?
            (WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status)) : 125;
        char code[4] = {0};
        ssize_t n;
        do {
            n = read(worker_result, code, sizeof(code) - 1);
        } while (n < 0 && errno == EINTR);
        close(worker_result);
        worker_result = -1;
        if (n == 3 && strspn(code, "0123456789") == 3 && atoi(code) <= 255)
            exit_code = atoi(code);
        worker = 0;
    } else if (deadline && monotonic_seconds() >= deadline) {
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

static int install_root(const char *assets, char root[PATH_MAX])
{
    char profile[PATH_MAX], line[PATH_MAX + 64];
    if (!append_path(profile, assets, "install-profile.conf"))
        return 0;
    FILE *input = fopen(profile, "r");
    if (!input)
        return 0;
    int valid = 0;
    while (fgets(line, sizeof(line), input)) {
        const char *prefix = "DENIAL_INSTALL_ROOT=";
        if (strncmp(line, prefix, strlen(prefix)))
            continue;
        char *path = line + strlen(prefix);
        path[strcspn(path, "\r\n")] = 0;
        if (path[0] != '/' || strlen(path) >= PATH_MAX ||
            strstr(path, "..") || strstr(path, "//") || strlen(path) < 8)
            break;
        if (mkdir(path, 0700) != 0 && errno != EEXIST)
            break;
        struct stat info;
        if (lstat(path, &info) || !S_ISDIR(info.st_mode) || info.st_uid != geteuid() ||
            !realpath(path, root) || strcmp(path, root))
            break;
        valid = 1;
        break;
    }
    fclose(input);
    return valid;
}

static JSValue start(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    (void)self;
    collect_worker();
    if (worker)
        return JS_ThrowInternalError(ctx, "Denial 正在运行");

    char workspace[PATH_MAX], data[PATH_MAX], assets[PATH_MAX], state[PATH_MAX];
    char script[PATH_MAX], legacy[PATH_MAX], lock[PATH_MAX], output[PATH_MAX];
    if ((argc != 3 && argc != 4) || !resolve_dir(ctx, argv[0], workspace) ||
        !resolve_dir(ctx, argv[1], data) || !JS_IsString(argv[2]))
        return JS_ThrowInternalError(ctx, "Falcon 未提供应用目录");

    const char *mode = JS_ToCString(ctx, argv[2]);
    if (!mode)
        return JS_EXCEPTION;
    char approved[40] = {0};
    if (!strncmp(mode, "assist-allow-", 13) && strlen(mode) == 29 &&
        strspn(mode + 13, "0123456789abcdef") == 16)
        memcpy(approved, mode, 30);
    const char *operation = !strcmp(mode, "status") ? "status" :
                            !strcmp(mode, "support") ? "support" :
                            !strcmp(mode, "check") ? "check" :
                            !strcmp(mode, "assist-open-900") ? "assist-open-900" :
                            !strcmp(mode, "assist-open-3600") ? "assist-open-3600" :
                            !strcmp(mode, "assist-open-14400") ? "assist-open-14400" :
                            !strcmp(mode, "assist-open-43200") ? "assist-open-43200" :
                            !strcmp(mode, "assist-open-86400") ? "assist-open-86400" :
                            !strcmp(mode, "assist-close") ? "assist-close" :
                            approved[0] ? approved :
                            !strcmp(mode, "assist-poll") ? "assist-poll" :
                            !strcmp(mode, "install") ? "install" :
                            !strcmp(mode, "update") ? "update" :
                            !strcmp(mode, "repair") ? "repair" :
                            !strcmp(mode, "launcher") ? "launcher" :
                            !strcmp(mode, "history") ? "history" :
                            !strcmp(mode, "storage") ? "storage" :
                            !strcmp(mode, "uninstall") ? "uninstall" :
                            !strcmp(mode, "purge") ? "purge" :
                            !strcmp(mode, "desktop") ? "desktop" : NULL;
    JS_FreeCString(ctx, mode);
    if (!operation)
        return JS_ThrowTypeError(ctx, "Unknown Denial operation");

    if (!append_path(assets, workspace, "assets") ||
        !append_path(script, assets, "install-denial.sh") ||
        !append_path(legacy, data, "denial") ||
        !install_root(assets, state) ||
        !append_path(lock, state, "launch.lock") ||
        !append_path(output, state, !strcmp(operation, "desktop") ? "latest.log" :
                     (!strcmp(operation, "install") || !strcmp(operation, "repair")) ?
                     "installer-task.log" : "manager.log"))
        return JS_ThrowInternalError(ctx, "独立安装目录或设备配置无法使用");
    if (access(script, R_OK) != 0)
        return JS_ThrowInternalError(ctx, "找不到包内 Denial 启动脚本");
    if (mkdir(state, 0700) != 0 && errno != EEXIST)
        return JS_ThrowInternalError(ctx, "无法创建 Denial 数据目录");
    struct stat state_info;
    if (lstat(state, &state_info) != 0 || !S_ISDIR(state_info.st_mode) ||
        state_info.st_uid != geteuid())
        return JS_ThrowInternalError(ctx, "应用数据目录无法使用");

    if (!append_path(launcher_dir, state, "launcher-updates") ||
        !append_path(status_path, state, "manager-status.json") ||
        !append_path(details_path, state, "manager-details.json"))
        return JS_ThrowInternalError(ctx, "Invalid framework status path");
    char request[8192];
    size_t length = 0;
    if (!strcmp(operation, "support")) {
        if (argc != 4 || !JS_IsString(argv[3]))
            return JS_ThrowTypeError(ctx, "缺少请求内容");
        const char *raw = JS_ToCString(ctx, argv[3]);
        if (!raw) return JS_EXCEPTION;
        length = strlen(raw);
        if (length < sizeof(request)) memcpy(request, raw, length);
        JS_FreeCString(ctx, raw);
        if (!length || length >= sizeof(request))
            return JS_ThrowTypeError(ctx, "输入内容过长");
    }
    int channel[2];
    if (pipe2(channel, O_CLOEXEC | O_NONBLOCK) < 0)
        return JS_ThrowInternalError(ctx, "无法创建任务状态管道");
    const int desktop = !strcmp(operation, "desktop");
    const pid_t parent = getpid();
    pid_t child = fork();
    if (child < 0) {
        close(channel[0]);
        close(channel[1]);
        return JS_ThrowInternalError(ctx, "无法启动 Denial");
    }
    if (child == 0) {
        close(channel[0]);
        if (setsid() < 0 || prctl(PR_SET_PDEATHSIG, SIGTERM) < 0 || getppid() != parent)
            _exit(125);
        /* Reserve fd 3 before opening the lock and log. Keep it private to
         * the reporting shell. The desktop must exec directly from Falcon's
         * child for the installed display supervisor to verify its parent. */
        if (channel[1] != 3) {
            if (dup2(channel[1], 3) < 0)
                _exit(125);
            close(channel[1]);
        }
        if (fcntl(3, F_SETFD, desktop ? FD_CLOEXEC : 0) < 0)
            _exit(125);
        /* Feed only this worker. No contact details in argv, logs or request files. */
        if (length) {
            int input[2];
            if (pipe2(input, O_NONBLOCK) || write(input[1], request, length) != (ssize_t)length)
                _exit(125);
            close(input[1]);
            if (input[0] != 4) {
                if (dup2(input[0], 4) < 0) _exit(125);
                close(input[0]);
            }
        }
        int lock_fd = open(lock, O_CREAT | O_NOFOLLOW | O_WRONLY, 0600);
        if (lock_fd < 0 || flock(lock_fd, LOCK_EX | LOCK_NB) != 0)
            report_start_failure("075");
        if (desktop) {
            char previous[PATH_MAX];
            if (!append_path(previous, state, "previous-session.log") ||
                (rename(output, previous) < 0 && errno != ENOENT))
                _exit(125);
        }
        int log_fd = open(output, O_CREAT | O_NOFOLLOW | O_TRUNC | O_WRONLY, 0600);
        if (log_fd < 0)
            _exit(125);
        if (dup2(log_fd, STDOUT_FILENO) < 0 || dup2(log_fd, STDERR_FILENO) < 0)
            _exit(125);
        if (log_fd > STDERR_FILENO)
            close(log_fd);
        struct sigaction defaults = { .sa_handler = SIG_DFL };
        sigemptyset(&defaults.sa_mask);
        sigset_t empty;
        sigemptyset(&empty);
        if (sigaction(SIGCHLD, &defaults, NULL) < 0 || sigaction(SIGTERM, &defaults, NULL) < 0 ||
            sigprocmask(SIG_SETMASK, &empty, NULL) < 0)
            _exit(125);
        if (desktop) {
            execl("/bin/sh", "sh", script, assets, state, operation, legacy, (char *)NULL);
        } else {
            /* Falcon can auto-reap this child. Its shell can still wait for
             * the actual command and report its exit code over the pipe. */
            execl("/bin/sh", "sh", "-c",
                  "trap 'trap \"\" TERM; kill -TERM -$$; wait; printf 143 >&3; exit 143' TERM\n"
                  "/bin/sh \"$@\" 3>&- &\nwait $!\n"
                  "rc=$?\nprintf '%03d' \"$rc\" >&3\nexit \"$rc\"",
                  "denial-worker", script, assets, state, operation, legacy, (char *)NULL);
        }
        report_start_failure("126");
    }

    close(channel[1]);
    worker_result = channel[0];
    memcpy(log_path, output, strlen(output) + 1);
    worker = child;
    stopping = 0;
    deadline = !strcmp(operation, "desktop") ? 0 :
               monotonic_seconds() + ((!strcmp(operation, "status") || !strcmp(operation, "storage")) ? 90 :
                                      length ? 55 : !strcmp(operation, "history") ? 30 : 10800);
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

static JSValue read_result(JSContext *ctx, const char *path)
{
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return JS_ThrowInternalError(ctx, "无法读取管理器状态");
    char buffer[32768];
    ssize_t n = read(fd, buffer, sizeof(buffer));
    close(fd);
    if (n <= 0 || n == sizeof(buffer)) return JS_ThrowInternalError(ctx, "管理器数据异常");
    return JS_NewStringLen(ctx, buffer, (size_t)n);
}

static JSValue status_result(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    return read_result(ctx, status_path);
}

static JSValue display_config(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    return read_result(ctx, "/etc/miniapp/resources/cfg.json");
}

static JSValue details_result(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    return read_result(ctx, details_path);
}

/* The foreground helper has already exited. Never acquire either installer
 * lock just to read the detached installer's terminal result. */
static JSValue launcher_result(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    char path[PATH_MAX];
    if (!append_path(path, launcher_dir, "failed"))
        return JS_ThrowInternalError(ctx, "启动器更新路径异常");
    if (access(path, F_OK) == 0)
        return read_result(ctx, path);
    if (!append_path(path, launcher_dir, "installed"))
        return JS_ThrowInternalError(ctx, "启动器更新路径异常");
    return JS_NewString(ctx, access(path, F_OK) == 0 ? "installed" : "");
}

static int rotation_value_ok(const char *value)
{
    return value && (!strcmp(value, "0") || !strcmp(value, "90") ||
                     !strcmp(value, "180") || !strcmp(value, "270") ||
                     !strcmp(value, "portrait") || !strcmp(value, "firmware"));
}

static int rotation_paths(JSContext *ctx, JSValueConst *argv, char root[PATH_MAX],
                          char conf[PATH_MAX], char temp[PATH_MAX])
{
    char workspace[PATH_MAX], assets[PATH_MAX];
    return resolve_dir(ctx, argv[0], workspace) &&
           append_path(assets, workspace, "assets") && install_root(assets, root) &&
           append_path(conf, root, "hardware.conf") &&
           append_path(temp, root, "hardware.conf.XXXXXX");
}

static JSValue current_rotation(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    (void)self;
    char root[PATH_MAX], conf[PATH_MAX], temp[PATH_MAX], line[512], found[32] = {0};
    if (argc < 1 || !rotation_paths(ctx, argv, root, conf, temp))
        return JS_ThrowInternalError(ctx, "Falcon 未提供应用目录");
    FILE *input = fopen(conf, "r");
    if (input) {
        const char *prefix = "DENIAL_PANEL_ORIENTATION=";
        while (fgets(line, sizeof(line), input)) {
            if (strncmp(line, prefix, strlen(prefix))) continue;
            char *value = line + strlen(prefix);
            value[strcspn(value, "\r\n")] = 0;
            if (rotation_value_ok(value)) snprintf(found, sizeof(found), "%s", value);
        }
        fclose(input);
    }
    return JS_NewString(ctx, found);
}

static JSValue set_rotation(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv)
{
    (void)self;
    char root[PATH_MAX], conf[PATH_MAX], temp[PATH_MAX], line[512];
    if (argc < 2 || !JS_IsString(argv[1]) ||
        !rotation_paths(ctx, argv, root, conf, temp))
        return JS_ThrowInternalError(ctx, "Falcon 未提供应用目录");
    const char *value = JS_ToCString(ctx, argv[1]);
    if (!value) return JS_EXCEPTION;
    int ok = rotation_value_ok(value);
    if (ok) {
        /* 只替换方向这一行，其它 hardware.conf 配置原样保留。 */
        FILE *input = fopen(conf, "r");
        if (!input && errno != ENOENT) {
            JS_FreeCString(ctx, value);
            return JS_ThrowInternalError(ctx, "无法读取屏幕配置");
        }
        int fd = mkstemp(temp);
        FILE *output = fd < 0 ? NULL : fdopen(fd, "w");
        if (!output && fd >= 0) close(fd);
        ok = output != NULL;
        if (ok && input) {
            while (fgets(line, sizeof(line), input))
                if (strncmp(line, "DENIAL_PANEL_ORIENTATION=", 25)) {
                    if (fputs(line, output) == EOF) ok = 0;
                    if (!strchr(line, '\n') && feof(input)) fputc('\n', output);
                }
            if (ferror(input)) ok = 0;
        }
        if (input) fclose(input);
        if (ok) {
            fprintf(output, "DENIAL_PANEL_ORIENTATION=%s\n", value);
            ok = !ferror(output);
            if (fclose(output)) ok = 0;
            if (ok) ok = rename(temp, conf) == 0;
            output = NULL;
        }
        if (output) fclose(output);
        if (!ok && fd >= 0) remove(temp);
    }
    JS_FreeCString(ctx, value);
    if (!ok) return JS_ThrowInternalError(ctx, "无法保存屏幕方向");
    return JS_UNDEFINED;
}

static const JSCFunctionListEntry exports[] = {
    JS_CFUNC_DEF("displayConfig", 0, display_config),
    JS_CFUNC_DEF("statusResult", 0, status_result),
    JS_CFUNC_DEF("detailsResult", 0, details_result),
    JS_CFUNC_DEF("launcherResult", 0, launcher_result),
    JS_CFUNC_DEF("start", 3, start),
    JS_CFUNC_DEF("poll", 0, poll),
    JS_CFUNC_DEF("cancel", 0, cancel),
    JS_CFUNC_DEF("log", 0, log_tail),
    JS_CFUNC_DEF("rotation", 1, current_rotation),
    JS_CFUNC_DEF("setRotation", 2, set_rotation),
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
