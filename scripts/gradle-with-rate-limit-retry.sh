#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -eq 0 ]]; then
  echo "Usage: $0 <gradle command> [arguments...]" >&2
  exit 64
fi

log="$(mktemp "${TMPDIR:-/tmp}/stashi-gradle.XXXXXX")"
trap 'rm -f "$log"' EXIT

if "$@" 2>&1 | tee "$log"; then
  exit 0
else
  status=$?
fi
if ! grep -Fq 'Received status code 429 from server' "$log"; then
  exit "$status"
fi

echo 'Gradle dependency downloads were rate-limited. Retrying once in 60 seconds.' >&2
sleep 60
"$@"
