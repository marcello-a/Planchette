"""Records the clips for the website, the README and the demo video from the real app.

usage: media.py <binary> <scratch-folder> [clip ...]     (run through with_displays.sh)
clips: hero notepad search restore                       (default: all)

Then `media_render.py <scratch-folder>` turns them into the finished media (see there).

Every clip starts its own ISOLATED instance (PLANCHETTE_STATE_DIR) on one made-up workspace —
nothing of yours is in it — and records its window with tools/winrec.swift (ScreenCaptureKit,
60 fps, the pointer in it). The app is driven the way daily use drives it: the agents are small
zsh scripts that print what an agent prints (their timers tick), their states come from the hook
events an agent sends through the app's socket, and the shortcuts are real key presses.

For each clip it writes <scratch>/raw/<clip>.mov and <clip>.json: the marks (seconds after the
first frame at which each beat happened), the rectangles of what the camera frames (window points,
read from the accessibility tree: row:<project>, panel, terminal, pad, switcher), and the window's
shape (a screenshot's alpha) that cuts its rounded corners.

Safety and needs
- The instance takes the keyboard and the front: do not use the machine while it runs (about two
  minutes). The focus goes back to the app you had in front at the end.
- The restore clip uses durable terminals: they run in the instance's own tmux server
  (`planchette-<hash of its state folder>`), never in yours, and that server is stopped at the end.
- A favorite project that asks posts one macOS banner (the recording does not show it).
- The terminal that runs this needs Screen Recording and Accessibility. A terminal inside a durable
  (tmux) Planchette terminal does not get the app's permissions: run it in one that is not durable.
"""
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import screenshots as shots
from perf_common import RESOURCES, UserFilesGuard, scratch_root, system_events_process, tool

WINDOW = (1440, 900)            # a fallback only: the real size is shots.golden_frame()
TMUX = shutil.which("tmux") or "/opt/homebrew/bin/tmux"
ESC = "\x1b["
B, R, D = ESC + "1m", ESC + "0m", ESC + "2m"
GREEN, RED, BLUE, MAGENTA, CYAN = (ESC + f"{n}m" for n in (32, 31, 34, 35, 36))


# ---- the workspace -------------------------------------------------------------------------------

# name, folder, favorite, branch, tab summary (short: a row is narrow), task, agent
PROJECTS = [
    ("web-app", "Product", True, "shop-1418-cart-summary", "Split CartSummary",
     "Split CartSummary into its own component", True),
    ("ios-app", "Product", False, "shop-1425-express-checkout", "Express checkout button",
     "Add the express checkout button", True),
    ("api", "Product", False, "shop-1432-rate-limiter", "Fix rate limiter window",
     "Make the rate limiter reset per key", True),
    ("design-system", "Product", False, "ds-210-spacing-tokens", "Rename spacing tokens",
     "Rename the spacing tokens to the new scale", True),
    ("infra", "Platform", False, "ops-77-cdn-warmup", "Warm CDN after deploy",
     "Warm the CDN cache after each deploy", True),
    ("docs", "Platform", False, "main", "Docs", None, False),
]


def tool_line(name, argument, note=None):
    line = f"  {B}{name}{R}({argument})"
    return line + (f"\n    {D}⎿  {note}{R}" if note else "")


HEADERS = {
    "web-app": [f"{B}● Splitting CartSummary into its own component.{R}", "",
                tool_line("Read", "src/cart/CartSummary.tsx"),
                tool_line("Update", "src/cart/CartSummary.tsx", "+38 −71 lines"),
                tool_line("Write", "src/cart/useCartTotals.ts", "64 lines"), ""],
    "ios-app": [f"{B}● Adding the express checkout button.{R}", "",
                tool_line("Read", "App/Checkout/CheckoutView.swift"),
                tool_line("Update", "App/Checkout/CheckoutView.swift", "+52 −4 lines"),
                tool_line("Write", "AppTests/ExpressCheckoutTests.swift", "88 lines"), ""],
    "infra": [f"{B}● Warming the CDN after the deploy.{R}", "",
              tool_line("Read", "deploy/cdn/warmup.ts"),
              tool_line("Bash", "npm run cdn:list -- --changed", "412 paths changed"), ""],
}

STATIC = {
    "api": "\n".join([f"{D}$ npm test -- rate-limit{R}", "",
                      f"{RED}{B} FAIL {R} src/rateLimit.test.ts",
                      f"  {RED}●{R} resets the window per key", "",
                      f"    Expected: {GREEN}0{R}", f"    Received: {RED}3{R}", "",
                      f"Tests: {RED}2 failed{R}, {GREEN}118 passed{R}"]),
    "design-system": "\n".join([f"{B}● Done. The spacing tokens use the new scale.{R}", "",
                                "  Changes",
                                f"    tokens/spacing.ts        {GREEN}+42{R} {RED}−42{R}",
                                f"    docs/tokens.md           {GREEN}+18{R} {RED}−9{R}", "",
                                f"  {GREEN}All 214 tests pass.{R}"]),
    "docs": "\n".join([f"{D}$ git log --oneline -4{R}",
                       f"{CYAN}d663b8a{R} Document the rate limits",
                       f"{CYAN}fbeb8ec{R} Add the checkout guide",
                       f"{CYAN}4d98621{R} Fix the sidebar links",
                       f"{CYAN}09ac7e1{R} Initial commit"]),
}

ASK_BOX = shots.box([f"Run {B}npm run e2e{R}?",
                     f"{BLUE}❯ 1. Yes{R}",
                     "  2. Yes, and don't ask again",
                     "  3. No, tell Claude why"], width=30)


def workspace(root, selected, durable=False):
    """state.json for the workspace, and the folder of each project (a git repository on its
    branch, so the rows show it)."""
    code = os.path.join(root, "code")
    groups, sessions, folder_ids, dirs = [], [], {}, {}
    git = ["git", "-c", "core.hooksPath=/dev/null", "-c", "user.name=Demo", "-c", "user.email=demo@example.test"]
    for index, (name, folder, favorite, branch, summary, task, agent) in enumerate(PROJECTS):
        gid = f"11111111-0000-0000-0000-{index:012d}"
        sid = f"22222222-0000-0000-{index:04d}-000000000000"
        directory = os.path.join(code, name)
        os.makedirs(directory, exist_ok=True)
        subprocess.run([*git, "init", "-q", "-b", branch, directory], capture_output=True)
        subprocess.run([*git, "-C", directory, "commit", "-q", "--allow-empty", "-m", "Initial commit"],
                       capture_output=True)
        dirs[name] = (sid, directory)
        sessions.append({
            "id": sid, "groupID": gid, "workingDirectory": directory, "currentDirectory": directory,
            "durable": durable, "resumeClaudeOnRestore": False, "state": "free", "stateSince": shots.ago(300),
            "seen": True, "tags": [], "agentKind": "claude" if agent else "none", "color": "none",
            "aiSummary": summary, **({"currentTask": task, "firstTask": task} if task else {}),
        })
        groups.append({"id": gid, "name": name, "sessionIDs": [sid], "activeSessionID": sid, "active": True,
                       "favorite": favorite, "color": "none", "viewMode": "tabs"})
        folder_ids.setdefault(folder, []).append(gid)
    folders = [{"id": f"33333333-0000-0000-0000-{n:012d}", "name": name, "color": "none", "collapsed": False,
                "groupIDs": ids} for n, (name, ids) in enumerate(folder_ids.items())]
    state = {
        "autoUpdateCheck": False, "aiEnabled": False, "language": "en", "durableTerminals": durable,
        "appearance": "dark",
        "onboarding": {"welcomeSeen": True, "lastLaunchedVersion": "0.0.0", "durablePromptHidden": True},
        "groups": groups, "sessions": sessions,
        "windows": [{"id": "00000000-0000-0000-0000-0000000000a1", "groupIDs": [g["id"] for g in groups],
                     "selectedGroupID": next(g["id"] for g in groups if g["name"] == selected),
                     "folders": folders, "showsProjectOverview": False}],
    }
    return state, dirs


# ---- what the agents print ------------------------------------------------------------------------

def pause(seconds):
    """zsh: wait without starting a process: on a busy Mac a `sleep` can take seconds to start, and
    the agent's timer stands still."""
    return f"zselect -t {round(seconds * 100)}"


def tick(label, until=None, start=8, step=1.0, color=MAGENTA):
    """zsh: a status line whose timer counts up, until a file exists (or for ever)."""
    cond = f"[ ! -e {until} ]" if until else "true"
    return (f"s={start}; while {cond}; do printf '\\r{color}✻ {label}{R} {D}(%ds){R}\\e[K' $s; "
            f"{pause(step)}; s=$((s+1)); done; printf '\\r\\e[K'")


def counter(label, first, last, step, until=None):
    """zsh: '<label> N of LAST' counting up every `step` seconds, then holding."""
    cond = f" && [ ! -e {until} ]" if until else ""
    return (f"n={first}; while [ $n -le {last} ]{cond}; do printf '\\r{MAGENTA}✻ {label}{R} %d of {last} specs\\e[K' $n; "
            f"{pause(step)}; n=$((n+1)); done")


def script(path, lines):
    with open(path, "w") as handle:
        # The cursor hidden, as an agent's screen has none; echo stays on (with it off, the
        # terminal shows a lock at the cursor, its sign for a password prompt).
        # In a durable terminal, tmux keeps what `clear` wiped as scrollback, and a restore shows
        # it again: the command line that started this script, with its temporary path. Only the
        # pane's own server is asked ($TMUX), never a tmux server of the user.
        handle.write("zmodload zsh/zselect\nprintf '\\e[?25l'\n"
                     "[ -n \"$TMUX\" ] && [ -n \"$TMUX_PANE\" ] && tmux clear-history -t \"$TMUX_PANE\"\n"
                     + "\n".join(lines) + "\nsleep 86400\n")
    return path


def say(text):
    """zsh: print text with its colours, as is."""
    escaped = text.replace("\\", "\\\\").replace("'", "'\\''").replace("\x1b", "\\e")
    return f"printf '%b\\n' '{escaped}'"


# ---- one instance ---------------------------------------------------------------------------------

class Instance:
    """An isolated Planchette on the workspace, driven through its socket and the keyboard."""

    def __init__(self, exe, root, selected, args=(), durable=False):
        self.root, self.exe, self.args = root, exe, list(args)
        self.state_dir = os.path.join(root, "state")
        os.makedirs(self.state_dir, exist_ok=True)
        zdot = os.path.join(root, "zdot")
        os.makedirs(zdot, exist_ok=True)
        with open(os.path.join(zdot, ".zshrc"), "w") as handle:
            handle.write("PROMPT='%F{blue}%1~%f %F{magenta}❯%f '\nunset HISTFILE\nunsetopt BEEP\n")
        self.state, self.dirs = workspace(root, selected, durable)
        self.durable = durable
        with open(os.path.join(self.state_dir, "state.json"), "w") as handle:
            json.dump(self.state, handle)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("PLANCHETTE_")}
        self.env.update(PLANCHETTE_STATE_DIR=self.state_dir, GHOSTTY_RESOURCES_DIR=RESOURCES, ZDOTDIR=zdot,
                        KEEP_POINTER="1")
        self.app = None

    def sid(self, project):
        return self.dirs[project][0]

    def launch(self, wait=8.0):
        self.app = subprocess.Popen([self.exe, "-ApplePersistenceIgnoreState", "YES", *self.args], env=self.env,
                                    stdout=open(os.path.join(self.root, f"app-{time.time():.0f}.log"), "w"),
                                    stderr=subprocess.STDOUT, cwd="/")
        time.sleep(wait)
        self.size_window()
        return self

    def size_window(self):
        """The window to its golden frame. A size written to the preferences before the launch is
        not taken (the SwiftUI window restores its own), so it is set once the window is there."""
        frame = shots.golden_frame()
        if not frame:
            return
        x, y, w, h = frame
        target = f'{system_events_process(self.app.pid)}'
        for _ in range(3):
            subprocess.run(["osascript", "-e", f'tell application "System Events" to tell {target} to '
                            f'set position of window 1 to {{{x}, {y}}}', "-e",
                            f'tell application "System Events" to tell {target} to set size of window 1 to {{{w}, {h}}}'],
                           capture_output=True)
            time.sleep(0.8)
            win = self.window()
            if win and abs(win["w"] - w) <= 2 and abs(win["h"] - h) <= 2:
                return
        print(f"[media] the window did not take {w}x{h}: {win and (win['w'], win['h'])}", flush=True)

    def request(self, payload, timeout=10):
        path = open(os.path.join(self.state_dir, "socket")).read().strip()
        return shots.request(path, payload, timeout)

    def hook(self, project, name, **fields):
        sid = self.sid(project)
        event = {"hook_event_name": name, "session_id": "demo-" + sid, **fields}
        try:
            self.request({"planchette_session": sid, "agent": "claude", "event": event}, timeout=5)
        except OSError:
            pass

    def screen(self, project, lines=8):
        reply = self.request({"planchette_request": "session.read", "id": self.sid(project), "lines": lines})
        return (reply.get("result") or {}).get("text", "") if reply.get("ok") else ""

    def run(self, project, command):
        """Type a command into a terminal once its shell shows a prompt."""
        end = time.time() + 30
        while time.time() < end and "❯" not in self.screen(project):
            time.sleep(0.3)
        self.request({"planchette_request": "session.prompt", "id": self.sid(project), "text": command, "force": True})
        time.sleep(0.2)

    def start_agents(self, overrides=None):
        """Every terminal gets its script: the agents tick, `api` fails, `design-system` is done,
        `docs` is a shell. `overrides` maps a project to its own list of script lines."""
        overrides = overrides or {}
        for name, *_rest in PROJECTS:
            sid, directory = self.dirs[name]
            path = os.path.join(directory, ".agent.zsh")
            if name in overrides:
                self.run(name, f"clear; zsh {script(path, overrides[name])}")
            elif name in HEADERS:
                self.run(name, f"clear; zsh {script(path, [say(chr(10).join(HEADERS[name])), tick(TICKS[name])])}")
            elif name == "api":
                self.run(name, f"clear; {say(STATIC['api'])}; false")
            else:
                self.run(name, f"clear; {say(STATIC[name])}")
        time.sleep(1.2)
        for name, _folder, _fav, _branch, _summary, task, agent in PROJECTS:
            if name in HEADERS or name in overrides:
                self.hook(name, "UserPromptSubmit", prompt=task)
            elif name == "docs":
                self.hook(name, "SessionStart", source="startup")
        time.sleep(1.0)

    def front(self, settle=1.0):
        proc = system_events_process(self.app.pid)
        subprocess.run(["osascript", "-e", f'tell application "System Events" to set frontmost of {proc} to true'],
                       capture_output=True)
        time.sleep(settle)

    def window(self):
        found = shots.windows(self.app.pid)
        return max(found, key=lambda w: w["w"] * w["h"]) if found else None

    def ax(self):
        out = subprocess.run([tool("axtree"), str(self.app.pid)], capture_output=True, text=True).stdout
        elements = []
        for line in out.splitlines():
            try:
                elements.append(json.loads(line))
            except ValueError:
                pass
        return elements

    def rects(self):
        """What the camera frames, in points from the window's top left corner."""
        elements = self.ax()
        windows = [e for e in elements if e["role"] == "AXWindow" and e.get("sub") == "AXStandardWindow"]
        if not windows:
            return {}
        win = max(windows, key=lambda e: e["w"] * e["h"])
        ox, oy = win["x"], win["y"]
        rel = lambda e: [round(e["x"] - ox, 1), round(e["y"] - oy, 1), round(e["w"], 1), round(e["h"], 1)]
        found = {"window": [0, 0, win["w"], win["h"]]}
        sidebar = next((e for e in elements if e["role"] == "AXOutline" and e.get("desc") == "Sidebar"), None)
        if sidebar:
            found["sidebar"] = rel(sidebar)
        # Project rows: the outline's rows, named by the text inside them.
        for i, e in enumerate(elements):
            if e["role"] != "AXRow" or e["h"] <= 0:
                continue
            texts = []
            for child in elements[i + 1:]:
                if child["d"] <= e["d"]:
                    break
                texts += [child.get("title", ""), child.get("desc", ""), str(child.get("value", ""))]
            for name, *_ in PROJECTS:
                key = f"row:{name}"
                if key not in found and any(t == name or t.startswith(name + " ") or t.startswith(name + ",")
                                            for t in texts):
                    found[key] = rel(e)
        # Rows the names did not find: the project rows come in workspace order, after the folders'.
        folders = {folder for _n, folder, *_ in PROJECTS}
        rows = []
        for i, e in enumerate(elements):
            if e["role"] != "AXRow" or e["h"] <= 0:
                continue
            texts = set()
            for child in elements[i + 1:]:
                if child["d"] <= e["d"]:
                    break
                texts |= {child.get("title", ""), child.get("desc", ""), str(child.get("value", ""))}
            if not texts & folders:
                rows.append(e)
        if len(rows) >= len(PROJECTS):
            for (name, *_), e in zip(PROJECTS, rows):
                found.setdefault(f"row:{name}", rel(e))
        right = [e for e in elements if e["role"] == "AXScrollArea" and e["x"] - ox > win["w"] * 0.6 and e["w"] < 480]
        if right:
            panel = max(right, key=lambda e: e["h"])
            found["panel"] = rel(panel)
            found["panel:first"] = [found["panel"][0], found["panel"][1], found["panel"][2], 110]
        hosts = [e for e in elements if e["role"] == "AXGroup" and e.get("sub") == "AXHostingView" and e["w"] < win["w"] - 10
                 and e["x"] - ox > 100]
        if hosts:
            main = rel(max(hosts, key=lambda e: e["w"] * e["h"]))
            x0, y0, w, h = main
            x1 = found["panel"][0] - 12 if "panel" in found else x0 + w
            pads = [e for e in elements if e["role"] == "AXTextArea" and e["x"] - ox > x0 and e["w"] > 150]
            if pads:
                pad = rel(max(pads, key=lambda e: e["w"] * e["h"]))
                found["pad"] = pad
                x1 = min(x1, pad[0] - 8)
            found["terminal"] = [x0, y0 + 44, x1 - x0, h - 44]
        sheets = [e for e in elements if e["role"] in ("AXSheet", "AXWindow") and e is not win and e["w"] > 200]
        if sheets:
            found["switcher"] = rel(max(sheets, key=lambda e: e["w"] * e["h"]))
        return found

    def mask(self, out):
        """The window's shape: a screenshot's alpha (screencapture keeps the rounded corners)."""
        w = self.window()
        shot = out + ".shot.png"
        subprocess.run(["screencapture", "-x", "-o", "-l", str(w["id"]), shot], capture_output=True)
        if os.path.exists(shot):
            subprocess.run(["magick", shot, "-alpha", "extract", out], capture_output=True)
            os.unlink(shot)
        return out if os.path.exists(out) else None

    def key(self, name, *mods):
        subprocess.run([tool("inputs"), "key", name, *mods], env=self.env, capture_output=True)

    def type(self, text, pause=0.0):
        """Type text: lower case runs in one go, an upper case letter with Shift (the typing tool
        cannot shift a letter of its fixed table)."""
        run = ""
        for char in text + "\0":
            if char.isupper() or char == "\0" or pause:
                if run:
                    subprocess.run([tool("inputs"), "type", run], env=self.env, capture_output=True)
                    run = ""
                if char.isupper():
                    self.key(char.lower(), "shift")
                elif pause and char != "\0":
                    subprocess.run([tool("inputs"), "type", char], env=self.env, capture_output=True)
                if pause:
                    time.sleep(pause)
            else:
                run += char

    def park_pointer(self):
        w = subprocess.run(["osascript", "-e", f'tell application "System Events" to tell '
                            f'{system_events_process(self.app.pid)} to get {{position, size}} of window 1'],
                           capture_output=True, text=True).stdout.replace(" ", "").split(",")
        if len(w) == 4:
            x, y, width, height = (int(v) for v in w)
            subprocess.run([tool("inputs"), "move", str(x + width + 80), str(y + height // 2)],
                           env=self.env, capture_output=True)

    def quit(self):
        """⌘Q; a 'quit while running' question is answered with its first button."""
        self.key("q", "cmd")
        for _ in range(10):
            time.sleep(0.4)
            if self.app.poll() is not None:
                return
        self.key("return")
        try:
            self.app.wait(timeout=12)
        except subprocess.TimeoutExpired:
            self.kill()

    def kill(self):
        if self.app and self.app.poll() is None:
            self.app.send_signal(signal.SIGKILL)
            try:
                self.app.wait(timeout=10)
            except subprocess.TimeoutExpired:
                pass
        if self.app:
            try:
                os.unlink(f"/tmp/planchette-{self.app.pid}.sock")
            except OSError:
                pass

    def stop_tmux(self):
        """The instance's own tmux server (Durable.serverName): planchette-<first 4 bytes of the
        SHA-256 of its state folder>. Never the plain `planchette` one."""
        for path in {self.state_dir, os.path.realpath(self.state_dir)}:
            name = "planchette-" + hashlib.sha256(path.encode()).hexdigest()[:8]
            subprocess.run([TMUX, "-L", name, "kill-server"], capture_output=True)


TICKS = {"web-app": "Splitting CartSummary…", "ios-app": "Running the checkout tests…",
         "infra": "Warming 412 paths…"}


class Recording:
    """tools/winrec on one window, with a log of marks."""

    def __init__(self, inst, raw, log=None):
        self.inst, self.raw = inst, raw
        self.marks = {}
        w = inst.window()
        self.log = log or {"window": [WINDOW[0], WINDOW[1]], "scale": 2, "rects": {}}
        self.proc = subprocess.Popen([tool("winrec"), str(w["id"]), raw, "60"], stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE, text=True)
        line = self.proc.stdout.readline().strip()
        if line != "recording":
            self.proc.kill()
            raise SystemExit(f"winrec did not start: {line} {self.proc.stderr.read().strip()}")
        self.started = time.time()

    def at(self, seconds):
        delay = self.started + seconds - time.time()
        if delay > 0:
            time.sleep(delay)

    def mark(self, name):
        self.marks[name] = round(time.time() - self.started, 3)

    def rects(self, *names):
        """Read the rectangles now (only the named ones, if names are given) into the log."""
        found = self.inst.rects()
        for key, value in found.items():
            if not names or key in names or any(key.startswith(n) for n in names):
                self.log["rects"][key] = value

    def stop(self):
        self.mark("end")
        self.proc.send_signal(signal.SIGINT)
        out, err = self.proc.communicate(timeout=30)
        if self.proc.returncode != 0:
            raise SystemExit(f"winrec failed: {err.strip()}")
        probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                                "stream=width", "-of", "csv=p=0", self.raw], capture_output=True, text=True)
        try:
            self.log["scale"] = round(int(probe.stdout.strip()) / self.log["window"][0], 3)
        except ValueError:
            pass
        self.save()
        return self.raw

    def save(self):
        self.log["marks"] = self.marks
        with open(self.raw[:-4] + ".json", "w") as handle:
            json.dump(self.log, handle, indent=1)


def begin(inst, raw):
    """Front, pointer away, the layout and the window's shape read, recording."""
    inst.front()
    inst.park_pointer()
    w = inst.window()
    log = {"window": [w["w"], w["h"]], "scale": 2, "rects": inst.rects()}
    mask = inst.mask(raw[:-4] + "-mask.png")
    if mask:
        log["mask"] = os.path.basename(mask)
    return Recording(inst, raw, log)


# ---- the clips -------------------------------------------------------------------------------------

def hero(exe, root, raw):
    """ios-app finishes; web-app asks; ⌘⇧. jumps there; Return answers; it works again. ⌘⇧, goes on
    to the next active one (api, whose tests fail), ⌘⇧- back to web-app."""
    inst = Instance(exe, root, selected="infra", args=("-inboxShown", "YES")).launch()
    try:
        d = inst.dirs["web-app"][1]
        go_ask, go_done = os.path.join(root, "go-ask"), os.path.join(root, "go-done")
        web = [say("\n".join(HEADERS["web-app"])), tick(TICKS["web-app"], until=go_ask),
               say(f"{B}● Next: the e2e suite.{R}\n"), say(ASK_BOX), "read -s -k1",
               "printf '\\e[6A\\e[J'", say(tool_line("Bash", "npm run e2e")),
               counter("e2e", 1, 52, 0.45)]
        ios = [say("\n".join(HEADERS["ios-app"])), tick(TICKS["ios-app"], until=go_done),
               say(f"{B}● Done. The express checkout ships behind a flag.{R}\n\n  {GREEN}All 61 tests pass.{R}")]
        inst.start_agents({"web-app": web, "ios-app": ios})
        rec = begin(inst, raw)
        rec.mark("start")
        rec.at(3.0)
        open(go_done, "w").close()
        inst.hook("ios-app", "Stop")
        rec.mark("done")
        rec.at(5.5)
        open(go_ask, "w").close()
        # The question first, then its event, as an agent does it: over a screen that still shows
        # the working line the app takes the question for answered.
        rec.at(6.6)
        inst.hook("web-app", "Notification", message="Claude needs your permission to use Bash")
        rec.mark("ask")
        rec.at(9.0)
        inst.key(".", "cmd", "shift")
        rec.mark("jump")
        rec.at(11.5)
        inst.key("return")
        inst.hook("web-app", "PreToolUse", tool_name="Bash", tool_input={"command": "npm run e2e"})
        rec.mark("answer")
        rec.at(14.6)
        inst.key(",", "cmd", "shift")
        rec.mark("next")
        rec.at(17.2)
        inst.key("-", "cmd", "shift")
        rec.mark("back")
        rec.at(19.8)
        # A key or an event that came late: the camera would show a beat that is not there.
        plan = {"done": 3.0, "ask": 6.6, "jump": 9.0, "answer": 11.5, "next": 14.6, "back": 17.2}
        late = {name: at for name, at in rec.marks.items() if name in plan and at - plan[name] > 0.7}
        path = rec.stop()
        if late:
            raise SystemExit(f"the Mac was too busy, record it again: {late} (planned {plan})")
        return path
    finally:
        inst.kill()


def notepad(exe, root, raw):
    """⌘J opens the pad with two prompts; a third is typed; the agent finishes; the first is sent."""
    inst = Instance(exe, root, selected="web-app", args=("-inboxShown", "NO"))
    sid = inst.sid("web-app")
    for s in inst.state["sessions"]:
        if s["id"] == sid:
            s["notepad"] = "Add a test for useCartTotals\n\nCheck the cart on a small phone"
    inst.state["notepad"] = {"openTerminals": [], "width": 440}
    with open(os.path.join(inst.state_dir, "state.json"), "w") as handle:
        json.dump(inst.state, handle)
    inst.launch()
    try:
        go = os.path.join(root, "go-done")
        web = [say("\n".join(HEADERS["web-app"])), tick(TICKS["web-app"], until=go, start=21),
               say(f"{B}● Done. CartSummary is split; the totals live in useCartTotals.{R}"),
               "print; while read -r l; do print; print -P \"%B●%b Writing the test for it.\"; print; done"]
        inst.start_agents({"web-app": web})
        rec = begin(inst, raw)
        rec.mark("start")
        rec.at(1.0)
        inst.key("j", "cmd")
        rec.mark("open")
        time.sleep(0.8)
        rec.rects("pad", "terminal")
        rec.at(2.2)
        inst.key("down", "cmd")
        inst.key("return")
        inst.key("return")
        for word in ("Update ", "the ", "changelog"):      # a word a call: ~0.3 s each, like a person
            inst.type(word)
            time.sleep(0.12)
        rec.mark("typed")
        rec.at(7.0)
        open(go, "w").close()
        inst.hook("web-app", "Stop")
        rec.mark("done")
        rec.at(8.6)
        inst.key("up", "cmd")
        rec.at(9.4)
        inst.key("return", "cmd")
        inst.hook("web-app", "UserPromptSubmit", prompt="Add a test for useCartTotals")
        rec.mark("send")
        rec.at(13.0)
        return rec.stop()
    finally:
        inst.kill()


def search(exe, root, raw):
    """⌘K, 'rate', Return: the failing api terminal comes to the front."""
    inst = Instance(exe, root, selected="web-app", args=("-inboxShown", "YES")).launch()
    try:
        inst.start_agents()
        rec = begin(inst, raw)
        rec.mark("start")
        rec.at(1.0)
        inst.key("k", "cmd")
        rec.mark("open")
        time.sleep(0.5)
        rec.rects("switcher")
        rec.at(1.8)
        inst.type("rate", pause=0.22)
        rec.mark("typed")
        rec.at(4.2)
        inst.key("return")
        rec.mark("jump")
        rec.at(7.0)
        return rec.stop()
    finally:
        inst.kill()


def restore(exe, root, raw):
    """Durable terminals: the e2e run counts on while the app is closed. Two parts: -a before ⌘Q,
    -b from the first frame of the next launch."""
    inst = Instance(exe, root, selected="web-app", args=("-inboxShown", "YES"), durable=True).launch(wait=9)
    base = raw[:-4]
    try:
        web = [say("\n".join(HEADERS["web-app"])), say(tool_line("Bash", "npm run e2e")),
               counter("e2e", 1, 52, 0.5)]
        inst.start_agents({"web-app": web})
        # Let the counter reach the teens before the camera rolls.
        time.sleep(4.0)
        rec = begin(inst, base + "-a.mov")
        rec.mark("start")
        rec.at(3.2)
        rec.mark("quit")
        rec.stop()
        inst.quit()
        time.sleep(3.0)
        inst.launch(wait=0.1)
        for _ in range(80):
            if inst.window():
                break
            time.sleep(0.05)
        w = inst.window()
        rec = Recording(inst, base + "-b.mov", {"window": [w["w"], w["h"]], "scale": 2, "rects": {}})
        rec.mark("start")
        inst.front(settle=0.2)
        rec.at(5.0)
        rec.stop()
        # Only now: reading the layout takes seconds on a busy Mac, and the clip would run on.
        rec.rects()
        mask = inst.mask(base + "-b-mask.png")
        if mask:
            rec.log["mask"] = os.path.basename(mask)
        rec.save()
        return base + "-b.mov"
    finally:
        inst.kill()
        inst.stop_tmux()


CLIPS = {"hero": hero, "notepad": notepad, "search": search, "restore": restore}


def frontmost_pid():
    out = subprocess.run(["osascript", "-e", 'tell application "System Events" to get unix id of first process '
                          'whose frontmost is true'], capture_output=True, text=True).stdout.strip()
    return int(out) if out.isdigit() else None


def main():
    args = sys.argv[1:]
    if len(args) < 2:
        raise SystemExit(__doc__)
    binary = os.path.abspath(args.pop(0))
    root = scratch_root(args.pop(0))
    wanted = args or list(CLIPS)
    unknown = [w for w in wanted if w not in CLIPS]
    if unknown:
        raise SystemExit(f"unknown clip: {', '.join(unknown)} (known: {', '.join(CLIPS)})")
    raw_dir = os.path.join(root, "raw")
    os.makedirs(raw_dir, exist_ok=True)
    user = frontmost_pid()
    files = UserFilesGuard()
    holder = os.path.realpath(tempfile.mkdtemp(prefix="plt-media-app-"))
    try:
        exe = shots.make_app(binary, holder)
        for name in wanted:
            scene_root = os.path.realpath(tempfile.mkdtemp(prefix=f"plt-media-{name}-"))
            try:
                CLIPS[name](exe, scene_root, os.path.join(raw_dir, f"{name}.mov"))
                print(f"recorded {name}", flush=True)
            except SystemExit as error:
                print(f"{name}: {error}", flush=True)
            finally:
                subprocess.run(["pkill", "-f", f"{scene_root}/"], capture_output=True)
                shutil.rmtree(scene_root, ignore_errors=True)
    finally:
        shutil.rmtree(holder, ignore_errors=True)
        shots.forget_wrapper()
        files.report("media")
        if user:
            subprocess.run(["osascript", "-e", 'tell application "System Events" to set frontmost of '
                            f"(first process whose unix id is {user}) to true"], capture_output=True)


if __name__ == "__main__":
    main()
