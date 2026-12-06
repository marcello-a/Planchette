#!/usr/bin/env bash
# End-to-end check inside the dev image: start an isolated app under Xvfb with a
# project, drive it through the control API and fake Claude Code hook events,
# and assert the states. Screenshots go to linux/.out.
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root/linux"
out="$root/linux/.out"; mkdir -p "$out"
export PLANCHETTE_STATE_DIR=/tmp/pl-state HOME=/tmp/pl-home SHELL=/bin/bash GTK_A11Y=none
rm -rf "$PLANCHETTE_STATE_DIR" "$HOME"; mkdir -p "$HOME/project-a" "$PLANCHETTE_STATE_DIR"
pkill -TERM -f "^.build/debug/Planchette" 2>/dev/null; sleep 0.5   # an app an earlier run left
rm -f /tmp/planchette-*.sock   # a socket another run left must not be taken for ours
pkill -x tmux 2>/dev/null; sleep 0.3   # durable terminals of an earlier run outlive it, on purpose
Xvfb :99 -screen 0 1400x900x24 >/dev/null 2>&1 &
export DISPLAY=:99 GDK_BACKEND=x11 GSK_RENDERER=cairo
sleep 1
dbus-run-session -- .build/debug/Planchette "$HOME/project-a" >"$out/e2e.log" 2>&1 &
app=$!
fail=0
for _ in $(seq 50); do ls /tmp/planchette-*.sock >/dev/null 2>&1 && break; sleep 0.2; done
sock=$(ls -t /tmp/planchette-*.sock | head -1)
export PLANCHETTE_SOCKET="$sock"
cli() { python3 "$root/hook/planchette" "$@"; }
sleep 2
list=$(cli session list); echo "$list" > "$out/session-list.json"
sid=$(echo "$list" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["sessions"][0]["id"])')
echo "session: $sid"
export PLANCHETTE_SESSION="$sid"
cli session prompt --id "$sid" --text 'echo planchette-$((6*7)) && cd /tmp' >/dev/null
sleep 2
cli session read --id "$sid" --lines 20 > "$out/read.json"
grep -q "planchette-42" "$out/read.json" && echo "PASS prompt+read" || { echo "FAIL prompt+read"; fail=1; }
hook() { printf '{"planchette_session":"%s","event":%s}' "$sid" "$1" | nc -U -q1 "$sock" >/dev/null; }
state() { cli session get --id "$sid" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["session"]["state"])'; }
hook '{"hook_event_name":"SessionStart","session_id":"c-1","source":"startup","transcript_path":"/nonexistent","cwd":"/tmp"}'
hook '{"hook_event_name":"UserPromptSubmit","session_id":"c-1","prompt":"build the linux port"}'
sleep 0.5; s=$(state); [ "$s" = running ] && echo "PASS running" || { echo "FAIL running ($s)"; fail=1; }
hook '{"hook_event_name":"PermissionRequest","session_id":"c-1","tool_name":"Bash","tool_input":{"command":"rm -rf build"}}'
sleep 0.5; s=$(state); [ "$s" = waiting ] && echo "PASS waiting" || { echo "FAIL waiting ($s)"; fail=1; }
sleep 1; import -window root "$out/waiting.png"
hook '{"hook_event_name":"PostToolUse","session_id":"c-1","tool_name":"Bash"}'
hook '{"hook_event_name":"Stop","session_id":"c-1"}'
sleep 0.5; s=$(state); [ "$s" = ready ] && echo "PASS ready" || { echo "FAIL ready ($s)"; fail=1; }
# The real forwarders Claude Code runs: the native helper and the shell script.
sh "$root"/hook/build-hook-helper.sh /tmp/planchette-hook-native >/dev/null
echo '{"hook_event_name":"UserPromptSubmit","session_id":"c-1","prompt":"via helper"}' | /tmp/planchette-hook-native
sleep 0.5; s=$(state); [ "$s" = running ] && echo "PASS native hook helper" || { echo "FAIL native hook helper ($s)"; fail=1; }
echo '{"hook_event_name":"Stop","session_id":"c-1"}' | sh "$root"/hook/planchette-hook
sleep 0.5; s=$(state); [ "$s" = ready ] && echo "PASS hook script" || { echo "FAIL hook script ($s)"; fail=1; }
cwd=$(cli session get --id "$sid" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["session"].get("path",""))')
[ "$cwd" = /tmp ] && echo "PASS cwd follows the shell" || { echo "FAIL cwd ($cwd)"; fail=1; }
cli session new --cwd "$HOME" --project-id "$(cli project list | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["projects"][0]["id"])')" --focus >/dev/null \
  && echo "PASS session.new" || { echo "FAIL session.new"; fail=1; }
sleep 1.5; import -window root "$out/two-terminals.png"
ps -eo pid,ppid,args --forest | grep -v "ps -eo" > "$out/ps.txt"; for p in $(pgrep -x bash); do echo "$p $(readlink /proc/$p/cwd)" >> "$out/ps.txt"; done
pkill -TERM -f "^.build/debug/Planchette" ; wait $app 2>/dev/null
test -s "$PLANCHETTE_STATE_DIR/state.json" && echo "PASS state saved" || { echo "FAIL state saved"; fail=1; }
[ ! -e "$PLANCHETTE_SOCKET" ] && echo "PASS SIGTERM quits cleanly (socket removed)" || { echo "FAIL socket left after SIGTERM"; fail=1; }
# Restart on the same state: both terminals come back, and a durable one re-attaches
# to the shell that kept running in tmux (its scrollback is still there).
dbus-run-session -- .build/debug/Planchette >"$out/e2e-restore.log" 2>&1 &
app=$!
for _ in $(seq 50); do sock=$(ls -t /tmp/planchette-*.sock 2>/dev/null | head -1); [ -S "$sock" ] && [ "$sock" != "$PLANCHETTE_SOCKET" ] && break; sleep 0.2; done
export PLANCHETTE_SOCKET="$sock"
sleep 3
count=$(cli session list | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["result"]["sessions"]))')
[ "$count" = 2 ] && echo "PASS restore ($count terminals)" || { echo "FAIL restore ($count)"; fail=1; }
cli session read --id "$sid" --lines 40 > "$out/restore-read.json"
grep -q "planchette-42" "$out/restore-read.json" && echo "PASS durable terminal kept its output" \
  || { echo "FAIL durable output"; fail=1; }
import -window root "$out/restored.png"
pkill -TERM -f "^.build/debug/Planchette"; wait $app 2>/dev/null   # the app, not only dbus-run-session
echo "--- log"; grep -v "a11y\|accessibility" "$out/e2e.log" | tail -15
exit $fail
