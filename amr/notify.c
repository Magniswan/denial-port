#include <gio/gio.h>
#include <stdio.h>
#include <string.h>

/* Exit after delivery. Denial uses desktop-entry to focus or start the app. */
int main(int argc, char **argv) {
    if (argc != 7) return 2;
    const char *entry = argv[1], *category = argv[2];
    const gboolean quiet = strcmp(category, "music.playing") == 0;
    GError *error = NULL;
    GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
    GVariant *reply = NULL;
    if (bus) {
        GVariantBuilder hints;
        g_variant_builder_init(&hints, G_VARIANT_TYPE_VARDICT);
        g_variant_builder_add(&hints, "{sv}", "desktop-entry", g_variant_new_string(entry));
        g_variant_builder_add(&hints, "{sv}", "category", g_variant_new_string(category));
        if (quiet) {
            g_variant_builder_add(&hints, "{sv}", "x-denial-alert", g_variant_new_boolean(FALSE));
            g_variant_builder_add(&hints, "{sv}", "suppress-sound", g_variant_new_boolean(TRUE));
        }
        reply = g_dbus_connection_call_sync(bus, "org.freedesktop.Notifications",
            "/org/freedesktop/Notifications", "org.freedesktop.Notifications", "Notify",
            g_variant_new("(susss@as@a{sv}i)", argv[3], (guint32)g_ascii_strtoull(argv[6], NULL, 10),
                "", argv[4], argv[5],
                g_variant_new_strv(NULL, 0), g_variant_builder_end(&hints), -1),
            G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, NULL, &error);
        g_object_unref(bus);
    }
    if (error) {
        fprintf(stderr, "denial-notify: %s\n", error->message);
        g_error_free(error);
        return 1;
    }
    if (!reply) return 1;
    guint32 id;
    g_variant_get(reply, "(u)", &id);
    printf("%u\n", id);
    g_variant_unref(reply);
    return 0;
}
