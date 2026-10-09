#ifndef STASHI_RENDERER_SUPPORT_H_
#define STASHI_RENDERER_SUPPORT_H_

typedef struct _FlDartProject FlDartProject;

struct LinuxGlCapabilities {
  // libepoxy represents GL 3.0 as 30, GL 2.1 as 21, etc.
  int version;
  bool framebuffer_blit;
  bool vertex_arrays;
};

inline bool supports_flutter_gl(const LinuxGlCapabilities& capabilities) {
  return capabilities.version >= 30 ||
         (capabilities.version >= 20 && capabilities.framebuffer_blit &&
          capabilities.vertex_arrays);
}

// Probe the same EGL context configuration used by Flutter's Linux embedder.
bool linux_supports_opengl_renderer();

// Must run before fl_view_new(), including when software is explicitly selected.
void configure_linux_renderer(FlDartProject* project);

#endif  // STASHI_RENDERER_SUPPORT_H_
