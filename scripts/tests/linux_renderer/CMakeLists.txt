cmake_minimum_required(VERSION 3.13)
project(linux_renderer_regressions LANGUAGES CXX)

enable_testing()
get_filename_component(DEFAULT_REPO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../.." ABSOLUTE)
set(REPO_ROOT "${DEFAULT_REPO_ROOT}" CACHE PATH "Wallet repository checkout")
set(FLUTTER_LINUX_DIR "" CACHE PATH "Flutter Linux artifact directory containing flutter_linux/ and libflutter_linux_gtk.so")

if(NOT EXISTS "${REPO_ROOT}/app/linux/renderer_support.cc")
  message(FATAL_ERROR "REPO_ROOT must contain app/linux/renderer_support.cc")
endif()
if(NOT EXISTS "${FLUTTER_LINUX_DIR}/flutter_linux/flutter_linux.h" OR
   NOT EXISTS "${FLUTTER_LINUX_DIR}/libflutter_linux_gtk.so")
  message(FATAL_ERROR "FLUTTER_LINUX_DIR must contain the official Flutter Linux headers and embedding library")
endif()

find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(EPOXY REQUIRED IMPORTED_TARGET epoxy)

add_executable(renderer_capabilities_test renderer_capabilities_test.cc)
target_include_directories(renderer_capabilities_test PRIVATE "${REPO_ROOT}/app/linux")
target_compile_features(renderer_capabilities_test PRIVATE cxx_std_14)
target_compile_options(renderer_capabilities_test PRIVATE -Wall -Wextra -Werror)
add_test(NAME renderer_capabilities COMMAND renderer_capabilities_test)

add_executable(renderer_native_test
  renderer_native_test.cc
  "${REPO_ROOT}/app/linux/renderer_support.cc"
)
target_include_directories(renderer_native_test PRIVATE
  "${REPO_ROOT}/app/linux" "${FLUTTER_LINUX_DIR}")
target_compile_features(renderer_native_test PRIVATE cxx_std_14)
target_compile_options(renderer_native_test PRIVATE -Wall -Wextra -Werror)
target_link_libraries(renderer_native_test PRIVATE
  PkgConfig::GTK PkgConfig::EPOXY
  "${FLUTTER_LINUX_DIR}/libflutter_linux_gtk.so")
set_target_properties(renderer_native_test PROPERTIES BUILD_RPATH "${FLUTTER_LINUX_DIR}")

# Separate processes are necessary: Mesa reads its capability overrides when the
# driver loads. Run CTest under xvfb-run to supply an X11 display for GTK/EGL.
foreach(mode healthy gl21 gles2 software no-display)
  add_test(NAME renderer_${mode} COMMAND renderer_native_test ${mode})
  set_tests_properties(renderer_${mode} PROPERTIES TIMEOUT 30)
endforeach()
set_tests_properties(renderer_healthy renderer_gles2 PROPERTIES
  ENVIRONMENT "GDK_BACKEND=x11;LIBGL_ALWAYS_SOFTWARE=true;FLUTTER_LINUX_RENDERER=")
set_tests_properties(renderer_gles2 PROPERTIES
  ENVIRONMENT "GDK_BACKEND=x11;LIBGL_ALWAYS_SOFTWARE=true;FLUTTER_LINUX_RENDERER=;MESA_GLES_VERSION_OVERRIDE=2.0;MESA_EXTENSION_OVERRIDE=-GL_ARB_framebuffer_object -GL_EXT_framebuffer_blit -GL_NV_framebuffer_blit")
set_tests_properties(renderer_gl21 PROPERTIES
  ENVIRONMENT "GDK_BACKEND=x11;LIBGL_ALWAYS_SOFTWARE=true;FLUTTER_LINUX_RENDERER=;MESA_GL_VERSION_OVERRIDE=2.1")
set_tests_properties(renderer_software renderer_no-display PROPERTIES
  ENVIRONMENT "DISPLAY=;WAYLAND_DISPLAY=;FLUTTER_LINUX_RENDERER=")
