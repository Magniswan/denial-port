#include <ctype.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    const char *network = argv[2];
    if (!*network || strlen(network) > 10 || strspn(network, "0123456789") != strlen(network)) return 2;
    char psk[66];
    if (!fgets(psk, sizeof(psk), stdin) || strlen(psk) != 65 || psk[64] != '\n') return 2;
    for (size_t i = 0; i < 64; ++i) {
        if (!isxdigit((unsigned char)psk[i])) return 2;
    }
    psk[64] = '\0';
    struct sockaddr_un remote = {.sun_family = AF_UNIX};
    if (strlen(argv[1]) >= sizeof(remote.sun_path)) return 2;
    strcpy(remote.sun_path, argv[1]);

    char directory[] = "/tmp/denial-wifi-XXXXXX";
    if (!mkdtemp(directory)) return 3;
    struct sockaddr_un local = {.sun_family = AF_UNIX};
    snprintf(local.sun_path, sizeof(local.sun_path), "%s/ctrl", directory);
    int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    int result = 3;
    struct timeval timeout = {.tv_sec = 3};
    if (fd >= 0 &&
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) == 0 &&
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) == 0 &&
        bind(fd, (struct sockaddr *)&local, sizeof(local)) == 0 &&
        connect(fd, (struct sockaddr *)&remote, sizeof(remote)) == 0) {
        char command[100], response[16];
        int length = snprintf(command, sizeof(command), "SET_NETWORK %s psk %s", network, psk);
        if (send(fd, command, (size_t)length, 0) == length) {
            ssize_t received = recv(fd, response, sizeof(response), 0);
            if (received == 3 && memcmp(response, "OK\n", 3) == 0) result = 0;
        }
    }
    if (fd >= 0) close(fd);
    unlink(local.sun_path);
    rmdir(directory);
    return result;
}
