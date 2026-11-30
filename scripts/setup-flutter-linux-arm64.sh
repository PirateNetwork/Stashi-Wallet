#!/usr/bin/env bash
set -euo pipefail

sdk_dir="$RUNNER_TEMP/flutter-arm64"
git clone --depth 1 --branch "$FLUTTER_VERSION" \
  https://github.com/flutter/flutter.git "$sdk_dir"

revision="$(git -C "$sdk_dir" rev-parse HEAD)"
if [[ "$revision" != "$FLUTTER_FRAMEWORK_REVISION" ]]; then
  printf '::error::Flutter %s resolved to %s, expected %s\n' \
    "$FLUTTER_VERSION" "$revision" "$FLUTTER_FRAMEWORK_REVISION" >&2
  exit 1
fi

printf '%s\n' "$sdk_dir/bin" >> "$GITHUB_PATH"
