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
if grep -Fq 'Received status code 429 from server' "$log"; then
  echo 'Gradle dependency downloads were rate-limited. Retrying once in 60 seconds.' >&2
elif grep -Fq "could not resolve plugin artifact 'org.gradle.toolchains.foojay-resolver-convention:org.gradle.toolchains.foojay-resolver-convention.gradle.plugin:1.0.0'" "$log"; then
  # Gradle can report a repository failure as a missing plugin marker.
  echo 'Could not resolve the React Native Foojay plugin. Retrying once in 60 seconds.' >&2
else
  exit "$status"
fi

sleep 60
"$@"
