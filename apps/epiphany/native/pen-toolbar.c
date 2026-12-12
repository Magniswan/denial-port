/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "pen-toolbar.h"
#include "pen-library.h"
#include "ephy-downloads-manager.h"
#include "ephy-embed-shell.h"
#include "ephy-shell.h"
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
  GtkWidget *deck;
  EphyDownloadsManager *downloads;
  gboolean expanded;
  gboolean finding;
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
      g_strcmp0 (uri, "ephy-about:overview") == 0 || g_strcmp0 (uri, "ephy-about:incognito") == 0)
    uri = NULL;
  fl_value_set_string_take (state, "uri", fl_value_new_string (uri ? uri : ""));
  fl_value_set_string_take (state, "back", fl_value_new_bool (page && webkit_web_view_can_go_back (page)));
  fl_value_set_string_take (state, "forward", fl_value_new_bool (page && webkit_web_view_can_go_forward (page)));
  fl_value_set_string_take (state, "loading", fl_value_new_bool (page && webkit_web_view_is_loading (page)));
  fl_value_set_string_take (state, "progress", fl_value_new_float (page ? webkit_web_view_get_estimated_load_progress (page) : 0));
  fl_value_set_string_take (state, "tabs", fl_value_new_int (count));
  pen_library_state (state, page);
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

static void
set_panel (Toolbar *bar, gboolean expanded)
{
  GtkWidget *view = GTK_WIDGET (bar->view);
  bar->expanded = expanded;
  gtk_widget_set_vexpand (view, expanded);
  gtk_box_set_child_packing (GTK_BOX (gtk_widget_get_parent (view)), view, expanded, TRUE, 0, GTK_PACK_START);
  gtk_widget_set_visible (bar->deck, !expanded);
  if (expanded)
    gtk_widget_grab_focus (view);
}

static void
end_find (Toolbar *bar)
{
  if (bar->page && bar->finding)
    webkit_find_controller_search_finish (webkit_web_view_get_find_controller (bar->page));
  bar->finding = FALSE;
}

static void
matches (WebKitFindController *controller, guint count, Toolbar *bar)
{
  if (bar->finding) {
    g_autoptr (FlValue) result = fl_value_new_int (count);
    fl_method_channel_invoke_method (bar->channel, "matches", result, NULL, NULL, NULL);
  }
}

static void
no_matches (WebKitFindController *controller, Toolbar *bar)
{
  matches (controller, 0, bar);
}

static gboolean
page_fullscreen (WebKitWebView *page, Toolbar *bar)
{
  if (bar->expanded)
    set_panel (bar, FALSE);
  if (bar->ready)
    fl_method_channel_invoke_method (bar->channel, "dismiss", NULL, NULL, NULL, NULL);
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
    end_find (bar);
    g_signal_handlers_disconnect_by_data (webkit_web_view_get_find_controller (bar->page), bar);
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
    if (bar->ready && bar->finding)
      fl_method_channel_invoke_method (bar->channel, "dismiss", NULL, NULL, NULL, NULL);
    disconnect_page (bar);
    gtk_widget_show (GTK_WIDGET (bar->view));
    if (page) {
      bar->page = g_object_ref (page);
      g_signal_connect (webkit_web_view_get_find_controller (page), "found-text", G_CALLBACK (matches), bar);
      g_signal_connect (webkit_web_view_get_find_controller (page), "failed-to-find-text", G_CALLBACK (no_matches), bar);
      g_signal_connect_swapped (page, "notify::security-level", G_CALLBACK (send_state), bar);
      g_signal_connect_swapped (page, "notify::zoom-level", G_CALLBACK (send_state), bar);
      g_signal_connect_swapped (page, "notify::is-muted", G_CALLBACK (send_state), bar);
      g_signal_connect_swapped (page, "notify::reader-mode", G_CALLBACK (send_state), bar);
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

static gboolean
back_key (GtkWidget *window, GdkEventKey *event, Toolbar *bar)
{
  if ((event->keyval == GDK_KEY_Back || event->keyval == GDK_KEY_Escape) &&
      bar->ready && (bar->expanded || bar->finding || gtk_widget_is_focus (GTK_WIDGET (bar->view)))) {
    fl_method_channel_invoke_method (bar->channel, "dismiss", NULL, NULL, NULL, NULL);
    return TRUE;
  }
  return FALSE;
}

static void
method_call (FlMethodChannel *channel, FlMethodCall *call, gpointer user_data)
{
  Toolbar *bar = user_data;
  const char *name = fl_method_call_get_name (call);
  WebKitWebView *page = bar->page;
  FlValue *arg = fl_method_call_get_args (call);
  GActionGroup *app = G_ACTION_GROUP (ephy_shell_get_default ());
  g_autoptr (FlValue) result = NULL;

  if (strcmp (name, "ready") == 0) {
    bar->ready = TRUE;
    result = browser_state (bar);
  } else if (g_str_equal (name, "panel") && fl_value_get_type (arg) == FL_VALUE_TYPE_BOOL) {
    set_panel (bar, fl_value_get_bool (arg));
    result = browser_state (bar);
  } else if (g_str_equal (name, "canUndo")) {
    result = fl_value_new_bool (g_action_group_has_action (app, "reopen-closed-tab") &&
                                g_action_group_get_action_enabled (app, "reopen-closed-tab"));
  } else if (g_str_equal (name, "undo") || g_str_equal (name, "incognito") || g_str_equal (name, "advanced")) {
    const char *action = g_str_equal (name, "undo") ? "reopen-closed-tab" :
                         g_str_equal (name, "advanced") ? "preferences" : "new-incognito";
    if (g_action_group_has_action (app, action))
      g_action_group_activate_action (app, action, NULL);
  } else if (g_str_equal (name, "home") && page) {
    ephy_web_view_load_homepage (EPHY_WEB_VIEW (page));
  } else if (g_str_equal (name, "copy") && fl_value_get_type (arg) == FL_VALUE_TYPE_STRING) {
    gtk_clipboard_set_text (gtk_clipboard_get (GDK_SELECTION_CLIPBOARD), fl_value_get_string (arg), -1);
  } else if (g_str_equal (name, "mute") && page) {
    webkit_web_view_set_is_muted (page, !webkit_web_view_get_is_muted (page));
  } else if (g_str_equal (name, "reader") && page) {
    EphyWebView *view = EPHY_WEB_VIEW (page);
    if (ephy_web_view_is_reader_mode_available (view) || ephy_web_view_get_reader_mode_state (view))
      ephy_web_view_toggle_reader_mode (view, !ephy_web_view_get_reader_mode_state (view));
  } else if (g_str_equal (name, "zoom") && page && fl_value_get_type (arg) == FL_VALUE_TYPE_INT) {
    webkit_web_view_set_zoom_level (page, CLAMP (fl_value_get_int (arg), 30, 300) / 100.0);
  } else if (g_str_equal (name, "find") && page && fl_value_get_type (arg) == FL_VALUE_TYPE_STRING) {
    const char *query = fl_value_get_string (arg);
    end_find (bar);
    bar->finding = TRUE;
    if (*query)
      webkit_find_controller_search (webkit_web_view_get_find_controller (page), query,
                                     WEBKIT_FIND_OPTIONS_CASE_INSENSITIVE | WEBKIT_FIND_OPTIONS_WRAP_AROUND, 1000);
  } else if (g_str_equal (name, "findNext") && page && bar->finding) {
    webkit_find_controller_search_next (webkit_web_view_get_find_controller (page));
  } else if (g_str_equal (name, "findPrev") && page && bar->finding) {
    webkit_find_controller_search_previous (webkit_web_view_get_find_controller (page));
  } else if (g_str_equal (name, "endFind")) {
    end_find (bar);
  } else if (g_str_equal (name, "focusPage")) {
    if (page)
      gtk_widget_grab_focus (GTK_WIDGET (page));
  } else if (strcmp (name, "editAddress") == 0) {
    gtk_widget_grab_focus (GTK_WIDGET (bar->view));
  } else if (strcmp (name, "newTab") == 0) {
    GActionGroup *group = gtk_widget_get_action_group (GTK_WIDGET (bar->window), "win");
    ephy_window_close_pages_view (bar->window);
    g_action_group_activate_action (group, "new-tab", NULL);
    pen_toolbar_focus_address (GTK_WIDGET (bar->view));
  } else if (g_str_equal (name, "tabs")) {
    result = fl_value_new_list ();
    for (int i = 0; i < ephy_tab_view_get_n_pages (bar->tabs); i++) {
      EphyEmbed *embed = EPHY_EMBED (ephy_tab_view_get_nth_page (bar->tabs, i));
      WebKitWebView *tab = WEBKIT_WEB_VIEW (ephy_embed_get_web_view (embed));
      const char *title = webkit_web_view_get_title (tab);
      const char *uri = webkit_web_view_get_uri (tab);
      FlValue *item = fl_value_new_map ();
      fl_value_set_string_take (item, "id", fl_value_new_int (webkit_web_view_get_page_id (tab)));
      fl_value_set_string_take (item, "selected", fl_value_new_bool (tab == page));
      fl_value_set_string_take (item, "title", fl_value_new_string (title ? title : ""));
      fl_value_set_string_take (item, "uri", fl_value_new_string (uri ? uri : ""));
      fl_value_append_take (result, item);
    }
  } else if ((g_str_equal (name, "selectTab") || g_str_equal (name, "closeTab")) &&
             fl_value_get_type (arg) == FL_VALUE_TYPE_INT) {
    for (int i = 0; i < ephy_tab_view_get_n_pages (bar->tabs); i++) {
      GtkWidget *embed = ephy_tab_view_get_nth_page (bar->tabs, i);
      WebKitWebView *tab = WEBKIT_WEB_VIEW (ephy_embed_get_web_view (EPHY_EMBED (embed)));
      if (webkit_web_view_get_page_id (tab) == (guint64)fl_value_get_int (arg)) {
        if (g_str_equal (name, "closeTab"))
          ephy_tab_view_close (bar->tabs, embed);
        else
          ephy_tab_view_select_nth_page (bar->tabs, i);
        break;
      }
    }
  } else if (strcmp (name, "navigate") == 0) {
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
    pen_library_call (call, page);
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
  g_signal_handlers_disconnect_by_data (bar->downloads, bar);
  g_clear_object (&bar->downloads);
  g_clear_object (&bar->tabs);
  disconnect_page (bar);
  fl_method_channel_set_method_call_handler (bar->channel, NULL, NULL, NULL);
  g_clear_object (&bar->channel);
  g_object_set_data (G_OBJECT (widget), "pen-toolbar", NULL);
  g_free (bar);
}

GtkWidget *
pen_toolbar_new (EphyWindow *window, GtkWidget *deck)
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
  bar->deck = deck;
  bar->downloads = g_object_ref (ephy_embed_shell_get_downloads_manager (ephy_embed_shell_get_default ()));
  g_signal_connect_swapped (bar->downloads, "download-added", G_CALLBACK (send_state), bar);
  g_signal_connect_swapped (bar->downloads, "download-completed", G_CALLBACK (send_state), bar);
  g_signal_connect_swapped (bar->downloads, "download-removed", G_CALLBACK (send_state), bar);
  g_signal_connect (window, "key-press-event", G_CALLBACK (back_key), bar);
  bar->tabs = g_object_ref (tabs);
  bar->view = fl_view_new (project);
  /* FlView expands by default even with expand=FALSE in gtk_box_pack_start.
   * Without this, GTK reserves half the window around the collapsed bar. */
  gtk_widget_set_vexpand (GTK_WIDGET (bar->view), FALSE);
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
