#include <gtk/gtk.h>
#include <gdk/gdkkeysyms.h>

/* GTK native choosers use a GtkFileChooserDialog. Helpers such as yad put
 * the same chooser widget inside their own dialog. */
static gboolean cancel_on_back(GtkWidget *dialog, GdkEventKey *event, gpointer data) {
    (void)data;
    if (event->keyval != GDK_KEY_Back) return FALSE;
    gtk_dialog_response(GTK_DIALOG(dialog), GTK_RESPONSE_CANCEL);
    return TRUE;
}

static void find_sidebar(GtkWidget *widget, gpointer data) {
    GtkWidget **sidebar = data;
    if (*sidebar) return;
    if (GTK_IS_PLACES_SIDEBAR(widget)) {
        *sidebar = widget;
    } else if (GTK_IS_CONTAINER(widget)) {
        gtk_container_forall(GTK_CONTAINER(widget), find_sidebar, data);
    }
}

static void fit_sidebar(GtkWidget *window, GtkAllocation *allocation, gpointer data) {
    (void)data;
    GtkWidget *sidebar = g_object_get_data(G_OBJECT(window), "pen-chooser-sidebar");
    if (!sidebar) return;
    gint width = allocation->width;
    GdkWindow *surface = gtk_widget_get_window(window);
    if (surface) {
        GdkMonitor *monitor = gdk_display_get_monitor_at_window(gtk_widget_get_display(window), surface);
        if (monitor) {
            GdkRectangle bounds;
            gdk_monitor_get_geometry(monitor, &bounds);
            width = MIN(width, bounds.width);
        }
    }
    gboolean wide = width >= 480;
    if (gtk_widget_get_visible(sidebar) != wide) gtk_widget_set_visible(sidebar, wide);
}

static gboolean phone_chooser(GtkWindow *dialog) {
    if (g_strcmp0(g_getenv("DENIAL_MOBILE_DEFAULT_FULLSCREEN"), "1") != 0) return FALSE;
    const gchar *state = g_getenv("XDG_STATE_HOME");
    if (state) {
        g_autofree gchar *path = g_build_filename(state, "denial", "shell-presentation", NULL);
        g_autofree gchar *mode = NULL;
        if (g_file_get_contents(path, &mode, NULL, NULL) &&
            g_strcmp0(g_strstrip(mode), "desktop") == 0) return FALSE;
    }
    GtkWindow *parent = gtk_window_get_transient_for(dialog);
    if (!parent) return TRUE;
    for (guint depth = 0; parent && depth < 16; depth++) {
        GdkWindow *surface = gtk_widget_get_window(GTK_WIDGET(parent));
        if (surface && (gdk_window_get_state(surface) &
                        (GDK_WINDOW_STATE_TILED | GDK_WINDOW_STATE_FULLSCREEN))) return TRUE;
        parent = gtk_window_get_transient_for(parent);
    }
    return FALSE;
}

static gboolean chooser_realized(GSignalInvocationHint *hint, guint count,
                                 const GValue *values, gpointer data) {
    (void)hint; (void)count; (void)data;
    GtkWidget *chooser = g_value_get_object(values);
    if (!GTK_IS_FILE_CHOOSER_DIALOG(chooser) && !GTK_IS_FILE_CHOOSER_WIDGET(chooser)) return TRUE;
    GtkWidget *top = gtk_widget_get_toplevel(chooser);
    if (!GTK_IS_DIALOG(top) || g_object_get_data(G_OBJECT(top), "pen-chooser")) return TRUE;
    g_object_set_data(G_OBJECT(top), "pen-chooser", GINT_TO_POINTER(1));
    if (gtk_file_chooser_get_action(GTK_FILE_CHOOSER(chooser)) == GTK_FILE_CHOOSER_ACTION_SAVE)
        gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(chooser), TRUE);
    gtk_window_set_resizable(GTK_WINDOW(top), TRUE);
    if (phone_chooser(GTK_WINDOW(top))) gtk_window_fullscreen(GTK_WINDOW(top));
    GtkWidget *sidebar = NULL;
    find_sidebar(top, &sidebar);
    if (sidebar) {
        g_object_set_data_full(G_OBJECT(top), "pen-chooser-sidebar", g_object_ref(sidebar), g_object_unref);
        GtkAllocation allocation;
        gtk_widget_get_allocation(top, &allocation);
        fit_sidebar(top, &allocation, NULL);
        g_signal_connect(top, "size-allocate", G_CALLBACK(fit_sidebar), NULL);
    }
    g_signal_connect(top, "key-press-event", G_CALLBACK(cancel_on_back), NULL);
    return TRUE;
}

G_MODULE_EXPORT void gtk_module_init(gint *argc, gchar ***argv) {
    (void)argc; (void)argv;
    gpointer widget_class = g_type_class_ref(GTK_TYPE_WIDGET);
    g_signal_add_emission_hook(g_signal_lookup("realize", GTK_TYPE_WIDGET), 0,
                               chooser_realized, NULL, NULL);
    g_type_class_unref(widget_class);
}
