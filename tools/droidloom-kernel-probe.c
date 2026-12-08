// Probe the running kernel in disposable children; no mounts or device writes.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <linux/seccomp.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static void namespace_probe(const char *name, int flag) {
    fflush(stdout);
    pid_t pid = fork();
    if (pid == -1) { perror("fork"); return; }
    if (pid == 0) {
        errno = 0;
        int result = unshare(flag);
        int error = errno;
        printf("unshare.%s=%s errno=%d (%s)\n", name,
               result == 0 ? "supported" : "failed", error, strerror(error));
        fflush(stdout);
        _exit(0);
    }
    int status;
    if (waitpid(pid, &status, 0) == -1) perror("waitpid");
}

int main(void) {
    namespace_probe("mnt", CLONE_NEWNS);
    namespace_probe("pid", CLONE_NEWPID);
    namespace_probe("ipc", CLONE_NEWIPC);
    namespace_probe("net", CLONE_NEWNET);
    namespace_probe("uts", CLONE_NEWUTS);
    namespace_probe("user", CLONE_NEWUSER);
    unsigned int action = SECCOMP_RET_ALLOW;
    int seccomp = syscall(SYS_seccomp, SECCOMP_GET_ACTION_AVAIL, 0, &action);
    printf("seccomp.action_query=%s\n", seccomp == 0 ? "supported" : strerror(errno));
    int fd = syscall(SYS_memfd_create, "droidloom-probe", 3U);
    printf("memfd=%s\n", fd >= 0 ? "supported" : strerror(errno));
    if (fd >= 0) {
        int seals = fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW);
        printf("memfd.seals=%s\n", seals == 0 ? "supported" : strerror(errno));
        close(fd);
    }
    const char *paths[] = {"/dev/binder", "/dev/hwbinder", "/dev/vndbinder", "/dev/binderfs/binder", "/dev/mali0", NULL};
    for (int i = 0; paths[i]; i++)
        printf("path.%s=%s\n", paths[i], access(paths[i], F_OK) == 0 ? "present" : "absent");
    return 0;
}
