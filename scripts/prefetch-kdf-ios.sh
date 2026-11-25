#!/usr/bin/env bash
# Fetch the official KDF Reloaded iOS device library before CocoaPods links it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$SCRIPT_DIR/prefetch-kdf-artifact.sh" ios
