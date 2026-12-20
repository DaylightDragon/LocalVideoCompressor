#include "global_shortcuts_portal.h"

#include <gio/gio.h>

namespace {

constexpr char kPortalDest[] = "org.freedesktop.portal.Desktop";
constexpr char kPortalPath[] = "/org/freedesktop/portal/desktop";
constexpr char kGlobalShortcutsIface[] =
    "org.freedesktop.portal.GlobalShortcuts";
constexpr char kRequestIface[] = "org.freedesktop.portal.Request";
constexpr char kSessionIface[] = "org.freedesktop.portal.Session";
constexpr char kChannelName[] = "dev.videocompressor.app/hotkey";

struct PortalState;

struct RegisterOp {
  PortalState* state = nullptr;
  FlMethodCall* call = nullptr;
  gchar* trigger = nullptr;
  gchar* description = nullptr;
  gchar* shortcut_id = nullptr;
  gchar* predicted_session_path = nullptr;
  gulong request_sub = 0;
  gboolean finished = FALSE;
  gint refs = 1;
};

struct PortalState {
  FlMethodChannel* channel = nullptr;
  GDBusConnection* bus = nullptr;
  gchar* session_handle = nullptr;
  gulong activated_sub = 0;
  guint token_counter = 0;
  RegisterOp* pending = nullptr;
};

void op_ref(RegisterOp* op) { op->refs++; }

void op_unref(RegisterOp* op) {
  if (--op->refs == 0) {
    g_free(op->trigger);
    g_free(op->description);
    g_free(op->shortcut_id);
    g_free(op->predicted_session_path);
    g_free(op);
  }
}

// Removing a GDBus signal subscription from inside its own callback can crash
// GLib while it is still iterating the subscription list, so defer removal to
// the next main-loop iteration.
struct DeferredUnsubscribe {
  GDBusConnection* bus;
  gulong id;
};

gboolean deferred_unsubscribe_cb(gpointer data) {
  DeferredUnsubscribe* pending = static_cast<DeferredUnsubscribe*>(data);
  g_dbus_connection_signal_unsubscribe(pending->bus, pending->id);
  g_object_unref(pending->bus);
  g_free(pending);
  return G_SOURCE_REMOVE;
}

void unsubscribe_later(GDBusConnection* bus, gulong id) {
  if (bus == nullptr || id == 0) return;
  DeferredUnsubscribe* pending = g_new0(DeferredUnsubscribe, 1);
  pending->bus = G_DBUS_CONNECTION(g_object_ref(bus));
  pending->id = id;
  g_idle_add(deferred_unsubscribe_cb, pending);
}

void respond_status(FlMethodCall* call,
                    const gchar* status,
                    const gchar* message = nullptr,
                    const gchar* trigger_description = nullptr) {
  if (call == nullptr) return;
  g_autoptr(FlValue) map = fl_value_new_map();
  fl_value_set_string_take(map, "status", fl_value_new_string(status));
  if (message != nullptr) {
    fl_value_set_string_take(map, "message", fl_value_new_string(message));
  }
  if (trigger_description != nullptr) {
    fl_value_set_string_take(map, "triggerDescription",
                             fl_value_new_string(trigger_description));
  }
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_success_response_new(map));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) {
    g_warning("GlobalShortcuts: failed to respond: %s", error->message);
  }
}

void close_session(PortalState* state) {
  if (state->activated_sub != 0) {
    unsubscribe_later(state->bus, state->activated_sub);
    state->activated_sub = 0;
  }
  if (state->session_handle != nullptr) {
    if (state->bus != nullptr) {
      g_dbus_connection_call(state->bus, kPortalDest, state->session_handle,
                             kSessionIface, "Close", nullptr, nullptr,
                             G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr,
                             nullptr);
    }
    g_clear_pointer(&state->session_handle, g_free);
  }
}

gchar* next_token(PortalState* state) {
  state->token_counter++;
  return g_strdup_printf("vc%u", state->token_counter);
}

// Portal request object paths are deterministic when handle_token is passed:
// /org/freedesktop/portal/desktop/request/<sender>/<token> where <sender> is
// the unique bus name without the leading ':' and with '.' replaced by '_'.
gchar* request_path_for_token(PortalState* state, const gchar* token) {
  const gchar* unique = g_dbus_connection_get_unique_name(state->bus);
  gchar* sender = g_strdup(unique != nullptr ? unique + 1 : "0");
  for (gchar* p = sender; *p != '\0'; p++) {
    if (*p == '.') *p = '_';
  }
  gchar* path = g_strdup_printf(
      "/org/freedesktop/portal/desktop/request/%s/%s", sender, token);
  g_free(sender);
  return path;
}

gchar* session_path_for_token(PortalState* state, const gchar* token) {
  const gchar* unique = g_dbus_connection_get_unique_name(state->bus);
  gchar* sender = g_strdup(unique != nullptr ? unique + 1 : "0");
  for (gchar* p = sender; *p != '\0'; p++) {
    if (*p == '.') *p = '_';
  }
  gchar* path = g_strdup_printf(
      "/org/freedesktop/portal/desktop/session/%s/%s", sender, token);
  g_free(sender);
  return path;
}

const gchar* portal_error_status(const GError* error) {
  if (error != nullptr && error->domain == G_DBUS_ERROR) {
    switch (error->code) {
      case G_DBUS_ERROR_UNKNOWN_METHOD:
      case G_DBUS_ERROR_UNKNOWN_INTERFACE:
      case G_DBUS_ERROR_SERVICE_UNKNOWN:
      case G_DBUS_ERROR_NAME_HAS_NO_OWNER:
        return "unavailable";
      default:
        break;
    }
  }
  if (error != nullptr && error->domain == G_IO_ERROR &&
      error->code == G_IO_ERROR_CLOSED) {
    return "unavailable";
  }
  return "failed";
}

void finish_op(RegisterOp* op,
               const gchar* status,
               const gchar* message,
               const gchar* trigger_description,
               gboolean close) {
  if (op->finished) return;
  op->finished = TRUE;
  PortalState* state = op->state;
  if (state->pending == op) state->pending = nullptr;
  if (op->request_sub != 0) {
    unsubscribe_later(state->bus, op->request_sub);
    op->request_sub = 0;
  }
  if (close) close_session(state);
  respond_status(op->call, status, message, trigger_description);
  g_clear_object(&op->call);
  op_unref(op);
}

void on_activated(GDBusConnection*,
                  const gchar*,
                  const gchar*,
                  const gchar*,
                  const gchar*,
                  GVariant* parameters,
                  gpointer user_data) {
  PortalState* state = static_cast<PortalState*>(user_data);
  const gchar* session = nullptr;
  const gchar* id = nullptr;
  guint64 timestamp = 0;
  GVariant* options = nullptr;
  g_variant_get(parameters, "(&o&st@a{sv})", &session, &id, &timestamp,
                &options);
  g_variant_unref(options);
  if (state->session_handle == nullptr || id == nullptr ||
      g_strcmp0(session, state->session_handle) != 0) {
    return;
  }
  if (!g_str_has_prefix(id, "toggle_")) return;
  if (state->channel == nullptr) return;
  g_autoptr(FlValue) args = fl_value_new_null();
  fl_method_channel_invoke_method(state->channel, "activated", args, nullptr,
                                  nullptr, nullptr);
}

void on_bind_response(GDBusConnection*,
                      const gchar*,
                      const gchar*,
                      const gchar*,
                      const gchar*,
                      GVariant* parameters,
                      gpointer user_data) {
  RegisterOp* op = static_cast<RegisterOp*>(user_data);
  if (op->finished) return;

  PortalState* state = op->state;
  if (op->request_sub != 0) {
    unsubscribe_later(state->bus, op->request_sub);
    op->request_sub = 0;
  }

  guint32 response = 2;
  GVariant* results = nullptr;
  g_variant_get(parameters, "(u@a{sv})", &response, &results);
  if (response != 0) {
    g_variant_unref(results);
    finish_op(op, response == 1 ? "cancelled" : "failed",
              response == 1 ? "cancelled by user" : "portal request failed",
              nullptr, TRUE);
    return;
  }

  gchar* trigger_description = nullptr;
  GVariant* shortcuts =
      g_variant_lookup_value(results, "shortcuts",
                             G_VARIANT_TYPE("a(sa{sv})"));
  if (shortcuts != nullptr) {
    GVariantIter iter;
    g_variant_iter_init(&iter, shortcuts);
    const gchar* shortcut_id = nullptr;
    GVariant* props = nullptr;
    while (g_variant_iter_next(&iter, "(&s@a{sv})", &shortcut_id, &props)) {
      if (g_strcmp0(shortcut_id, op->shortcut_id) == 0) {
        gchar* description = nullptr;
        if (g_variant_lookup(props, "trigger_description", "s",
                             &description) &&
            description != nullptr) {
          trigger_description = g_strdup(description);
        }
        g_free(description);
      }
      g_variant_unref(props);
    }
    g_variant_unref(shortcuts);
  }
  g_variant_unref(results);

  finish_op(op, "ok", nullptr, trigger_description, FALSE);
  g_free(trigger_description);
}

void on_bind_call(GObject* source,
                  GAsyncResult* result,
                  gpointer user_data) {
  RegisterOp* op = static_cast<RegisterOp*>(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (!op->finished) {
    if (error != nullptr) {
      finish_op(op, portal_error_status(error), error->message, nullptr, TRUE);
    }
    // Otherwise wait for the Request.Response signal.
  }
  op_unref(op);
}

void on_create_response(GDBusConnection*,
                        const gchar*,
                        const gchar*,
                        const gchar*,
                        const gchar*,
                        GVariant* parameters,
                        gpointer user_data) {
  RegisterOp* op = static_cast<RegisterOp*>(user_data);
  if (op->finished) return;

  PortalState* state = op->state;
  if (op->request_sub != 0) {
    unsubscribe_later(state->bus, op->request_sub);
    op->request_sub = 0;
  }

  guint32 response = 2;
  GVariant* results = nullptr;
  g_variant_get(parameters, "(u@a{sv})", &response, &results);
  if (response != 0) {
    g_variant_unref(results);
    finish_op(op, response == 1 ? "cancelled" : "failed",
              response == 1 ? "cancelled by user" : "portal request failed",
              nullptr, TRUE);
    return;
  }

  gchar* session = nullptr;
  if (!g_variant_lookup(results, "session_handle", "o", &session) ||
      session == nullptr) {
    session = g_strdup(op->predicted_session_path);
  }
  g_variant_unref(results);
  if (session == nullptr || *session == '\0') {
    g_free(session);
    finish_op(op, "failed", "portal returned no session", nullptr, TRUE);
    return;
  }

  if (state->activated_sub != 0) {
    unsubscribe_later(state->bus, state->activated_sub);
    state->activated_sub = 0;
  }
  state->session_handle = g_strdup(session);
  g_free(session);
  state->activated_sub = g_dbus_connection_signal_subscribe(
      state->bus, kPortalDest, kGlobalShortcutsIface, "Activated", kPortalPath,
      state->session_handle, G_DBUS_SIGNAL_FLAGS_NONE, on_activated, state,
      nullptr);

  gchar* token = next_token(state);
  gchar* path = request_path_for_token(state, token);

  GVariantBuilder shortcuts;
  g_variant_builder_init(&shortcuts, G_VARIANT_TYPE("a(sa{sv})"));
  GVariantBuilder shortcut_props;
  g_variant_builder_init(&shortcut_props, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&shortcut_props, "{sv}", "description",
                        g_variant_new_string(op->description != nullptr
                                                 ? op->description
                                                 : "VideoCompressor"));
  if (op->trigger != nullptr && *op->trigger != '\0') {
    g_variant_builder_add(&shortcut_props, "{sv}", "preferred_trigger",
                          g_variant_new_string(op->trigger));
  }
  g_variant_builder_add(&shortcuts, "(sa{sv})", op->shortcut_id,
                        &shortcut_props);

  GVariantBuilder options;
  g_variant_builder_init(&options, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&options, "{sv}", "handle_token",
                        g_variant_new_string(token));

  op->request_sub = g_dbus_connection_signal_subscribe(
      state->bus, kPortalDest, kRequestIface, "Response", path, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, on_bind_response, op, nullptr);

  op_ref(op);
  g_dbus_connection_call(
      state->bus, kPortalDest, kPortalPath, kGlobalShortcutsIface,
      "BindShortcuts",
      g_variant_new("(oa(sa{sv})sa{sv})", state->session_handle, &shortcuts, "",
                    &options),
      G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr, on_bind_call,
      op);
  g_free(path);
  g_free(token);
}

void on_create_call(GObject* source,
                    GAsyncResult* result,
                    gpointer user_data) {
  RegisterOp* op = static_cast<RegisterOp*>(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (!op->finished) {
    if (error != nullptr) {
      finish_op(op, portal_error_status(error), error->message, nullptr, TRUE);
    }
    // Otherwise wait for the Request.Response signal.
  }
  op_unref(op);
}

void start_register(PortalState* state,
                    FlMethodCall* call,
                    const gchar* trigger,
                    const gchar* description,
                    gboolean force_prompt) {
  if (state->bus == nullptr) {
    respond_status(call, "unavailable", "D-Bus session bus is unavailable");
    return;
  }
  if (state->pending != nullptr) {
    finish_op(state->pending, "cancelled", "superseded by a new request",
              nullptr, TRUE);
  }
  close_session(state);

  RegisterOp* op = g_new0(RegisterOp, 1);
  op->refs = 1;  // g_new0 does not run C++ default member initializers.
  op->state = state;
  op->call = FL_METHOD_CALL(g_object_ref(call));
  op->trigger = g_strdup(trigger != nullptr ? trigger : "");
  op->description = g_strdup(description);
  // KDE remembers a shortcut by component+id and never prompts again for an
  // existing id (a previously denied/failed binding stays "none" forever).
  // Derive the id from the trigger so changing the hotkey is a new binding,
  // and add a nonce when the user explicitly asks to re-assign an existing
  // combination.
  if (force_prompt) {
    op->shortcut_id = g_strdup_printf(
        "toggle_%08x_%u", g_str_hash(op->trigger), ++state->token_counter);
  } else {
    op->shortcut_id = g_strdup_printf("toggle_%08x", g_str_hash(op->trigger));
  }
  state->pending = op;

  gchar* token = next_token(state);
  gchar* session_token =
      g_strdup_printf("videocompressor_%u", state->token_counter);
  gchar* path = request_path_for_token(state, token);
  op->predicted_session_path = session_path_for_token(state, session_token);

  op->request_sub = g_dbus_connection_signal_subscribe(
      state->bus, kPortalDest, kRequestIface, "Response", path, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, on_create_response, op, nullptr);

  GVariantBuilder options;
  g_variant_builder_init(&options, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&options, "{sv}", "handle_token",
                        g_variant_new_string(token));
  g_variant_builder_add(&options, "{sv}", "session_handle_token",
                        g_variant_new_string(session_token));

  op_ref(op);
  g_dbus_connection_call(
      state->bus, kPortalDest, kPortalPath, kGlobalShortcutsIface,
      "CreateSession", g_variant_new("(a{sv})", &options),
      G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr,
      on_create_call, op);

  g_free(path);
  g_free(session_token);
  g_free(token);
}

void method_call_cb(FlMethodChannel*,
                    FlMethodCall* method_call,
                    gpointer user_data) {
  PortalState* state = static_cast<PortalState*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  if (g_strcmp0(method, "register") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* trigger = nullptr;
    const gchar* description = nullptr;
    gboolean force_prompt = FALSE;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* value = fl_value_lookup_string(args, "trigger");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        trigger = fl_value_get_string(value);
      }
      value = fl_value_lookup_string(args, "description");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
        description = fl_value_get_string(value);
      }
      value = fl_value_lookup_string(args, "forcePrompt");
      if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL) {
        force_prompt = fl_value_get_bool(value);
      }
    }
    start_register(state, method_call, trigger, description, force_prompt);
    return;
  }
  if (g_strcmp0(method, "unregister") == 0) {
    if (state->pending != nullptr) {
      finish_op(state->pending, "cancelled", "unregistered", nullptr, FALSE);
    }
    close_session(state);
    g_autoptr(FlValue) result = fl_value_new_null();
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    fl_method_call_respond(method_call, response, nullptr);
    return;
  }
  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

void global_shortcuts_portal_register(FlEngine* engine) {
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  if (messenger == nullptr) return;
  PortalState* state = g_new0(PortalState, 1);
  state->channel = fl_method_channel_new(
      messenger, kChannelName, FL_METHOD_CODEC(fl_standard_method_codec_new()));
  GError* error = nullptr;
  state->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (error != nullptr) {
    g_warning("GlobalShortcuts: cannot connect to session bus: %s",
              error->message);
    g_clear_error(&error);
    state->bus = nullptr;
  }
  if (state->bus != nullptr) {
    // Non-sandboxed apps must identify themselves before using portals;
    // otherwise the portal may reject GlobalShortcuts or show the shortcut
    // under a generic executable name. Use the installed desktop entry when
    // present, otherwise the application id from linux/CMakeLists.txt.
    const gchar* app_ids[] = {"VideoCompressor", "dev.videocompressor.app"};
    g_autofree gchar* last_error = nullptr;
    for (const gchar* app_id : app_ids) {
      GVariantBuilder empty;
      g_variant_builder_init(&empty, G_VARIANT_TYPE_VARDICT);
      g_autoptr(GError) register_error = nullptr;
      g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
          state->bus, kPortalDest, kPortalPath,
          "org.freedesktop.host.portal.Registry", "Register",
          g_variant_new("(sa{sv})", app_id, &empty), nullptr,
          G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, &register_error);
      if (reply != nullptr) {
        g_clear_pointer(&last_error, g_free);
        break;
      }
      // Launching from a desktop/systemd scope already associates the
      // connection with an application ID; that is fine.
      if (register_error != nullptr &&
          strstr(register_error->message, "already associated") != nullptr) {
        g_clear_pointer(&last_error, g_free);
        break;
      }
      g_free(last_error);
      last_error = g_strdup_printf("%s: %s", app_id,
                                   register_error != nullptr
                                       ? register_error->message
                                       : "unknown error");
    }
    if (last_error != nullptr) {
      g_warning("GlobalShortcuts: host portal registration failed (%s)",
                last_error);
    }
  }
  fl_method_channel_set_method_call_handler(state->channel, method_call_cb,
                                            state, nullptr);
}
