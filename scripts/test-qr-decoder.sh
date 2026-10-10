#!/usr/bin/env bash
# Exercise the same vendored ZXing-C++ source used by the mobile plugin.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FLUTTER_BIN="${FLUTTER:-flutter}"

plugin_root="$(python3 - "$PROJECT_ROOT/app/.dart_tool/package_config.json" <<'PY'
import json
import sys
from pathlib import Path
from urllib.parse import unquote, urljoin, urlparse

config = Path(sys.argv[1]).resolve()
packages = json.loads(config.read_text(encoding="utf-8"))["packages"]
entry = next(package for package in packages if package["name"] == "flutter_zxing")
root = urlparse(urljoin(config.as_uri(), entry["rootUri"]))
if root.scheme != "file":
    raise SystemExit("Expected a local resolved flutter_zxing source package")
print(unquote(root.path))
PY
)"

build_dir="$(mktemp -d "${TMPDIR:-/tmp}/stashi-qr-decoder.XXXXXX")"
# Only the validated mktemp directory is disposable; no user paths are removed.
trap 'rm -rf -- "$build_dir"' EXIT
cmake -S "$plugin_root/src" -B "$build_dir" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DZXING_USE_BUNDLED_ZINT=ON
cmake --build "$build_dir" --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}"

export LD_LIBRARY_PATH="$build_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export STASHI_TEST_NATIVE_QR=1
FLUTTER="$FLUTTER_BIN" bash "$SCRIPT_DIR/test-flutter.sh" \
    test/ui/organisms/qr_decoder_native_test.dart
