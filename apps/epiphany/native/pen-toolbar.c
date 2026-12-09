/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "pen-toolbar.h"
#include "ephy-embed-utils.h"
#include "ephy-tab-view.h"
#include <flutter_linux/flutter_linux.h>
#include <string.h>

typedef struct {
  EphyWindow *window;
  EphyTabView *tabs;
  FlView *view;
  FlMethodChannel *channel;
  WebKitWebView *page;
  gboolean ready;
} Toolbar;

static FlValue *
browser_state (Toolbar *bar)
{
  FlValue *state = fl_value_new_map ();
  WebKitWebView *page = bar->page;
  const char *uri = page ? ephy_web_view_get_display_address (EPHY_WEB_VIEW (page)) : NULL;
  int count = ephy_tab_view_get_n_pages (bar->tabs);

  if (g_strcmp0 (uri, "about:blank") == 0 || g_strcmp0 (uri, "about:overview") == 0 ||
      g_strcmp0 (uri, "ephy-about:overview") == 0)
    uri = NULL;
  fl_value_set_string_take (state, "uri", fl_value_new_string (uri ? uri : ""));
  fl_value_set_string_take (state, "back", fl_value_new_bool (page && webkit_web_view_can_go_back (page)));
  fl_value_set_string_take (state, "forward", fl_value_new_bool (page && webkit_web_view_can_go_forward (page)));
  fl_value_set_string_take (state, "loading", fl_value_new_bool (page && webkit_web_view_is_loading (page)));
  fl_value_set_string_take (state, "progress", fl_value_new_float (page ? webkit_web_view_get_estimated_load_progress (page) : 0));
  fl_value_set_string_take (state, "tabs", fl_value_new_int (count));
  return state;
}

static void
send_state (Toolbar *bar)
{
  if (bar->ready) {
    g_autoptr (FlValue) state = browser_state (bar);
    fl_method_channel_invoke_method (bar->channel, "state", state, NULL, NULL, NULL);
  }
}

static gboolean
page_fullscreen (WebKitWebView *page, Toolbar *bar)
{
  gtk_widget_hide (GTK_WIDGET (bar->view));
  return FALSE;
}

static gboolean
leave_fullscreen (WebKitWebView *page, Toolbar *bar)
{
  gtk_widget_show (GTK_WIDGET (bar->view));
  return FALSE;
}

static void
disconnect_page (Toolbar *bar)
{
  if (bar->page) {
    g_signal_handlers_disconnect_by_data (webkit_web_view_get_back_forward_list (bar->page), bar);
    g_signal_handlers_disconnect_by_data (bar->page, bar);
    g_clear_object (&bar->page);
  }
}

static void
page_load_changed (WebKitWebView *page, WebKitLoadEvent event, gpointer data)
{
  (void)data;
  if (event == WEBKIT_LOAD_FINISHED) {
    WebKitWebResource *resource = webkit_web_view_get_main_resource (page);
    WebKitURIResponse *response = resource ? webkit_web_resource_get_response (resource) : NULL;
    g_message ("DENIAL_WEB_LOAD finished status=%u", response ? webkit_uri_response_get_status_code (response) : 0);
  }
}

static void
active_page_changed (Toolbar *bar)
{
  GtkWidget *embed = ephy_tab_view_get_selected_page (bar->tabs);
  WebKitWebView *page = embed ? WEBKIT_WEB_VIEW (ephy_embed_get_web_view (EPHY_EMBED (embed))) : NULL;
  if (bar->page != page) {
    disconnect_page (bar);
    gtk_widget_show (GTK_WIDGET (bar->view));
    if (page) {
      bar->page = g_object_ref (page);
      g_signal_connect_swapped (page, "notify::uri", G_CALLBACK (send_state), bar);
      g_signal_connect_swapped (page, "notify::is-loading", G_CALLBACK (send_state), bar);
      g_signal_connect_swapped (page, "notify::estimated-load-progress", G_CALLBACK (send_state), bar);
      g_signal_connect (page, "load-changed", G_CALLBACK (page_load_changed), bar);
      g_signal_connect_swapped (webkit_web_view_get_back_forward_list (page), "changed", G_CALLBACK (send_state), bar);
      g_signal_connect (page, "enter-fullscreen", G_CALLBACK (page_fullscreen), bar);
      g_signal_connect (page, "leave-fullscreen", G_CALLBACK (leave_fullscreen), bar);
    }
  }
  send_state (bar);
}

static void
method_call (FlMethodChannel *channel, FlMethodCall *call, gpointer user_data)
{
  Toolbar *bar = user_data;
  const char *name = fl_method_call_get_name (call);
  WebKitWebView *page = bar->page;
  g_autoptr (FlValue) result = NULL;

  if (strcmp (name, "ready") == 0) {
    bar->ready = TRUE;
    result = browser_state (bar);
  } else if (strcmp (name, "editAddress") == 0) {
    gtk_widget_grab_focus (GTK_WIDGET (bar->view));
  } else if (strcmp (name, "newTab") == 0) {
    GActionGroup *group = gtk_widget_get_action_group (GTK_WIDGET (bar->window), "win");
    ephy_window_close_pages_view (bar->window);
    g_action_group_activate_action (group, "new-tab", NULL);
    pen_toolbar_focus_address (GTK_WIDGET (bar->view));
  } else if (strcmp (name, "tabs") == 0) {
    ephy_window_open_pages_view (bar->window);
  } else if (strcmp (name, "navigate") == 0) {
    FlValue *arg = fl_method_call_get_args (call);
    if (fl_value_get_type (arg) != FL_VALUE_TYPE_STRING) {
      fl_method_call_respond_error (call, "address", "Expected a URL or a search query", NULL, NULL);
      return;
    }
    {
      g_autofree char *url = ephy_embed_utils_normalize_or_autosearch_address (fl_value_get_string (arg));
      ephy_window_close_pages_view (bar->window);
      ephy_window_load_url (bar->window, url);
    }
  } else if (strcmp (name, "back") == 0) {
    if (page) webkit_web_view_go_back (page);
  } else if (strcmp (name, "forward") == 0) {
    if (page) webkit_web_view_go_forward (page);
  } else if (strcmp (name, "reload") == 0) {
    if (page && webkit_web_view_is_loading (page))
      webkit_web_view_stop_loading (page);
    else if (page)
      webkit_web_view_reload (page);
  } else {
    fl_method_call_respond_not_implemented (call, NULL);
    return;
  }
  fl_method_call_respond_success (call, result, NULL);
}

void
pen_toolbar_focus_address (GtkWidget *toolbar)
{
  Toolbar *bar = g_object_get_data (G_OBJECT (toolbar), "pen-toolbar");
  if (bar && bar->ready) {
    gtk_widget_grab_focus (toolbar);
    fl_method_channel_invoke_method (bar->channel, "focus", NULL, NULL, NULL, NULL);
  }
}

static void
set_toolbar_height (GtkWidget *widget, GtkAllocation *size, Toolbar *bar)
{
  gtk_widget_set_size_request (GTK_WIDGET (bar->view), -1, size->width < 480 ? 96 : 50);
}

static void
first_frame (FlView *view, gpointer user_data)
{
  g_message ("Denial Web toolbar first frame %dx%d",
             gtk_widget_get_allocated_width (GTK_WIDGET (view)),
             gtk_widget_get_allocated_height (GTK_WIDGET (view)));
}

static gboolean
toolbar_focus_out (GtkWidget *widget, GdkEventFocus *event, Toolbar *bar)
{
  if (bar->ready)
    fl_method_channel_invoke_method (bar->channel, "blur", NULL, NULL, NULL, NULL);
  return GDK_EVENT_PROPAGATE;
}

static void
toolbar_destroyed (GtkWidget *widget, Toolbar *bar)
{
  g_signal_handlers_disconnect_by_data (widget, bar);
  g_signal_handlers_disconnect_by_data (bar->window, bar);
  g_signal_handlers_disconnect_by_data (bar->tabs, bar);
  g_clear_object (&bar->tabs);
  disconnect_page (bar);
  fl_method_channel_set_method_call_handler (bar->channel, NULL, NULL, NULL);
  g_clear_object (&bar->channel);
  g_object_set_data (G_OBJECT (widget), "pen-toolbar", NULL);
  g_free (bar);
}

GtkWidget *
pen_toolbar_new (EphyWindow *window)
{
  Toolbar *bar = g_new0 (Toolbar, 1);
  const char *bundle = g_getenv ("DENIAL_WEB_BUNDLE");
  g_autofree char *aot = g_build_filename (bundle, "lib", "libapp.so", NULL);
  g_autofree char *assets = g_build_filename (bundle, "data", "flutter_assets", NULL);
  g_autofree char *icu = g_build_filename (bundle, "data", "icudtl.dat", NULL);
  g_autoptr (FlDartProject) project = fl_dart_project_new ();
  g_autoptr (FlStandardMethodCodec) codec = fl_standard_method_codec_new ();
  FlBinaryMessenger *messenger;
  EphyTabView *tabs = ephy_window_get_tab_view (window);

  fl_dart_project_set_aot_library_path (project, aot);
  fl_dart_project_set_assets_path (project, assets);
  fl_dart_project_set_icu_data_path (project, icu);
  fl_dart_project_set_enable_impeller (project, FALSE);
  bar->window = window;
  bar->tabs = g_object_ref (tabs);
  bar->view = fl_view_new (project);
  messenger = fl_engine_get_binary_messenger (fl_view_get_engine (bar->view));
  bar->channel = fl_method_channel_new (messenger, "denial/epiphany", FL_METHOD_CODEC (codec));
  fl_method_channel_set_method_call_handler (bar->channel, method_call, bar, NULL);
  g_object_set_data (G_OBJECT (bar->view), "pen-toolbar", bar);
  gtk_widget_set_size_request (GTK_WIDGET (bar->view), -1, 50);
  g_signal_connect (window, "size-allocate", G_CALLBACK (set_toolbar_height), bar);
  g_signal_connect_swapped (tabs, "notify::selected-index", G_CALLBACK (active_page_changed), bar);
  g_signal_connect_swapped (window, "notify::active-child", G_CALLBACK (active_page_changed), bar);
  g_signal_connect_swapped (tabs, "notify::n-pages", G_CALLBACK (active_page_changed), bar);
  g_signal_connect (bar->view, "destroy", G_CALLBACK (toolbar_destroyed), bar);
  g_signal_connect (bar->view, "first-frame", G_CALLBACK (first_frame), NULL);
  g_signal_connect (bar->view, "focus-out-event", G_CALLBACK (toolbar_focus_out), bar);
  return GTK_WIDGET (bar->view);
}
