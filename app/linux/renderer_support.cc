#include "renderer_support.h"

#include <epoxy/egl.h>
#include <epoxy/gl.h>
#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

namespace {

// EGL displays can be shared with GTK. Destroy only our temporary context;
// eglTerminate() would invalidate other users of the display.
class ProbeContext {
 public:
  explicit ProbeContext(EGLDisplay display)
      : display_(display),
        previous_display_(eglGetCurrentDisplay()),
        previous_context_(eglGetCurrentContext()),
        previous_draw_(eglGetCurrentSurface(EGL_DRAW)),
        previous_read_(eglGetCurrentSurface(EGL_READ)) {}

  ~ProbeContext() {
    if (current_) {
      eglMakeCurrent(previous_display_ == EGL_NO_DISPLAY ? display_
                                                       : previous_display_,
                     previous_draw_, previous_read_, previous_context_);
    }
    if (context_ != EGL_NO_CONTEXT) {
      eglDestroyContext(display_, context_);
    }
  }

  bool MakeCurrent(EGLConfig config) {
    const EGLint attributes[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
    // Do not change the bound EGL API: Flutter inherits it as well.
    context_ = eglCreateContext(display_, config, EGL_NO_CONTEXT, attributes);
    if (context_ == EGL_NO_CONTEXT) {
      return false;
    }
    current_ = eglMakeCurrent(display_, EGL_NO_SURFACE, EGL_NO_SURFACE,
                             context_) == EGL_TRUE;
    return current_;
  }

 private:
  EGLDisplay display_;
  EGLDisplay previous_display_;
  EGLContext previous_context_;
  EGLSurface previous_draw_;
  EGLSurface previous_read_;
  EGLContext context_ = EGL_NO_CONTEXT;
  bool current_ = false;
};

EGLDisplay get_flutter_egl_display() {
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr || !epoxy_has_egl() ||
      !epoxy_has_egl_extension(EGL_NO_DISPLAY, "EGL_EXT_platform_base")) {
    return EGL_NO_DISPLAY;
  }
#ifdef GDK_WINDOWING_WAYLAND
  if (GDK_IS_WAYLAND_DISPLAY(display)) {
    return eglGetPlatformDisplayEXT(
        EGL_PLATFORM_WAYLAND_EXT, gdk_wayland_display_get_wl_display(display),
        nullptr);
  }
#endif
#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_DISPLAY(display)) {
    return eglGetPlatformDisplayEXT(
        EGL_PLATFORM_X11_EXT, gdk_x11_display_get_xdisplay(display), nullptr);
  }
#endif
  return EGL_NO_DISPLAY;
}

}  // namespace

bool linux_supports_opengl_renderer() {
  // Match fl_opengl_manager.cc rather than probing a separate GDK GL context.
  const EGLDisplay display = get_flutter_egl_display();
  if (display == EGL_NO_DISPLAY ||
      eglInitialize(display, nullptr, nullptr) != EGL_TRUE) {
    return false;
  }
  const EGLint attributes[] = {
      EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
      EGL_DEPTH_SIZE, 8, EGL_STENCIL_SIZE, 8, EGL_NONE};
  EGLConfig config;
  EGLint count = 0;
  if (eglChooseConfig(display, attributes, &config, 1, &count) != EGL_TRUE ||
      count == 0) {
    return false;
  }
  ProbeContext context(display);
  if (!context.MakeCurrent(config)) {
    return false;
  }

  const LinuxGlCapabilities capabilities = {
      epoxy_gl_version(),
      epoxy_has_gl_extension("GL_ARB_framebuffer_object") ||
          epoxy_has_gl_extension("GL_EXT_framebuffer_blit") ||
          epoxy_has_gl_extension("GL_NV_framebuffer_blit"),
      epoxy_has_gl_extension("GL_ARB_vertex_array_object") ||
          epoxy_has_gl_extension("GL_APPLE_vertex_array_object") ||
          epoxy_has_gl_extension("GL_OES_vertex_array_object")};
  return supports_flutter_gl(capabilities);
}

void configure_linux_renderer(FlDartProject* project) {
  const char* renderer = g_getenv("FLUTTER_LINUX_RENDERER");
  bool software = g_strcmp0(renderer, "software") == 0;
  if (!software && !linux_supports_opengl_renderer()) {
    g_setenv("FLUTTER_LINUX_RENDERER", "software", TRUE);
    software = true;
    g_message("Using software rendering: the graphics context does not support "
              "Flutter's Linux compositor");
  }
  if (software) {
    // The renderer environment variable alone does not change Impeller's image
    // decoder. Software drawing must use Skia for both rendering and decoding.
    fl_dart_project_set_enable_impeller(project, FALSE);
  }
}
