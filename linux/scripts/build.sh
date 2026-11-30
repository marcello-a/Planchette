#!/usr/bin/env bash
# Build (or run any command) inside the Linux dev image from a macOS checkout.
#   linux/scripts/build.sh                 → swift build
#   linux/scripts/build.sh swift test      → any command, in linux/
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
ctx="${DOCKER_CONTEXT:-orbstack}"
[ $# -eq 0 ] && set -- swift build
"$root/linux/scripts/link-shared.sh"   # the symlinks into macos/ are generated, not committed
docker --context "$ctx" run --rm -v "$root:/src" -v planchette-linux-build:/src/linux/.build \
  -w /src/linux planchette-linux-dev "$@"
