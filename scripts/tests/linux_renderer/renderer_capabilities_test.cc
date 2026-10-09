#include "renderer_support.h"

#include <cstdio>

int main() {
  struct Case {
    LinuxGlCapabilities capabilities;
    bool supported;
  };
  const Case cases[] = {
      {{0, false, false}, false},
      {{19, true, true}, false},
      {{20, false, false}, false},
      {{20, true, false}, false},
      {{20, false, true}, false},
      {{20, true, true}, true},
      {{21, false, false}, false},
      {{21, true, false}, false},
      {{21, false, true}, false},
      {{21, true, true}, true},
      {{29, false, false}, false},
      {{29, true, false}, false},
      {{29, false, true}, false},
      {{29, true, true}, true},
      {{30, false, false}, true},
      {{30, true, false}, true},
      {{30, false, true}, true},
      {{30, true, true}, true},
      {{46, false, false}, true},
  };
  for (const Case& test : cases) {
    if (supports_flutter_gl(test.capabilities) != test.supported) {
      std::fprintf(stderr,
                   "Unexpected capability decision: version=%d blit=%d vao=%d\n",
                   test.capabilities.version,
                   test.capabilities.framebuffer_blit,
                   test.capabilities.vertex_arrays);
      return 1;
    }
  }
  return 0;
}
