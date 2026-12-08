#include <mpv/client.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc < 2 || argc > 4) return 64;
    const char *hwdec = argc >= 3 ? argv[2] : "rkmpp-copy";
    double target_seconds = getenv("PILI_PROBE_SECONDS") ? atof(getenv("PILI_PROBE_SECONDS")) : 0.2;
    if (target_seconds <= 0 || target_seconds > 10) return 64;
    mpv_handle *mpv = mpv_create();
    if (!mpv) return 2;
    mpv_set_option_string(mpv, "vo", "null");
    mpv_set_option_string(mpv, "ao", "null");
    if (mpv_set_option_string(mpv, "hwdec", hwdec) < 0) return 8;
    mpv_set_option_string(mpv, "config", "no");
    mpv_set_option_string(mpv, "audio", "no");
    mpv_set_option_string(mpv, "terminal", "yes");
    mpv_set_option_string(mpv, "msg-level", "vd=debug");
    if (argc == 4 && mpv_set_option_string(mpv, "stream-lavf-o", argv[3]) < 0) return 9;
    if (mpv_initialize(mpv) < 0) return 3;
    char *version = mpv_get_property_string(mpv, "mpv-version");
    printf("MPV_VERSION=%s REQUESTED_HWDEC=%s\n", version ? version : "unknown", hwdec);
    mpv_free(version);
    if (!strcmp(argv[1], "--list")) {
        char *decoders = mpv_get_property_string(mpv, "decoder-list");
        int available = decoders && strstr(decoders, "h264_rkmpp") && strstr(decoders, "hevc_rkmpp");
        printf("MPV_RKMPP_DECODERS=%s\n", available ? "available" : "MISSING");
        mpv_free(decoders);
        mpv_terminate_destroy(mpv);
        return available ? 0 : 4;
    }
    const char *load[] = {"loadfile", argv[1], NULL};
    if (mpv_command(mpv, load) < 0) return 5;
    int hardware = 0;
    for (int i = 0; i < 200; ++i) {
        mpv_event *event = mpv_wait_event(mpv, 0.1);
        char *value = mpv_get_property_string(mpv, "hwdec-current");
        double position = 0;
        mpv_get_property(mpv, "time-pos", MPV_FORMAT_DOUBLE, &position);
        if (value && strstr(value, "rkmpp") && position >= target_seconds) {
            hardware = 1;
            printf("MPV_HWDEC_CURRENT=%s VIDEO_TIME=%.3f\n", value, position);
            mpv_free(value);
            break;
        }
        mpv_free(value);
        if (event->event_id == MPV_EVENT_END_FILE) break;
    }
    if (hardware) {
        const char *seek[] = {"seek", "0", "absolute+exact", NULL};
        if (mpv_command(mpv, seek) < 0) hardware = 0;
        int seeking = 0, recovered = 0;
        for (int i = 0; hardware && i < 200; ++i) {
            mpv_event *event = mpv_wait_event(mpv, 0.1);
            if (event->event_id == MPV_EVENT_SEEK) seeking = 1;
            double position = 0;
            mpv_get_property(mpv, "time-pos", MPV_FORMAT_DOUBLE, &position);
            if (seeking && position >= target_seconds) {
                char *value = mpv_get_property_string(mpv, "hwdec-current");
                recovered = value && strstr(value, "rkmpp");
                if (recovered) printf("MPV_SEEK_RECOVERED=%s VIDEO_TIME=%.3f\n", value, position);
                mpv_free(value);
                break;
            }
            if (event->event_id == MPV_EVENT_END_FILE) break;
        }
        hardware = hardware && recovered;
    }
    mpv_terminate_destroy(mpv);
    return hardware ? 0 : 6;
}
