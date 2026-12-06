#!/bin/sh
# Builds the native hook forwarder (hook/planchette-hook.c) with the Xcode / Command
# Line Tools clang — no other dependency.
#
#   hook/build-hook-helper.sh [--no-werror] <output> [arch ...]
#
# Without an arch the binary is universal (arm64 + x86_64), as the app bundle ships
# it. The one place that knows the flags: scripts/package.sh, scripts/test-hook-helper.sh
# and the Swift tests all build through here.
#
# Every warning is an error, except with --no-werror, which scripts/package.sh passes:
# a warning a newer clang invents must not stop a release. CI builds with the errors
# on (scripts/test-hook-helper.sh, swift test) before it packages, so a warning still
# fails the pipeline — at the test step, where it belongs.
set -eu

WERROR="-Werror"
if [ "${1:-}" = "--no-werror" ]; then
    WERROR=""
    shift
fi
[ $# -ge 1 ] || { echo "usage: $0 [--no-werror] <output> [arch ...]" >&2; exit 2; }
OUT="$1"
shift
[ $# -gt 0 ] || set -- arm64 x86_64

SRC="$(cd "$(dirname "$0")" && pwd)/planchette-hook.c"

# Linux: one native build with the system compiler (the arch list is a macOS
# universal-binary thing and is ignored).
if [ "$(uname -s)" = "Linux" ]; then
    CC="${CC:-$(command -v cc || command -v clang || command -v gcc)}"
    "$CC" -std=c11 -O2 \
        -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wsign-conversion $WERROR \
        -o "$OUT" "$SRC"
    exit 0
fi
ARCH_FLAGS=""
for arch in "$@"; do
    ARCH_FLAGS="$ARCH_FLAGS -arch $arch"
done

# 14.0 is the app's LSMinimumSystemVersion (scripts/package.sh): the helper runs
# wherever the app does.
# shellcheck disable=SC2086 # ARCH_FLAGS and WERROR are lists of words on purpose
xcrun clang $ARCH_FLAGS \
    -std=c11 -O2 -mmacosx-version-min=14.0 \
    -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wsign-conversion $WERROR \
    -o "$OUT" "$SRC"
