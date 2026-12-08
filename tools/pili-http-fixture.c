#define _GNU_SOURCE
#include <arpa/inet.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int send_all(int fd, const void *data, size_t size) {
    const char *p = data;
    while (size) {
        ssize_t n = send(fd, p, size, MSG_NOSIGNAL);
        if (n <= 0) return -1;
        p += n; size -= (size_t)n;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2) return 64;
    FILE *file = fopen(argv[1], "rb");
    if (!file) return 2;
    fseek(file, 0, SEEK_END);
    long length = ftell(file);
    if (length < 300000 || length > 8000000) return 3;
    rewind(file);
    char *data = malloc((size_t)length);
    if (!data || fread(data, 1, (size_t)length, file) != (size_t)length) return 4;
    fclose(file);
    int server = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in address = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    if (server < 0 || bind(server, (struct sockaddr *)&address, sizeof(address)) || listen(server, 4)) return 5;
    socklen_t size = sizeof(address);
    getsockname(server, (struct sockaddr *)&address, &size);
    printf("FIXTURE_PORT=%u\n", ntohs(address.sin_port)); fflush(stdout);
    int cut = 0;
    for (;;) {
        int client = accept(server, NULL, NULL);
        if (client < 0) continue;
        char request[8192] = {0}; size_t used = 0;
        while (used < sizeof(request) - 1 && !strstr(request, "\r\n\r\n")) {
            ssize_t n = recv(client, request + used, sizeof(request) - 1 - used, 0);
            if (n <= 0) break;
            used += (size_t)n;
        }
        long offset = 0;
        char *range = strcasestr(request, "\r\nRange: bytes=");
        if (range) offset = strtol(range + strlen("\r\nRange: bytes="), NULL, 10);
        if (offset < 0 || offset >= length) { close(client); continue; }
        char headers[512];
        int n = snprintf(headers, sizeof(headers),
            "HTTP/1.1 %s\r\nContent-Type: video/mp4\r\nContent-Length: %ld\r\n"
            "Accept-Ranges: bytes\r\nContent-Range: bytes %ld-%ld/%ld\r\nConnection: close\r\n\r\n",
            range ? "206 Partial Content" : "200 OK", length - offset, offset, length - 1, length);
        printf("REQUEST_OFFSET=%ld\n", offset); fflush(stdout);
        send_all(client, headers, (size_t)n);
        size_t amount = (size_t)(length - offset);
        if (!cut && amount > 200000) { cut = 1; amount = 200000; puts("CUT_RESPONSE=200000"); fflush(stdout); }
        send_all(client, data + offset, amount);
        shutdown(client, SHUT_RDWR); close(client);
    }
}
