#!/usr/bin/env bash
# Recreate the symlinks into the macOS sources and tests from shared-sources.txt
# and shared-tests.txt — one source of truth for the logic and its tests.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
link() {   # <list> <dest> <relative path from dest to the macOS folder>
  local list="$1" dest="$2" rel="$3"
  rm -rf "$dest" && mkdir -p "$dest"
  grep -vE '^\s*(#|$)' "$list" | while read -r f; do
    ln -s "$rel/$f" "$dest/$f"
    test -e "$dest/$f" || { echo "missing: $f" >&2; exit 1; }
  done
}
link "$here/shared-sources.txt" "$here/Sources/PlanchetteLinux/Shared" "../../../../macos/Planchette/Sources/Planchette"
link "$here/shared-tests.txt" "$here/Tests/PlanchetteTests/Shared" "../../../../macos/Planchette/Tests/PlanchetteTests"
