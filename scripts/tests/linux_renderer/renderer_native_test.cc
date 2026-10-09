#include "renderer_support.h"

#include <epoxy/egl.h>
#include <epoxy/gl.h>
#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <gdk/gdkx.h>
#include <cstring>
#include <initializer_list>

namespace {

bool expected_opengl = false;
EGLenum tested_api = EGL_OPENGL_ES_API;

EGLDisplay gtk_egl_display() {
  GdkDisplay* display = gdk_display_get_default();
  g_assert_nonnull(display);
  g_assert_true(GDK_IS_X11_DISPLAY(display));
  EGLDisplay egl_display = eglGetPlatformDisplayEXT(
      EGL_PLATFORM_X11_EXT, gdk_x11_display_get_xdisplay(display), nullptr);
  g_assert_true(egl_display != EGL_NO_DISPLAY);
  g_assert_true(eglInitialize(egl_display, nullptr, nullptr) == EGL_TRUE);
  return egl_display;
}

EGLConfig pbuffer_config(EGLDisplay display) {
  const EGLint attributes[] = {
      EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
      EGL_RENDERABLE_TYPE, tested_api == EGL_OPENGL_API ? EGL_OPENGL_BIT
                                                       : EGL_OPENGL_ES2_BIT,
      EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
      EGL_DEPTH_SIZE, 8, EGL_STENCIL_SIZE, 8, EGL_NONE};
  EGLConfig config = nullptr;
  EGLint count = 0;
  g_assert_true(eglChooseConfig(display, attributes, &config, 1, &count) ==
                EGL_TRUE);
  g_assert_cmpint(count, ==, 1);
  return config;
}

EGLContext create_context(EGLDisplay display, EGLConfig config) {
  const EGLint attributes[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
  EGLContext context = eglCreateContext(display, config, EGL_NO_CONTEXT,
                                        attributes);
  g_assert_true(context != EGL_NO_CONTEXT);
  return context;
}

EGLSurface create_surface(EGLDisplay display, EGLConfig config, int size) {
  const EGLint attributes[] = {EGL_WIDTH, size, EGL_HEIGHT, size, EGL_NONE};
  EGLSurface surface = eglCreatePbufferSurface(display, config, attributes);
  g_assert_true(surface != EGL_NO_SURFACE);
  return surface;
}

void test_probe() {
  g_assert_true(eglBindAPI(tested_api) == EGL_TRUE);
  g_assert_true(eglGetCurrentContext() == EGL_NO_CONTEXT);
  for (int i = 0; i < 5; ++i) {
    g_assert_true(linux_supports_opengl_renderer() == expected_opengl);
    g_assert_true(eglGetCurrentContext() == EGL_NO_CONTEXT);
    g_assert_true(eglGetCurrentDisplay() == EGL_NO_DISPLAY);
    g_assert_true(eglGetCurrentSurface(EGL_DRAW) == EGL_NO_SURFACE);
    g_assert_true(eglGetCurrentSurface(EGL_READ) == EGL_NO_SURFACE);
    g_assert_cmpuint(eglQueryAPI(), ==, tested_api);
  }
}

void test_project_configuration() {
  g_assert_true(eglBindAPI(tested_api) == EGL_TRUE);
  // The real Flutter project getter verifies the setting consumed by its engine.
  // No engine is started, and no application assets or wallet data are loaded.
  for (const char* requested : {static_cast<const char*>(nullptr), "opengl"}) {
    if (requested == nullptr) {
      g_unsetenv("FLUTTER_LINUX_RENDERER");
    } else {
      g_setenv("FLUTTER_LINUX_RENDERER", requested, TRUE);
    }
    g_autoptr(FlDartProject) project = fl_dart_project_new();
    fl_dart_project_set_enable_impeller(project, TRUE);
    configure_linux_renderer(project);
    g_assert_true(fl_dart_project_get_enable_impeller(project) ==
                  expected_opengl);
    if (expected_opengl) {
      g_assert_cmpstr(g_getenv("FLUTTER_LINUX_RENDERER"), ==, requested);
    } else {
      g_assert_cmpstr(g_getenv("FLUTTER_LINUX_RENDERER"), ==, "software");
    }
  }

  g_unsetenv("FLUTTER_LINUX_RENDERER");
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_enable_impeller(project, FALSE);
  configure_linux_renderer(project);
  g_assert_false(fl_dart_project_get_enable_impeller(project));
  g_unsetenv("FLUTTER_LINUX_RENDERER");
}

void test_context_preservation() {
  EGLDisplay display = gtk_egl_display();
  g_assert_true(eglBindAPI(tested_api) == EGL_TRUE);
  EGLConfig config = pbuffer_config(display);
  EGLContext context = create_context(display, config);
  // Distinct read/draw surfaces catch restoration that preserves only one.
  EGLSurface draw = create_surface(display, config, 16);
  EGLSurface read = create_surface(display, config, 8);
  g_assert_true(eglMakeCurrent(display, draw, read, context) == EGL_TRUE);
  if (!expected_opengl) {
    g_assert_cmpint(epoxy_gl_version(), ==, 20);
    g_assert_false(epoxy_has_gl_extension("GL_ARB_framebuffer_object"));
    g_assert_false(epoxy_has_gl_extension("GL_EXT_framebuffer_blit"));
    g_assert_false(epoxy_has_gl_extension("GL_NV_framebuffer_blit"));
  }

  for (int i = 0; i < 5; ++i) {
    g_assert_true(linux_supports_opengl_renderer() == expected_opengl);
    g_assert_true(eglGetCurrentDisplay() == display);
    g_assert_true(eglGetCurrentContext() == context);
    g_assert_true(eglGetCurrentSurface(EGL_DRAW) == draw);
    g_assert_true(eglGetCurrentSurface(EGL_READ) == read);
    g_assert_cmpuint(eglQueryAPI(), ==, tested_api);
    glClearColor(0.25f, 0.5f, 0.75f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);
    g_assert_cmpuint(glGetError(), ==, GL_NO_ERROR);
  }

  g_assert_true(eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                              EGL_NO_CONTEXT) == EGL_TRUE);
  g_assert_true(eglDestroyContext(display, context) == EGL_TRUE);
  g_assert_true(eglDestroySurface(display, draw) == EGL_TRUE);
  g_assert_true(eglDestroySurface(display, read) == EGL_TRUE);

  // The shared display must remain usable after all temporary probes finish.
  context = create_context(display, config);
  g_assert_true(eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                              context) == EGL_TRUE);
  g_assert_nonnull(glGetString(GL_VERSION));
  g_assert_cmpuint(glGetError(), ==, GL_NO_ERROR);
  g_assert_true(eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                              EGL_NO_CONTEXT) == EGL_TRUE);
  g_assert_true(eglDestroyContext(display, context) == EGL_TRUE);

  // Also preserve a caller's non-default bound API. Its supported capabilities
  // may differ from GLES, so the result is deliberately not asserted here.
  EGLenum alternate_api = tested_api == EGL_OPENGL_ES_API ? EGL_OPENGL_API
                                                         : EGL_OPENGL_ES_API;
  g_assert_true(eglBindAPI(alternate_api) == EGL_TRUE);
  linux_supports_opengl_renderer();
  g_assert_cmpuint(eglQueryAPI(), ==, alternate_api);
  g_assert_true(eglGetCurrentContext() == EGL_NO_CONTEXT);
  g_assert_true(eglBindAPI(tested_api) == EGL_TRUE);
}

void test_extension_entrypoints() {
  // Mesa's GLES2 profile lacks blit providers. Desktop GL2.1 genuinely exposes
  // these extensions, so validate their actual entry points instead of forcing
  // Mesa to advertise extensions that it cannot dispatch.
  EGLDisplay display = gtk_egl_display();
  g_assert_true(eglBindAPI(tested_api) == EGL_TRUE);
  EGLContext context = create_context(display, pbuffer_config(display));
  g_assert_true(eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                              context) == EGL_TRUE);
  g_assert_cmpint(epoxy_gl_version(), ==, 21);
  g_assert_true(epoxy_has_gl_extension("GL_ARB_framebuffer_object"));
  g_assert_true(epoxy_has_gl_extension("GL_ARB_vertex_array_object"));

  GLuint vertex_array = 0;
  glGenVertexArrays(1, &vertex_array);
  glBindVertexArray(vertex_array);
  g_assert_cmpuint(glGetError(), ==, GL_NO_ERROR);
  glBindVertexArray(0);
  glDeleteVertexArrays(1, &vertex_array);

  GLuint framebuffers[2] = {};
  GLuint renderbuffers[2] = {};
  glGenFramebuffers(2, framebuffers);
  glGenRenderbuffers(2, renderbuffers);
  for (int i = 0; i < 2; ++i) {
    glBindFramebuffer(GL_FRAMEBUFFER, framebuffers[i]);
    glBindRenderbuffer(GL_RENDERBUFFER, renderbuffers[i]);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, 4, 4);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                               GL_RENDERBUFFER, renderbuffers[i]);
    g_assert_cmpuint(glCheckFramebufferStatus(GL_FRAMEBUFFER), ==,
                     GL_FRAMEBUFFER_COMPLETE);
  }
  glBindFramebuffer(GL_FRAMEBUFFER, framebuffers[0]);
  glClearColor(0.25f, 0.5f, 0.75f, 1.0f);
  glClear(GL_COLOR_BUFFER_BIT);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, framebuffers[0]);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffers[1]);
  glBlitFramebuffer(0, 0, 4, 4, 0, 0, 4, 4, GL_COLOR_BUFFER_BIT, GL_NEAREST);
  glBindFramebuffer(GL_FRAMEBUFFER, framebuffers[1]);
  GLubyte pixel[4] = {};
  glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
  g_assert_cmpuint(glGetError(), ==, GL_NO_ERROR);
  g_assert_cmpuint(pixel[0], >=, 63);
  g_assert_cmpuint(pixel[0], <=, 65);
  g_assert_cmpuint(pixel[1], >=, 127);
  g_assert_cmpuint(pixel[1], <=, 129);
  g_assert_cmpuint(pixel[2], >=, 190);
  g_assert_cmpuint(pixel[2], <=, 192);
  g_assert_cmpuint(pixel[3], ==, 255);
  glBindFramebuffer(GL_FRAMEBUFFER, 0);
  glDeleteFramebuffers(2, framebuffers);
  glDeleteRenderbuffers(2, renderbuffers);
  g_assert_true(linux_supports_opengl_renderer());
  g_assert_true(eglGetCurrentContext() == context);
  g_assert_true(eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                              EGL_NO_CONTEXT) == EGL_TRUE);
  g_assert_true(eglDestroyContext(display, context) == EGL_TRUE);
}

void test_explicit_software_without_display() {
  g_assert_null(gdk_display_get_default());
  g_setenv("FLUTTER_LINUX_RENDERER", "software", TRUE);
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_enable_impeller(project, TRUE);
  configure_linux_renderer(project);
  g_assert_cmpstr(g_getenv("FLUTTER_LINUX_RENDERER"), ==, "software");
  g_assert_false(fl_dart_project_get_enable_impeller(project));
}

void test_missing_display() {
  g_assert_null(gdk_display_get_default());
  g_assert_false(linux_supports_opengl_renderer());
  expected_opengl = false;
  test_project_configuration();
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) {
    g_printerr("Usage: renderer_native_test healthy|gl21|gles2|software|no-display\n");
    return 2;
  }
  const char* mode = argv[1];
  g_test_init(&argc, &argv, nullptr);
  if (std::strcmp(mode, "software") == 0) {
    g_test_add_func("/renderer/explicit-software-without-display",
                    test_explicit_software_without_display);
  } else if (std::strcmp(mode, "no-display") == 0) {
    g_test_add_func("/renderer/missing-display", test_missing_display);
  } else if (std::strcmp(mode, "healthy") == 0 ||
             std::strcmp(mode, "gl21") == 0 ||
             std::strcmp(mode, "gles2") == 0) {
    if (std::strcmp(mode, "healthy") == 0) {
      g_unsetenv("MESA_GLES_VERSION_OVERRIDE");
      g_unsetenv("MESA_EXTENSION_OVERRIDE");
      g_unsetenv("MESA_GL_VERSION_OVERRIDE");
    } else if (std::strcmp(mode, "gl21") == 0) {
      tested_api = EGL_OPENGL_API;
      g_unsetenv("MESA_GLES_VERSION_OVERRIDE");
      g_unsetenv("MESA_EXTENSION_OVERRIDE");
    }
    g_assert_true(gtk_init_check(nullptr, nullptr));
    expected_opengl = std::strcmp(mode, "gles2") != 0;
    g_test_add_func("/renderer/probe", test_probe);
    g_test_add_func("/renderer/project-configuration",
                    test_project_configuration);
    g_test_add_func("/renderer/context-preservation", test_context_preservation);
    if (std::strcmp(mode, "gl21") == 0) {
      g_test_add_func("/renderer/extension-entrypoints",
                      test_extension_entrypoints);
    }
  } else {
    g_printerr("Unknown renderer test mode: %s\n", mode);
    return 2;
  }
  return g_test_run();
}
