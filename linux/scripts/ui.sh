#!/usr/bin/env bash
# Drive the UI with real key presses (xdotool) and screenshot each step.
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root/linux"
out="$root/linux/.out"; mkdir -p "$out"
export PLANCHETTE_STATE_DIR=/tmp/ui-state HOME=/tmp/ui-home SHELL=/bin/bash GTK_A11Y=none
rm -rf "$PLANCHETTE_STATE_DIR" "$HOME"; mkdir -p "$HOME/alpha" "$HOME/beta" "$PLANCHETTE_STATE_DIR"
Xvfb :97 -screen 0 1400x900x24 >/dev/null 2>&1 &
export DISPLAY=:97 GDK_BACKEND=x11 GSK_RENDERER=cairo
sleep 1
dbus-run-session -- .build/debug/Planchette "$HOME/alpha" "$HOME/beta" >"$out/ui.log" 2>&1 &
app=$!
sleep 4
win=$(xdotool search --name Planchette | head -1)
xdotool windowactivate --sync "$win" 2>/dev/null; xdotool windowfocus --sync "$win"
key() { xdotool key --clearmodifiers "$1"; sleep "${2:-1}"; }
typetext() { xdotool type --delay 20 "$1"; xdotool key Return; sleep 1; }
typetext 'echo pane-one'
key ctrl+shift+d 2
typetext 'echo pane-two'
key ctrl+shift+e 2
typetext 'echo pane-three'
import -window root "$out/ui-split.png"
key ctrl+shift+i
key ctrl+Tab
import -window root "$out/ui-next-project.png"
key ctrl+shift+k
xdotool type --delay 30 'alp'; sleep 1
import -window root "$out/ui-switcher.png"
key Return
sleep 1
import -window root "$out/ui-after-switch.png"
key ctrl+shift+f
xdotool type --delay 30 'pane-two'; sleep 1
import -window root "$out/ui-find.png"
kill $app; wait $app 2>/dev/null
python3 - <<'PY'
import json
s = json.load(open("/tmp/ui-state/state.json"))
groups = s["groups"]
print("projects:", [g["name"] for g in groups])
for g in groups: print(g["name"], "terminals:", len(g["sessionIDs"]), "tabs:", json.dumps(g.get("tabs")))
PY
grep -v "a11y\|DRI3\|accelerated" "$out/ui.log" | tail -5
