#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "renderer_support.h"

struct _MyApplication {
  GtkApplication parent_instance;
  FlMethodChannel* channel;
  FlMethodCall* pending_call;
  bool first_frame;
  bool frame_drawn;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void finish_if_ready(MyApplication* self) {
  if (self->first_frame && self->frame_drawn && self->pending_call != nullptr) {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    fl_method_call_respond(self->pending_call, response, nullptr);
    g_clear_object(&self->pending_call);
    g_print("STASHI_RENDERER_SMOKE_PASSED\n");
    g_application_quit(G_APPLICATION(self));
  }
}

static void first_frame_cb(MyApplication* self) {
  self->first_frame = true;
  finish_if_ready(self);
}

static gboolean draw_cb(GtkWidget*, cairo_t*, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (self->first_frame) {
    self->frame_drawn = true;
    finish_if_ready(self);
  }
  return FALSE;
}

static void method_call_cb(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  const bool passed = g_strcmp0(fl_method_call_get_name(call), "passed") == 0;
  if (passed) {
    self->pending_call = FL_METHOD_CALL(g_object_ref(call));
    finish_if_ready(self);
  } else {
    g_printerr("Unexpected renderer smoke test method\n");
    g_application_quit(G_APPLICATION(self));
  }
}

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  g_signal_connect_after(window, "draw", G_CALLBACK(draw_cb), self);
  gtk_window_set_default_size(window, 400, 400);
  gtk_window_set_title(window, "Stashi renderer regression test");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  configure_linux_renderer(project);
  const char* renderer = g_getenv("FLUTTER_LINUX_RENDERER");
  g_print("STASHI_RENDERER_SELECTED=%s IMPELLER=%d\n",
          g_strcmp0(renderer, "software") == 0 ? "software" : "opengl",
          fl_dart_project_get_enable_impeller(project));
  FlView* view = fl_view_new(project);
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb), self);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "stashi/renderer-smoke", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb, self,
                                          nullptr);
  gtk_widget_show_all(GTK_WIDGET(window));
}

static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->pending_call);
  g_clear_object(&self->channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication*) {}

MyApplication* my_application_new() {
  return MY_APPLICATION(g_object_new(
      my_application_get_type(), "application-id", APPLICATION_ID, "flags",
      G_APPLICATION_NON_UNIQUE, nullptr));
}
