#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* lifecycle_channel;
  gboolean closing;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void close_window_now(MyApplication* self) {
  if (self->window == nullptr) return;
  GtkWindow* window = self->window;
  self->window = nullptr;
  gtk_widget_destroy(GTK_WIDGET(window));
}

static void on_closing_reply(GObject* source, GAsyncResult* result,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_autoptr(GError) error = nullptr;
  FlMethodResponse* response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(source), result, &error);
  if (response != nullptr) g_object_unref(response);
  if (error != nullptr) {
    g_warning("Gagal memberi tahu Dart saat menutup aplikasi: %s",
              error->message);
  }
  close_window_now(self);
}

static gboolean on_closing_timeout(gpointer user_data) {
  close_window_now(MY_APPLICATION(user_data));
  return G_SOURCE_REMOVE;
}

// Tahan penutupan window sebentar agar Dart bisa mengirim pemberitahuan
// putus ke peer (dan melepas sesi) sebelum proses benar-benar berhenti.
static gboolean on_window_delete(GtkWidget* widget, GdkEvent* event,
                                 gpointer user_data) {
  (void)widget;
  (void)event;
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->closing) return TRUE;
  self->closing = TRUE;
  if (self->lifecycle_channel != nullptr) {
    fl_method_channel_invoke_method(self->lifecycle_channel, "closing", nullptr,
                                    nullptr, on_closing_reply, self);
    g_timeout_add(3500, on_closing_timeout, self);
  } else {
    close_window_now(self);
  }
  return TRUE;
}

static void on_window_destroy(GtkWidget* widget, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->window == GTK_WINDOW(widget)) {
    self->window = nullptr;
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  gtk_window_set_title(window, "Drople");
  gtk_window_set_resizable(window, TRUE);
  gtk_window_set_decorated(window, TRUE);
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);

  // Client-side title bar so minimize/maximize stay visible on every
  // Linux desktop environment (including tiling/Wayland sessions).
  GtkWidget* header_bar = gtk_header_bar_new();
  gtk_header_bar_set_show_close_button(GTK_HEADER_BAR(header_bar), TRUE);
  gtk_header_bar_set_decoration_layout(GTK_HEADER_BAR(header_bar),
                                       ":minimize,maximize,close");
  gtk_header_bar_set_title(GTK_HEADER_BAR(header_bar), "Drople");
  gtk_widget_show(header_bar);
  gtk_window_set_titlebar(window, header_bar);

  // Match the in-app dark surface (AppColors.background / onSurface).
  GtkCssProvider* css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(
      css,
      "headerbar {"
      "  background: #0A0E1A;"
      "  background-image: none;"
      "  color: #E0E8F0;"
      "  border: none;"
      "  box-shadow: none;"
      "}"
      "headerbar:backdrop { background: #0A0E1A; }"
      "headerbar .title { color: #E0E8F0; font-weight: 600; }"
      "headerbar button {"
      "  background: transparent;"
      "  background-image: none;"
      "  border: none;"
      "  box-shadow: none;"
      "  color: #E0E8F0;"
      "}"
      "headerbar button:hover { background: #1A2438; }"
      "headerbar button:active { background: #202C42; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      gdk_screen_get_default(), GTK_STYLE_PROVIDER(css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(css);

  gtk_window_set_default_size(window, 1280, 720);

  self->window = window;
  self->closing = FALSE;
  g_signal_connect(window, "delete-event", G_CALLBACK(on_window_delete), self);
  g_signal_connect(window, "destroy", G_CALLBACK(on_window_destroy), self);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  self->lifecycle_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "com.drople.drople/lifecycle",
      FL_METHOD_CODEC(fl_standard_method_codec_new()));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
