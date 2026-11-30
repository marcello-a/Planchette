#!/usr/bin/env bash
# Drive the UI with real key presses (xdotool) and screenshot each step.
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root/linux"
out="$root/linux/.out"; mkdir -p "$out"
export PLANCHETTE_STATE_DIR=/tmp/ui-state HOME=/tmp/ui-home SHELL=/bin/bash GTK_A11Y=none
rm -rf "$PLANCHETTE_STATE_DIR" "$HOME"; mkdir -p "$HOME/alpha" "$HOME/beta" "$PLANCHETTE_STATE_DIR"
pkill -TERM -f "^.build/debug/Planchette" 2>/dev/null; sleep 0.5   # an app an earlier run left
rm -f /tmp/planchette-*.sock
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
key Escape
# --- Regression checks from the review -------------------------------------------
fail=0
alive() { kill -0 "$app" 2>/dev/null; }
sock=$(ls -t /tmp/planchette-*.sock | head -1); export PLANCHETTE_SOCKET="$sock"
cli() { timeout 5 python3 "$root/hook/planchette" "$@"; }
ids() { cli session list | python3 -c 'import json,sys; [print(s["id"], s["project"], s["state"]) for s in json.load(sys.stdin)["result"]["sessions"]]'; }
hook() { printf '{"planchette_session":"%s","event":%s}' "$1" "$2" | nc -U -q1 "$sock" >/dev/null; }
state() { cli session get --id "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["session"]["state"])'; }

# 1. A pane of a split that exits: GtkPaned must not keep the freed terminal.
cli session focus --id "$(ids | awk '$2=="beta"{print $1; exit}')" >/dev/null; sleep 1
xdotool type --delay 20 'exit'; xdotool key Return; sleep 2
alive && [ "$(ids | awk '$2=="beta"' | wc -l)" = 2 ] && echo "PASS pane exit in a split" || { echo "FAIL pane exit in a split"; fail=1; }
import -window root "$out/ui-pane-closed.png"

# 2. A question from async code must not stop the main queue: hooks and the API keep
#    answering while the close dialog is open, and the title bar's X cancels it.
sid=$(ids | awk '$2=="alpha"{print $1; exit}')
cli session focus --id "$sid" >/dev/null; sleep 1
hook "$sid" '{"hook_event_name":"SessionStart","session_id":"u-1","source":"startup","transcript_path":"/nonexistent","cwd":"/tmp"}'
hook "$sid" '{"hook_event_name":"UserPromptSubmit","session_id":"u-1","prompt":"work"}'
sleep 0.5; key ctrl+shift+w 1.5
hook "$sid" '{"hook_event_name":"PermissionRequest","session_id":"u-1","tool_name":"Bash"}'
sleep 1; s=$(state "$sid" 2>/dev/null)
[ "$s" = waiting ] && echo "PASS hooks and API answer while a dialog is open" || { echo "FAIL main queue stalled under a dialog ($s)"; fail=1; }
import -window root "$out/ui-dialog.png"
key Escape 1   # the dialog's close-request path (the title bar's X takes the same one)
alive && [ -n "$(ids | awk -v id="$sid" '$1==id')" ] && echo "PASS a cancelled dialog keeps the terminal" || { echo "FAIL dialog cancel"; fail=1; }

# 3. A context menu open while the sidebar would rebuild.
xdotool mousemove --window "$win" 80 112 click 3; sleep 1
hook "$sid" '{"hook_event_name":"Stop","session_id":"u-1"}'; sleep 1.5
key Escape; sleep 1
alive && echo "PASS context menu across a state change" || { echo "FAIL context menu"; fail=1; }

# 4. Shortcuts on a non-Latin layout: Ctrl+Shift+T is the key that types "е" in Russian.
count() { ids | wc -l; }
xdotool windowfocus --sync "$win" 2>/dev/null
setxkbmap -layout ru,us; sleep 0.5; before=$(count)
xdotool key --clearmodifiers ctrl+shift+Cyrillic_ie; sleep 1.5
[ "$(count)" -gt "$before" ] && echo "PASS shortcut on ru,us (Latin key from the other layout)" || { echo "FAIL shortcut on ru,us"; fail=1; }
setxkbmap -layout ru; sleep 0.5; before=$(count)
xdotool key --clearmodifiers ctrl+shift+Cyrillic_ie; sleep 1.5
[ "$(count)" -gt "$before" ] && echo "PASS shortcut on ru only (key position)" || { echo "FAIL shortcut on ru only"; fail=1; }
setxkbmap -layout us

pkill -TERM -f "^.build/debug/Planchette"; wait $app 2>/dev/null   # the app, not only dbus-run-session
python3 - <<'PY'
import json
s = json.load(open("/tmp/ui-state/state.json"))
groups = s["groups"]
print("projects:", [g["name"] for g in groups])
for g in groups: print(g["name"], "terminals:", len(g["sessionIDs"]), "tabs:", json.dumps(g.get("tabs")))
PY
grep -v "a11y\|DRI3\|accelerated" "$out/ui.log" | tail -5
exit $fail
