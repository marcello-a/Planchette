#!/usr/bin/env bash
# Start the app under Xvfb with an isolated state directory, wait, screenshot.
#   linux/scripts/build.sh bash scripts/smoke.sh [seconds] [script-to-run-while-up]
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root/linux"
secs="${1:-6}"
out="$root/linux/.out"
mkdir -p "$out"
export PLANCHETTE_STATE_DIR=/tmp/planchette-state HOME=/tmp/home SHELL=/bin/bash
mkdir -p "$HOME" "$PLANCHETTE_STATE_DIR"
Xvfb :99 -screen 0 1400x900x24 >/dev/null 2>&1 &
export DISPLAY=:99 GDK_BACKEND=x11 GSK_RENDERER=cairo LIBGL_ALWAYS_SOFTWARE=1
sleep 1
dbus-run-session -- .build/debug/Planchette >"$out/app.log" 2>&1 &
app=$!
sleep "$secs"
if [ -n "${2:-}" ]; then bash "$2"; fi
import -window root "$out/shot.png"
kill $app 2>/dev/null; sleep 0.5
echo "--- app.log"; tail -40 "$out/app.log"
