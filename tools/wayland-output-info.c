// Read-only output protocol probe: does not create surfaces or capture pixels.
#include <stdio.h>
#include <string.h>
#include <wayland-client.h>
static void geometry(void *d, struct wl_output *o, int32_t x, int32_t y,
                     int32_t w, int32_t h, int32_t s, const char *make,
                     const char *model, int32_t transform) {
    (void)d; (void)o; (void)s;
    printf("geometry origin=%d,%d physical_mm=%dx%d transform=%d make=%s model=%s\n", x,y,w,h,transform,make,model);
}
static void mode(void *d, struct wl_output *o, uint32_t flags, int32_t w, int32_t h, int32_t rate) {
    (void)d; (void)o;
    printf("mode width=%d height=%d refresh=%d current=%d\n", w,h,rate,!!(flags & WL_OUTPUT_MODE_CURRENT));
}
static void done(void *d, struct wl_output *o) { (void)d; (void)o; }
static void scale(void *d, struct wl_output *o, int32_t value) { (void)d; (void)o; printf("scale=%d\n", value); }
static void name(void *d, struct wl_output *o, const char *value) { (void)d; (void)o; printf("output=%s\n", value); }
static void description(void *d, struct wl_output *o, const char *value) { (void)d; (void)o; printf("description=%s\n", value); }
static const struct wl_output_listener listener = { geometry, mode, done, scale, name, description };
static void global(void *data, struct wl_registry *registry, uint32_t id, const char *interface, uint32_t version) {
    (void)data;
    if (!strcmp(interface, "wl_output")) {
        struct wl_output *output = wl_registry_bind(registry, id, &wl_output_interface, version < 4 ? version : 4);
        wl_output_add_listener(output, &listener, NULL);
    }
}
static void removed(void *d, struct wl_registry *r, uint32_t id) { (void)d; (void)r; (void)id; }
int main(void) {
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) { perror("wl_display_connect"); return 1; }
    struct wl_registry *registry = wl_display_get_registry(display);
    static const struct wl_registry_listener callbacks = { global, removed };
    wl_registry_add_listener(registry, &callbacks, NULL);
    int result = wl_display_roundtrip(display) < 0 || wl_display_roundtrip(display) < 0;
    wl_registry_destroy(registry);
    wl_display_disconnect(display);
    return result;
}
