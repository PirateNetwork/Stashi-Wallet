# Flutter selects clang++ by default. Jammy's Clang lacks the C++20 support
# required by ZXing, so use the GNU compiler available on both release runners.
# Flutter's native-assets hooks also read the compiler from CMakeCache.txt.
# CMake shares precompiled-header settings across languages. Select GCC for C
# as well so enabling C in the ZXing subproject cannot set a Clang pragma.
set(CMAKE_C_COMPILER /usr/bin/gcc-12 CACHE FILEPATH "C compiler for Linux release builds")
set(CMAKE_CXX_COMPILER /usr/bin/g++-12 CACHE FILEPATH "C++ compiler for Linux release builds")
