# Flutter selects clang++ by default. Jammy's Clang lacks the C++20 support
# required by ZXing, so use the GNU compiler available on both release runners.
set(CMAKE_CXX_COMPILER /usr/bin/g++-12)
