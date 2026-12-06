#!/usr/bin/env bash
# How often the idle app's main thread wakes: context switches of the main thread
# over 10 s with one quiet terminal. Prints "wakeups/s <n>". Fails above $1 (default 20).
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root/linux"
limit="${1:-20}"
export PLANCHETTE_STATE_DIR=/tmp/idle-state HOME=/tmp/idle-home SHELL=/bin/bash GTK_A11Y=none
rm -rf "$PLANCHETTE_STATE_DIR" "$HOME"; mkdir -p "$HOME/p" "$PLANCHETTE_STATE_DIR"
Xvfb :95 -screen 0 1280x800x24 >/dev/null 2>&1 &
xvfb=$!
export DISPLAY=:95 GDK_BACKEND=x11 GSK_RENDERER=cairo
sleep 1
dbus-run-session -- .build/debug/Planchette "$HOME/p" >/tmp/idle.log 2>&1 &
sleep 6
app=$(pgrep -f "^.build/debug/Planchette" | head -1)
switches() { awk '/^(voluntary|nonvoluntary)_ctxt_switches/ { n += $2 } END { print n }' "/proc/$app/task/$app/status"; }
a=$(switches); sleep 10; b=$(switches)
rate=$(( (b - a) / 10 ))
echo "wakeups/s $rate"
kill "$app" 2>/dev/null; sleep 1; kill "$xvfb" 2>/dev/null
[ "$rate" -le "$limit" ]
