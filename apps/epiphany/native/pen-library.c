/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "config.h"
#include "pen-library.h"
#include "ephy-bookmarks-manager.h"
#include "ephy-downloads-manager.h"
#include "ephy-embed-prefs.h"
#include "ephy-embed-shell.h"
#include "ephy-file-helpers.h"
#include "ephy-history-service.h"
#include "ephy-prefs.h"
#include "ephy-search-engine-manager.h"
#include "ephy-settings.h"
#include "ephy-shell.h"
#include "ephy-snapshot-service.h"
#include "ephy-web-view.h"

static void
put_text (FlValue *map, const char *key, const char *text)
{
  fl_value_set_string_take (map, key, fl_value_new_string (text ? text : ""));
}

static void
put_bool (FlValue *map, const char *key, gboolean value)
{
  fl_value_set_string_take (map, key, fl_value_new_bool (value));
}

static FlValue *
entry (const char *title, const char *uri)
{
  FlValue *item = fl_value_new_map ();
  put_text (item, "title", title && *title ? title : uri);
  put_text (item, "uri", uri);
  return item;
}

static gboolean
is_private (void)
{
  return ephy_embed_shell_get_mode (ephy_embed_shell_get_default ()) == EPHY_EMBED_SHELL_MODE_INCOGNITO;
}

static const char *
web_address (WebKitWebView *page)
{
  const char *uri = page ? webkit_web_view_get_uri (page) : NULL;
  return uri && (g_str_has_prefix (uri, "https://") || g_str_has_prefix (uri, "http://")) ? uri : NULL;
}

static EphyBookmarksManager *
bookmarks (void)
{
  return ephy_shell_get_bookmarks_manager (ephy_shell_get_default ());
}

static EphyDownloadsManager *
downloads (void)
{
  return ephy_embed_shell_get_downloads_manager (ephy_embed_shell_get_default ());
}

void
pen_library_state (FlValue *state, WebKitWebView *page)
{
  const char *uri = web_address (page);
  EphySecurityLevel level = EPHY_SECURITY_LEVEL_TO_BE_DETERMINED;
  if (page)
    ephy_web_view_get_security_level (EPHY_WEB_VIEW (page), &level, NULL, NULL, NULL);
  put_bool (state, "secure", level == EPHY_SECURITY_LEVEL_STRONG_SECURITY);
  put_bool (state, "private", is_private ());
  put_bool (state, "downloading", ephy_downloads_manager_has_active_downloads (downloads ()));
  put_text (state, "webUrl", uri);
  put_bool (state, "muted", page && webkit_web_view_get_is_muted (page));
  put_bool (state, "reader", page && ephy_web_view_get_reader_mode_state (EPHY_WEB_VIEW (page)));
  put_bool (state, "readable", page && ephy_web_view_is_reader_mode_available (EPHY_WEB_VIEW (page)));
  fl_value_set_string_take (state, "zoom", fl_value_new_float (page ? webkit_web_view_get_zoom_level (page) : 1));
}

static FlValue *
list_bookmarks (void)
{
  FlValue *list = fl_value_new_list ();
  GSequence *items = ephy_bookmarks_manager_get_bookmarks (bookmarks ());
  for (GSequenceIter *i = g_sequence_get_begin_iter (items); !g_sequence_iter_is_end (i); i = g_sequence_iter_next (i)) {
    EphyBookmark *b = g_sequence_get (i);
    fl_value_append_take (list, entry (ephy_bookmark_get_title (b), ephy_bookmark_get_url (b)));
  }
  return list;
}

static FlValue *
list_downloads (void)
{
  FlValue *list = fl_value_new_list ();
  for (GList *i = ephy_downloads_manager_get_downloads (downloads ()); i; i = i->next) {
    EphyDownload *d = i->data;
    WebKitDownload *wk = ephy_download_get_webkit_download (d);
    const char *dest = ephy_download_get_destination_uri (d);
    g_autofree char *path = dest ? g_filename_from_uri (dest, NULL, NULL) : NULL;
    g_autofree char *name = path ? g_path_get_basename (path) : NULL;
    FlValue *item = entry (name, path ? path : webkit_uri_request_get_uri (webkit_download_get_request (wk)));
    fl_value_set_string_take (item, "id", fl_value_new_int (ephy_download_get_uid (d)));
    fl_value_set_string_take (item, "progress", fl_value_new_float (webkit_download_get_estimated_progress (wk)));
    fl_value_set_string_take (item, "bytes", fl_value_new_int (webkit_download_get_received_data_length (wk)));
    put_bool (item, "active", ephy_download_is_active (d));
    put_bool (item, "done", ephy_download_succeeded (d));
    fl_value_append_take (list, item);
  }
  return list;
}

/* Async replies own only the call. The tab or window can disappear mid-query. */
static void
history_done (EphyHistoryService *service, gboolean success, gpointer data, gpointer user_data)
{
  g_autoptr (FlMethodCall) call = user_data;
  g_autoptr (FlValue) list = fl_value_new_list ();
  if (!success) {
    fl_method_call_respond_error (call, "history", "History operation failed", NULL, NULL);
    return;
  }
  if (g_str_equal (fl_method_call_get_name (call), "history")) {
    for (GList *i = data; i; i = i->next) {
      EphyHistoryURL *url = i->data;
      FlValue *item = entry (url->title, url->url);
      fl_value_set_string_take (item, "time", fl_value_new_int (url->last_visit_time));
      fl_value_append_take (list, item);
    }
  } else if (g_str_equal (fl_method_call_get_name (call), "clearHistory")) {
    ephy_snapshot_service_delete_all_snapshots (ephy_snapshot_service_get_default ());
  } else {
    ephy_snapshot_service_delete_snapshot_for_url (ephy_snapshot_service_get_default (),
                                                   fl_value_get_string (fl_method_call_get_args (call)));
  }
  fl_method_call_respond_success (call, list, NULL);
}

static void
data_done (GObject *source, GAsyncResult *result, gpointer user_data)
{
  g_autoptr (FlMethodCall) call = user_data;
  g_autoptr (GError) error = NULL;
  if (webkit_website_data_manager_clear_finish (WEBKIT_WEBSITE_DATA_MANAGER (source), result, &error))
    fl_method_call_respond_success (call, NULL, NULL);
  else
    fl_method_call_respond_error (call, "clear", error->message, NULL, NULL);
}

static const char *web_flags[] = {
  EPHY_PREFS_WEB_ENABLE_POPUPS, EPHY_PREFS_WEB_ENABLE_ITP, EPHY_PREFS_WEB_ENABLE_ADBLOCK,
  EPHY_PREFS_WEB_SWITCH_TO_NEW_TAB, NULL
};

/* A mobile WebKit UA is opt-in. Do not overwrite a custom GNOME Web UA. */
static const char mobile_agent[] =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 "
  "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1";

static FlValue *
preferences (WebKitWebView *page)
{
  FlValue *map = fl_value_new_map ();
  FlValue *names = fl_value_new_list ();
  EphySearchEngineManager *manager = ephy_embed_shell_get_search_engine_manager (ephy_embed_shell_get_default ());
  g_autofree char *home = g_settings_get_string (EPHY_SETTINGS_MAIN, EPHY_PREFS_HOMEPAGE_URL);
  g_autofree char *agent = g_settings_get_string (EPHY_SETTINGS_WEB, EPHY_PREFS_WEB_USER_AGENT);
  put_bool (map, "restore", g_settings_get_enum (EPHY_SETTINGS_MAIN, EPHY_PREFS_RESTORE_SESSION_POLICY) ==
                            EPHY_PREFS_RESTORE_SESSION_POLICY_ALWAYS);
  if (!*agent || g_str_equal (agent, mobile_agent))
    put_bool (map, "mobile", *agent != 0);
  const char *uri = web_address (page);
  put_bool (map, "saved", uri && !is_private () && ephy_bookmarks_manager_get_bookmark_by_url (bookmarks (), uri));
  put_text (map, "home", home);
  for (guint i = 0; web_flags[i]; i++)
    put_bool (map, web_flags[i], g_settings_get_boolean (EPHY_SETTINGS_WEB, web_flags[i]));
  put_text (map, "engine", ephy_search_engine_get_name (ephy_search_engine_manager_get_default_engine (manager)));
  for (guint i = 0; i < g_list_model_get_n_items (G_LIST_MODEL (manager)); i++) {
    g_autoptr (EphySearchEngine) engine = g_list_model_get_item (G_LIST_MODEL (manager), i);
    fl_value_append_take (names, fl_value_new_string (ephy_search_engine_get_name (engine)));
  }
  if (!ephy_search_engine_manager_find_engine_by_name (manager, "百度"))
    fl_value_append_take (names, fl_value_new_string ("百度"));
  fl_value_set_string_take (map, "engines", names);
  return map;
}

void
pen_library_call (FlMethodCall *call, WebKitWebView *page)
{
  const char *name = fl_method_call_get_name (call);
  FlValue *arg = fl_method_call_get_args (call);
  const char *text = fl_value_get_type (arg) == FL_VALUE_TYPE_STRING ? fl_value_get_string (arg) : NULL;
  EphyEmbedShell *shell = ephy_embed_shell_get_default ();
  const char *uri = web_address (page);
  g_autoptr (FlValue) result = NULL;

  if (g_str_equal (name, "preferences")) {
    result = preferences (page);
  } else if (g_str_equal (name, "downloads")) {
    result = list_downloads ();
  } else if (g_str_equal (name, "cancelDownload") && fl_value_get_type (arg) == FL_VALUE_TYPE_INT) {
    EphyDownload *d = ephy_downloads_manager_find_download_by_id (downloads (), fl_value_get_int (arg));
    if (d && ephy_download_is_active (d))
      ephy_download_cancel (d);
  } else if (is_private ()) {
    goto invalid;
  } else if (g_str_equal (name, "bookmarks")) {
    result = list_bookmarks ();
  } else if (g_str_equal (name, "addBookmark") && uri && g_strcmp0 (text, uri) == 0) {
    if (!ephy_bookmarks_manager_get_bookmark_by_url (bookmarks (), uri)) {
      g_autofree char *id = ephy_bookmark_generate_random_id ();
      const char *title = webkit_web_view_get_title (page);
      g_autoptr (EphyBookmark) b = ephy_bookmark_new (uri, title ? title : uri, g_sequence_new (g_free), id);
      ephy_bookmarks_manager_add_bookmark (bookmarks (), b);
    }
  } else if (g_str_equal (name, "removeBookmark") && text) {
    EphyBookmark *b = ephy_bookmarks_manager_get_bookmark_by_url (bookmarks (), text);
    if (b)
      ephy_bookmarks_manager_remove_bookmark (bookmarks (), b);
  } else if (g_str_equal (name, "history") && text) {
    GList *query = *text ? g_list_append (NULL, g_strdup (text)) : NULL;
    ephy_history_service_find_urls (ephy_embed_shell_get_global_history_service (shell), -1, -1, 300, 0, query,
                                    EPHY_HISTORY_SORT_MOST_RECENTLY_VISITED, NULL, history_done, g_object_ref (call));
    return;
  } else if (g_str_equal (name, "deleteHistory") && text) {
    EphyHistoryURL *url = ephy_history_url_new (text, "", 0, 0, 0);
    GList *urls = g_list_append (NULL, url);
    ephy_history_service_delete_urls (ephy_embed_shell_get_global_history_service (shell), urls, NULL,
                                      history_done, g_object_ref (call));
    ephy_history_url_list_free (urls);
    return;
  } else if (g_str_equal (name, "clearHistory")) {
    ephy_history_service_clear (ephy_embed_shell_get_global_history_service (shell), NULL, history_done, g_object_ref (call));
    return;
  } else if (g_str_equal (name, "clearCache") || g_str_equal (name, "clearCookies")) {
    WebKitWebsiteDataManager *manager = webkit_web_context_get_website_data_manager (ephy_embed_shell_get_web_context (shell));
    WebKitWebsiteDataTypes types = g_str_equal (name, "clearCache")
      ? WEBKIT_WEBSITE_DATA_MEMORY_CACHE | WEBKIT_WEBSITE_DATA_DISK_CACHE : WEBKIT_WEBSITE_DATA_COOKIES;
    webkit_website_data_manager_clear (manager, types, 0, NULL, data_done, g_object_ref (call));
    return;
  } else if (g_str_equal (name, "engine") && text) {
    EphySearchEngineManager *manager = ephy_embed_shell_get_search_engine_manager (shell);
    EphySearchEngine *engine = ephy_search_engine_manager_find_engine_by_name (manager, text);
    if (!engine && g_str_equal (text, "百度")) {
      g_autoptr (EphySearchEngine) baidu = g_object_new (EPHY_TYPE_SEARCH_ENGINE, "name", text,
                                                         "url", "https://www.baidu.com/s?wd=%s", "bang", "", NULL);
      ephy_search_engine_manager_add_engine (manager, baidu);
      engine = baidu;
    }
    if (!engine)
      goto invalid;
    ephy_search_engine_manager_set_default_engine (manager, engine);
    ephy_search_engine_manager_save_to_settings (manager);
  } else if (g_str_equal (name, "setHome") && text && (!*text || g_strcmp0 (text, uri) == 0)) {
    if (!g_settings_set_string (EPHY_SETTINGS_MAIN, EPHY_PREFS_HOMEPAGE_URL, text))
      goto invalid;
  } else if (g_str_equal (name, "restore") && fl_value_get_type (arg) == FL_VALUE_TYPE_BOOL) {
    if (!g_settings_set_enum (EPHY_SETTINGS_MAIN, EPHY_PREFS_RESTORE_SESSION_POLICY,
                              fl_value_get_bool (arg) ? EPHY_PREFS_RESTORE_SESSION_POLICY_ALWAYS :
                                                        EPHY_PREFS_RESTORE_SESSION_POLICY_CRASHED))
      goto invalid;
  } else if (g_str_equal (name, "mobile") && fl_value_get_type (arg) == FL_VALUE_TYPE_BOOL) {
    g_autofree char *old = g_settings_get_string (EPHY_SETTINGS_WEB, EPHY_PREFS_WEB_USER_AGENT);
    const char *next = fl_value_get_bool (arg) ? mobile_agent : "";
    if ((*old && !g_str_equal (old, mobile_agent)) ||
        !g_settings_set_string (EPHY_SETTINGS_WEB, EPHY_PREFS_WEB_USER_AGENT, next))
      goto invalid;
    /* Epiphany 43 caches ephy_user_agent_get() for the process lifetime. */
    webkit_settings_set_user_agent (ephy_embed_prefs_get_settings (), *next ? next : NULL);
  } else if (fl_value_get_type (arg) == FL_VALUE_TYPE_BOOL && g_strv_contains (web_flags, name)) {
    if (!g_settings_set_boolean (EPHY_SETTINGS_WEB, name, fl_value_get_bool (arg)))
      goto invalid;
  } else {
    goto invalid;
  }
  fl_method_call_respond_success (call, result, NULL);
  return;
invalid:
  fl_method_call_respond_error (call, "unavailable", "Action unavailable", NULL, NULL);
}
