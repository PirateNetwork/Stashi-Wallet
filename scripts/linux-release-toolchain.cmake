# Flutter selects clang++ by default. Jammy's Clang lacks the C++20 support
# required by ZXing, so use the GNU compiler available on both release runners.
# Flutter's native-assets hooks also read the compiler from CMakeCache.txt.
set(CMAKE_CXX_COMPILER /usr/bin/g++-12 CACHE FILEPATH "C++ compiler for Linux release builds")
