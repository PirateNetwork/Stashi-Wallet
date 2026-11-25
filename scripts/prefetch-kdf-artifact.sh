#!/usr/bin/env bash
# Stage the pinned KDF Reloaded artifacts for a Flutter build.
set -euo pipefail

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 <platform>" >&2
    echo "Example: $0 linux" >&2
    echo "Use '$0 android' to prefetch both Android ABIs." >&2
    echo "Use '$0 native' to prefetch all native KDF artifacts." >&2
    exit 64
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$PROJECT_ROOT/app"
PLATFORM="$1"

if [ "$PLATFORM" = "android" ]; then
    for android_platform in android-aarch64 android-armv7; do
        bash "$0" "$android_platform"
    done
    exit 0
fi

if [ "$PLATFORM" = "native" ] || [ "$PLATFORM" = "all" ]; then
    for native_platform in ios macos windows linux linux-arm64 android-aarch64 android-armv7; do
        bash "$0" "$native_platform"
    done
    exit 0
fi

cd "$APP_DIR"

PYTHON_BIN="${PYTHON:-}"
if [ -z "$PYTHON_BIN" ]; then
    if command -v python3 >/dev/null 2>&1; then
        PYTHON_BIN="python3"
    elif command -v python >/dev/null 2>&1; then
        PYTHON_BIN="python"
    elif command -v py >/dev/null 2>&1; then
        PYTHON_BIN="py"
    else
        echo "Python 3 is required to prefetch KDF artifacts" >&2
        exit 127
    fi
fi

exec "$PYTHON_BIN" "$SCRIPT_DIR/prefetch-kdf-reloaded.py" "$PLATFORM"
