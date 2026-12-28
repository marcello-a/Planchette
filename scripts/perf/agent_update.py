"""Does Planchette see an agent on an old version, and restart it on the new one in the same conversation?

usage: agent_update.py <label> <binary> <scratch-folder>
The real native Claude Code (needs it on PATH, or $CLAUDE_BIN, installed the native way: a versioned
file under .../claude/versions/) runs in an isolated Planchette instance against stub_api.py. Its
install is a copy of yours in the scratch folder - an APFS clone, so it costs no disk space - named
as an old version, with its own launcher link first on the terminal's PATH. The script then plays
the auto-updater: it adds a "newer" version beside it and moves the launcher link, which is what
`claude update` does. Five terminals, restarted by one "Restart all":

  idle     restarts at once, in the same conversation and with the same `--model`
  durable  the same inside tmux; its empty prompt box is read from the pane
  busy     in the middle of a turn: restarts only after the turn
  draft    text in its prompt: held back and left alone, then restarted by `force`
  script   Claude started by a shell script, whose next command would get the resume line: not listed

Meanwhile `session.prompt` must be refused, the terminals must show no error, and in the end
nothing may be listed.

Pictures of the window go to `<scratch>/shots`: before the update, with the toolbar button, and after
the restart. Run it through with_displays.sh, like the other GUI scripts.
"""
import ctypes, glob, hashlib, json, os, re, signal, socket, subprocess, sys, time, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from perf_common import REPO, RESOURCES, FocusGuard, UserFilesGuard, scratch_root, tool
label, binary = sys.argv[1], sys.argv[2]
root = scratch_root(sys.argv[3])
binary = os.path.abspath(binary)   # the instance is started with cwd=/, so a relative path would not be found
here = os.path.dirname(os.path.abspath(__file__))

# --- a native install of our own, named as an old version -----------------------------------------
claude = os.path.realpath(os.environ.get("CLAUDE_BIN") or shutil.which("claude") or "")
if not re.search(r"/claude/versions/[0-9][0-9.]*$", claude):
    raise SystemExit(f"needs the native Claude Code (a file under .../claude/versions/), found: {claude or 'none'}")
files_guard = UserFilesGuard(); focus_guard = FocusGuard()
state_dir = f"{root}/state"; os.makedirs(state_dir, exist_ok=True)
work = f"{root}/work"; os.makedirs(work, exist_ok=True)
home = f"{root}/home"; os.makedirs(f"{home}/.claude", exist_ok=True)
shots = f"{root}/shots"; os.makedirs(shots, exist_ok=True)
versions = f"{home}/.local/share/claude/versions"; os.makedirs(versions, exist_ok=True)
launcher_dir = f"{home}/.local/bin"; os.makedirs(launcher_dir, exist_ok=True)
OLD, NEW = "2.1.0", "2.1.1"


def install(version):
    """Clone the real binary under a version name (APFS clone: instant, no space), like an updater."""
    target = f"{versions}/{version}"
    if not os.path.exists(target):
        subprocess.run(["cp", "-c", claude, target], check=True)


def point_launcher(version):
    """Move the launcher link the way an updater does: a new link renamed over the old one."""
    tmp = f"{launcher_dir}/.claude-new"
    if os.path.lexists(tmp): os.unlink(tmp)
    os.symlink(f"{versions}/{version}", tmp)
    os.replace(tmp, f"{launcher_dir}/claude")


install(OLD); point_launcher(OLD)

stub_log = f"{root}/stub.log"; open(stub_log, "w").close()
G = "11111111-1111-1111-1111-111111111111"
NAMES = ["idle", "durable", "busy", "draft", "script"]
IDS = {name: f"33333333-3333-3333-3333-33333333333{i}" for i, name in enumerate(NAMES)}
sock = socket.socket(); sock.bind(("127.0.0.1", 0)); port = sock.getsockname()[1]; sock.close()
stub = subprocess.Popen([sys.executable, "-I", f"{here}/stub_api.py", str(port), stub_log])
time.sleep(0.5)
key = "sk-ant-" + "api03-" + "PLANCHETTESTUBKEY" * 3   # fake, built in pieces so no scanner takes it for a leak
cfg = {
    "hasCompletedOnboarding": True, "theme": "dark", "numStartups": 12, "firstStartTime": "2026-01-01T00:00:00.000Z",
    "customApiKeyResponses": {"approved": [key[-20:]], "rejected": []}, "hasAcknowledgedCostThreshold": True,
    "projects": {work: {"hasTrustDialogAccepted": True, "allowedTools": [], "hasCompletedProjectOnboarding": True,
                        "projectOnboardingSeenCount": 5}},
    "hasResetAutoModeOptInForDefaultOffer": True, "hasSeenAutoDefaultNudge": True, "fullscreenUpsellSeenCount": 10,
    "lastReleaseNotesSeen": "2.1.299", "installMethod": "native", "autoUpdates": False,
}
json.dump(cfg, open(f"{home}/.claude.json", "w")); json.dump(cfg, open(f"{home}/.claude/.claude.json", "w"))
hook = {"type": "command", "command": f"{REPO}/hook/planchette-hook claude"}
events = ["SessionStart", "UserPromptSubmit", "Notification", "PermissionRequest", "PreToolUse", "PostToolUse", "Stop",
          "SubagentStop", "SessionEnd"]   # HookInstaller.events
json.dump({"permissions": {"allow": [], "defaultMode": "default"},
           "hooks": {e: [{"matcher": "*", "hooks": [hook]}] if e in ("PreToolUse", "PostToolUse") else [{"hooks": [hook]}] for e in events}},
          open(f"{home}/.claude/settings.json", "w"))
# Exported in the shell, not passed to one process: the resume line Planchette types later must run
# the same isolated Claude, found through the same PATH - the launcher link that the "update" moves.
env_pairs = {"HOME": home, "CLAUDE_CONFIG_DIR": f"{home}/.claude", "ANTHROPIC_API_KEY": key,
             "ANTHROPIC_BASE_URL": f"http://127.0.0.1:{port}", "DISABLE_AUTOUPDATER": "1", "DISABLE_TELEMETRY": "1",
             "DISABLE_ERROR_REPORTING": "1", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_BUG_COMMAND": "1",
             "NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"}
setup = "export " + " ".join(f"{k}={v}" for k, v in env_pairs.items()) + f' PATH="{launcher_dir}:$PATH"; '
MODEL = "claude-sonnet-4-5"
with open(f"{work}/start.sh", "w") as f: f.write("claude\necho SCRIPT-GOES-ON\n")
commands = {name: setup + "claude" for name in NAMES}
commands["idle"] += f" --model {MODEL}"
commands["script"] = setup + "sh start.sh"

json.dump({"autoUpdateCheck": False, "aiEnabled": False, "language": "en", "durableTerminals": False,
  "groups": [{"id": G, "name": "probe", "sessionIDs": list(IDS.values()), "activeSessionID": IDS["idle"], "active": True, "favorite": False, "color": "none", "viewMode": "tabs"}],
  "sessions": [{"id": i, "groupID": G, "workingDirectory": work, "currentDirectory": work, "durable": name == "durable",
                "startupCommand": commands[name], "resumeClaudeOnRestore": False, "state": "free",
                "stateSince": 780000000, "seen": True, "tags": [], "agentKind": "none", "color": "none"} for name, i in IDS.items()],
  "windows": [{"id": "00000000-0000-0000-0000-0000000000a1", "groupIDs": [G], "selectedGroupID": G, "folders": [], "showsProjectOverview": False}]},
  open(f"{state_dir}/state.json", "w"))
# Not TMUX either: run from a tmux, the plain terminals would look like panes of a tmux of yours.
env = {k: v for k, v in os.environ.items() if not k.startswith(("PLANCHETTE_", "TMUX"))}
env.update(PLANCHETTE_STATE_DIR=state_dir, GHOSTTY_RESOURCES_DIR=RESOURCES)
app = subprocess.Popen([binary], env=env, stdout=open(f"{root}/app.log", "w"), stderr=subprocess.STDOUT, cwd="/")
focus_guard.start(app.pid)
sockpath = None


def rpc(payload, timeout=10):
    c = socket.socket(socket.AF_UNIX); c.settimeout(timeout); c.connect(sockpath)
    c.sendall(json.dumps(payload).encode()); c.shutdown(socket.SHUT_WR)
    b = b""
    while True:
        ch = c.recv(65536)
        if not ch: break
        b += ch
    return json.loads(b)


def screen(name):
    r = rpc({"planchette_request": "session.read", "id": IDS[name], "lines": 45})
    return r["result"]["text"] if r.get("ok") else ""


def session(name):
    r = rpc({"planchette_request": "session.get", "id": IDS[name]})
    return (r.get("result") or {}).get("session") or {}


def idle(text):
    tail = "\n".join([l for l in text.splitlines() if l.strip()][-6:])
    return ("? for shortcuts" in tail or "for shortcuts" in tail or "bypass" in tail or "accept edits" in tail
            or re.search(r"^\s*[>❯]", tail, re.M) is not None) and "esc to interrupt" not in tail


_libproc = ctypes.CDLL("/usr/lib/libproc.dylib")


def executable(pid):
    """The file a process runs, from the kernel (`proc_pidpath`) - what the app reads too."""
    buf = ctypes.create_string_buffer(4096)
    return buf.value.decode() if _libproc.proc_pidpath(pid, buf, 4096) > 0 else ""


def claude_processes():
    """(pid, version, arguments, terminal) of the Claude processes of our install: their file is in the scratch folder."""
    out = subprocess.run(["ps", "-axo", "pid="], capture_output=True, text=True).stdout
    found = []
    for line in out.split():
        path = os.path.realpath(executable(int(line)) or "/")
        if path.startswith(os.path.realpath(versions) + "/"):
            args = argv_of(int(line))
            env = subprocess.run(["ps", "-Eww", "-o", "command=", "-p", line], capture_output=True, text=True).stdout
            m = re.search(r"PLANCHETTE_SESSION=(\S+)", env)
            name = next((n for n, i in IDS.items() if m and i.lower() == m.group(1).lower()), None)
            found.append((int(line), os.path.basename(path), args, name))
    return found


def agent(name):
    """The interactive Claude of a terminal, or None."""
    return next((p for p in claude_processes() if p[3] == name and re.search(r"(^|/)claude( |$)", p[2])), None)


def argv_of(pid):
    return subprocess.run(["ps", "-o", "args=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()


def updates(check=False, timeout=30):
    """agent.updates; with check, start a sweep and wait until its answer is in."""
    if check:
        rpc({"planchette_request": "agent.updates", "check": True})
        end = time.time() + timeout
        while rpc({"planchette_request": "agent.updates"})["result"]["checking"]:
            if time.time() > end: raise SystemExit("the sweep did not land")
            time.sleep(0.2)
    entries = rpc({"planchette_request": "agent.updates"})["result"]["outdated"]
    return {next(n for n, i in IDS.items() if i == e["id"]): e for e in entries}


def until(condition, timeout, step=0.3):
    end = time.time() + timeout
    while time.time() < end:
        value = condition()
        if value: return value
        time.sleep(step)
    return condition()


def shot(name):
    windows = subprocess.run([tool("windows"), str(app.pid)], capture_output=True, text=True).stdout.splitlines()
    best = None
    for line in windows:
        m = re.match(r"(\d+) layer=0 (\d+)x(\d+)", line)
        if m and (best is None or int(m.group(2)) * int(m.group(3)) > best[1]):
            best = (m.group(1), int(m.group(2)) * int(m.group(3)))
    if not best:
        return None
    path = f"{shots}/{name}.png"
    subprocess.run(["screencapture", "-x", "-o", "-l", best[0], path], capture_output=True)
    return path if os.path.exists(path) and os.path.getsize(path) > 0 else None


results = []   # (check, ok)
try:
    for _ in range(80):
        time.sleep(0.25)
        try:
            sockpath = open(f"{state_dir}/socket").read().strip()
            if os.path.exists(sockpath): break
        except OSError: pass

    def check(name, ok):
        results.append((name, bool(ok))); print(f"[{label}] {'ok  ' if ok else 'FAIL'} {time.time()-T0:5.1f}s  {name}", flush=True)

    # 1. every terminal on the old version, with a conversation to resume
    T0 = time.time()
    started = until(lambda: all(session(n).get("agent") == "claude" and idle(screen(n)) for n in NAMES), 60)
    old = {n: agent(n) for n in NAMES}
    check("five Claudes run the old version", started and all(p and p[1] == OLD for p in old.values()))
    for n in NAMES:
        rpc({"planchette_request": "session.prompt", "id": IDS[n], "text": f"Say hello. PROBE-{n}", "force": True})
    replied = until(lambda: all("STUB-REPLY" in screen(n) and session(n).get("state") in ("ready", "free") for n in NAMES), 40)
    check("every terminal has a conversation", replied)
    conversation = {}
    for path in glob.glob(f"{home}/.claude/projects/*/*.jsonl"):
        text = open(path).read()
        for n in NAMES:
            if f"PROBE-{n}" in text: conversation[n] = os.path.basename(path)[:-6]
    check("each with its transcript", len(conversation) == len(NAMES))
    check("nothing is offered before the update", updates(check=True) == {})

    # 2. the "update" lands, one terminal works, one holds a draft
    install(NEW); point_launcher(NEW)
    rpc({"planchette_request": "session.prompt", "id": IDS["draft"], "text": "a half-written", "submit": False})
    rpc({"planchette_request": "session.prompt", "id": IDS["busy"], "text": "SLOW25"})
    until(lambda: session("busy").get("state") == "running", 10)
    found = updates(check=True)
    print(f"[{label}] after the update: {json.dumps(found)}", flush=True)
    check("four terminals are listed, old -> new; the script's is not",
          sorted(found) == sorted(n for n in NAMES if n != "script")
          and all(e["running"] == OLD and e["installed"] == NEW for e in found.values()))
    check("only the busy one waits", {n: e["readiness"] for n, e in found.items() if e["readiness"] != "now"} == {"busy": "when_idle"})
    if sorted(found) != sorted(n for n in NAMES if n != "script"):
        raise SystemExit("the list is wrong; the rest would only time out")
    until(lambda: "a half-written" in screen("draft"), 5)
    print(f"[{label}]   picture (the toolbar button): {shot('1-update-offered')}", flush=True)

    # 3. Restart all
    refused = rpc({"planchette_request": "agent.restart", "id": "nonsense"})
    check("a bad id restarts nothing", not refused.get("ok") and all(e["stage"] == "offered" for e in updates().values()))
    answer = rpc({"planchette_request": "agent.restart"}).get("result") or {}
    check("three go now, the busy one later", len(answer.get("restarting", [])) == 3 and answer.get("when_idle") == [IDS["busy"]])
    if until(lambda: updates().get("idle", {}).get("stage") == "restarting", 15, 0.05):
        r = rpc({"planchette_request": "session.prompt", "id": IDS["idle"], "text": "touch PROMPT-IN-SHELL", "force": True})
        check("a prompt is refused during the restart", not r.get("ok"))
    else:
        check("a prompt is refused during the restart", False)

    def back(n):
        p = agent(n)
        return p if p and p[1] == NEW and idle(screen(n)) else None
    new = {n: until(lambda: back(n), 40) for n in ("idle", "durable")}
    for n, p in new.items():
        check(f"{n}: a new process, the new version, the same conversation",
              p and p[0] != old[n][0] and f"--resume {conversation[n]}" in p[2])
    check("idle: it kept its --model", new["idle"] and f"--model {MODEL}" in new["idle"][2])
    check("draft: held back, untouched", updates().get("draft", {}).get("stage") == "waiting_for_prompt"
          and (agent("draft") or [0])[0] == old["draft"][0] and "a half-written" in screen("draft"))
    print(f"[{label}]   picture: {shot('2-restarted')}", flush=True)
    if "SLOW-DONE" not in screen("busy"):
        check("busy: not touched during its turn", (agent("busy") or [0])[0] == old["busy"][0])
    else:
        check("busy: not touched during its turn (the turn was over too early to tell)", False)
    p = until(lambda: back("busy"), 60)
    check("busy: restarted after its turn", p and f"--resume {conversation['busy']}" in p[2] and "SLOW-DONE" in screen("busy"))
    rpc({"planchette_request": "agent.restart", "id": IDS["draft"], "force": True})
    p = until(lambda: back("draft"), 40)
    check("draft: restarted by force", p and f"--resume {conversation['draft']}" in p[2])

    # 4. the terminals work, and nothing is left
    check("script: its Claude was left alone", (agent("script") or [0])[0] == old["script"][0] and "SCRIPT-GOES-ON" not in screen("script"))
    restarted = [n for n in NAMES if n != "script"]
    for n in restarted:
        rpc({"planchette_request": "session.prompt", "id": IDS[n], "text": f"Once more. AGAIN-{n}"})
    check("the conversations go on in the same transcript", until(lambda: all(
        f"AGAIN-{n}" in open(glob.glob(f"{home}/.claude/projects/*/{conversation[n]}.jsonl")[0]).read() for n in restarted), 30))
    check("no terminal shows an error", until(lambda: all(session(n).get("state") in ("free", "ready") for n in NAMES), 20))
    check("no prompt ran in a shell", not os.path.exists(f"{work}/PROMPT-IN-SHELL"))
    check("nothing is offered after the restart", updates(check=True) == {})
    print(f"[{label}]   picture: {shot('3-after-restart')}", flush=True)
    if not all(ok for _, ok in results):
        for n in NAMES:
            print(f"--- {n}: {session(n).get('state')} {agent(n)}\n" + "\n".join(l for l in screen(n).splitlines() if l.strip())[-700:], flush=True)
        print(open(f"{root}/app.log").read()[-1500:], flush=True)
    print(f"[{label}] RESULT: " + "; ".join(f"{name}: {'ok' if ok else 'FAIL'}" for name, ok in results), flush=True)
finally:
    stub.kill()
    focus_guard.stop()
    app.send_signal(signal.SIGKILL)
    try: app.wait(timeout=10)
    except subprocess.TimeoutExpired: pass
    try: os.unlink(f"/tmp/planchette-{app.pid}.sock")
    except OSError: pass
    # The instance's own tmux server (Durable.serverName): planchette-<first 4 bytes of the hash>.
    server = "planchette-" + hashlib.sha256(state_dir.encode()).digest()[:4].hex()
    subprocess.run([shutil.which("tmux") or "/opt/homebrew/bin/tmux", "-L", server, "kill-server"], capture_output=True)
    subprocess.run(["pkill", "-f", f"{root}/"], capture_output=True)
    for pid, *_ in claude_processes():   # our install only: its path is in the scratch folder
        try: os.kill(pid, signal.SIGKILL)
        except OSError: pass
    files_guard.report(label)
