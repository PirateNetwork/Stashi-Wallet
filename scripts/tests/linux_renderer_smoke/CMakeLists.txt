cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

if(NOT DEFINED ENV{STASHI_SOURCE_ROOT})
  message(FATAL_ERROR "STASHI_SOURCE_ROOT must identify the source under test")
endif()
set(STASHI_LINUX_DIR "$ENV{STASHI_SOURCE_ROOT}/app/linux")
pkg_check_modules(EPOXY REQUIRED IMPORTED_TARGET epoxy)
pkg_check_modules(FONTCONFIG REQUIRED IMPORTED_TARGET fontconfig)
add_executable(${BINARY_NAME}
  "${STASHI_LINUX_DIR}/main.cc"
  "my_application.cc"
  "${STASHI_LINUX_DIR}/renderer_support.cc"
)
apply_standard_settings(${BINARY_NAME})
target_compile_definitions(${BINARY_NAME} PRIVATE APPLICATION_ID="com.stashi.renderer_smoke")
target_include_directories(${BINARY_NAME} PRIVATE "${STASHI_LINUX_DIR}")
target_link_libraries(${BINARY_NAME} PRIVATE flutter PkgConfig::GTK PkgConfig::EPOXY PkgConfig::FONTCONFIG)
