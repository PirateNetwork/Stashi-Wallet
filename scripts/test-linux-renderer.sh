#!/usr/bin/env bash
set -euo pipefail

# Build an isolated release-mode application: no wallet, keys, native bridge,
# network transport, or existing application settings are opened by this test.
if [[ "$(uname -s)" != Linux ]]; then
  echo "This graphics regression test requires Linux." >&2
  exit 1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
flutter_bin="${FLUTTER_BIN:-flutter}"
flutter_path="$(readlink -f "$(command -v "$flutter_bin")")"
flutter_root="$(cd "$(dirname "$flutter_path")/.." && pwd)"
case "$(uname -m)" in
  x86_64) engine_platform=linux-x64 ;;
  aarch64|arm64) engine_platform=linux-arm64 ;;
  *) echo "Unsupported test architecture: $(uname -m)" >&2; exit 1 ;;
esac

for required in cmake ninja pkg-config xvfb-run timeout fc-list; do
  command -v "$required" >/dev/null
done
pkg-config --exists gtk+-3.0 epoxy fontconfig

test_root="$(mktemp -d "${TMPDIR:-/tmp}/stashi-linux-renderer.XXXXXX")"
cleanup() {
  if [[ "${STASHI_RENDERER_TEST_KEEP:-0}" == 1 ]]; then
    echo "Retained renderer test workspace: $test_root"
  else
    rm -rf -- "$test_root"
  fi
}
trap cleanup EXIT
echo "Renderer test workspace: $test_root"
export XDG_CONFIG_HOME="$test_root/config"
export XDG_DATA_HOME="$test_root/data"
export XDG_CACHE_HOME="$test_root/cache"
export GSETTINGS_BACKEND=memory
export NO_AT_BRIDGE=1
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"

"$flutter_bin" --suppress-analytics precache --linux
engine_dir="$flutter_root/bin/cache/artifacts/engine/$engine_platform-release"
cmake -S "$repo_root/scripts/tests/linux_renderer" -B "$test_root/native" \
  -G Ninja -DREPO_ROOT="$repo_root" -DFLUTTER_LINUX_DIR="$engine_dir"
cmake --build "$test_root/native"
xvfb-run -a ctest --test-dir "$test_root/native" --output-on-failure

"$flutter_bin" --suppress-analytics create --empty --no-pub --platforms=linux \
  --project-name stashi_renderer_smoke "$test_root/application"
fixture="$repo_root/scripts/tests/linux_renderer_smoke"
cp "$fixture/pubspec.yaml" "$test_root/application/pubspec.yaml"
cp "$fixture/main.dart" "$test_root/application/lib/main.dart"
cp "$fixture/my_application.cc" "$test_root/application/linux/runner/my_application.cc"
cp "$fixture/CMakeLists.txt" "$test_root/application/linux/runner/CMakeLists.txt"
mkdir -p "$test_root/application/assets"
cp "$repo_root/app/assets/icons/stashi-wallet-app-icon.png" \
  "$test_root/application/assets/wallet-icon.png"
cp "$repo_root/app/assets/fonts/Sora/Sora.ttf" \
  "$test_root/application/assets/Sora.ttf"
export STASHI_SOURCE_ROOT="$repo_root"
(
  cd "$test_root/application"
  "$flutter_bin" --suppress-analytics pub get
  "$flutter_bin" --suppress-analytics build linux --release
)

bundle="$test_root/application/build/linux/${engine_platform#linux-}/release/bundle"
run_case() {
  local name="$1" expected="$2"
  shift 2
  local output="$test_root/$name.log"
  if ! xvfb-run -a timeout 45s env \
    -u FLUTTER_LINUX_RENDERER -u MESA_GLES_VERSION_OVERRIDE \
    -u MESA_GL_VERSION_OVERRIDE -u MESA_EXTENSION_OVERRIDE \
    GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=true \
    STASHI_RENDERER_SMOKE_OUTPUT="$test_root/$name.png" "$@" \
    "$bundle/stashi_renderer_smoke" >"$output" 2>&1; then
    cat "$output"
    echo "Release renderer smoke test failed: $name" >&2
    return 1
  fi
  cat "$output"
  grep -Fq "STASHI_RENDERER_SELECTED=$expected" "$output"
  grep -Fq "STASHI_RENDERER_SMOKE_PASSED" "$output"
}

run_case healthy 'opengl IMPELLER=1'

# Reproduce flutter/flutter#193732 without changing the desktop's font cache.
mkdir -p "$test_root/malformed/fonts"
cp "$test_root/application/assets/Sora.ttf" "$test_root/malformed/fonts/missing-family.ttf"
cat > "$test_root/fonts.conf" <<'EOF'
<fontconfig>
  <include>/etc/fonts/fonts.conf</include>
  <match target="scan">
    <test name="file" compare="contains"><string>missing-family.ttf</string></test>
    <edit name="family" mode="delete_all"/>
  </match>
</fontconfig>
EOF
XDG_DATA_HOME="$test_root/malformed" FONTCONFIG_FILE="$test_root/fonts.conf" \
  fc-list -f '%{file} [%{family}]\n' \
  | grep -F 'missing-family.ttf []'
run_case missing-family 'opengl IMPELLER=1' XDG_DATA_HOME="$test_root/malformed" \
  FONTCONFIG_FILE="$test_root/fonts.conf"

run_case gles2 'software IMPELLER=0' MESA_GLES_VERSION_OVERRIDE=2.0 \
  'MESA_EXTENSION_OVERRIDE=-GL_ARB_framebuffer_object -GL_EXT_framebuffer_blit -GL_NV_framebuffer_blit'
run_case explicit-software 'software IMPELLER=0' FLUTTER_LINUX_RENDERER=software
echo "All Linux release renderer smoke tests passed."
