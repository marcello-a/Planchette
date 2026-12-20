"""Records `hints/jump.gif`, the picture of the ⌘⇧K hint (FeatureHint.jumpToWaiting).

usage: jump_hint.py <binary> <scratch-folder>          (run through with_displays.sh)
       HINT_GIF_OUT=hints/jump.gif writes the GIF; without it only the frames are taken.

Not a check: a picture. It reuses media.py's made-up workspace (nothing of yours is in it): an
ISOLATED instance (PLANCHETTE_STATE_DIR) whose agents are small zsh scripts and whose states come
from hook events sent through the instance's own socket. You are in `infra`; `web-app`, another
project, asks; ⌘⇧K is pressed (a real key press, sent only while the instance is in front) and
`web-app` comes to the front with its question. Three window shots, captioned like jira.gif.

Do not use the machine while it runs (about half a minute): it waits until nobody touched the
keyboard or the pointer for 30 s, and stops when another app is in front before the key press.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import media
import screenshots as shots
from perf_common import UserFilesGuard, scratch_root, wait_until_idle

STEPS = [
    # (frame, caption, seconds)
    ("working", "Your agents work in other projects", 1.6),
    ("asks", "One of them asks you something", 2.0),
    ("jump", "⌘⇧K takes you straight there", 2.8),
]

FONT = "/System/Library/Fonts/SFNS.ttf"


def shoot(inst, shots_dir, name):
    win = inst.window()
    if win is None:
        raise SystemExit(f"no window of the instance (pid {inst.app.pid}) for {name}: did it start?")
    path = f"{shots_dir}/{name}.png"
    # A picture left by an earlier run must not pass for this one.
    if os.path.exists(path):
        os.unlink(path)
    done = subprocess.run(["screencapture", "-x", "-o", "-l", str(win["id"]), path], capture_output=True, text=True)
    if done.returncode != 0 or not os.path.exists(path):
        raise SystemExit(f"no picture of the window for {name} (screencapture {done.returncode}: "
                         f"{done.stderr.strip()}): does this terminal have Screen Recording?")
    return path


def session(inst, project):
    """The terminal as the instance's control API reports it (session.get)."""
    try:
        reply = inst.request({"planchette_request": "session.get", "id": inst.sid(project)}, timeout=5)
    except (OSError, ValueError) as error:
        raise SystemExit(f"the instance's socket did not answer session.get for {project}: {error}")
    if not reply.get("ok"):
        raise SystemExit(f"session.get for {project} failed: {reply.get('error') or reply}")
    return (reply.get("result") or {}).get("session") or {}


def selected_group(inst):
    """The project the instance's window shows, from its saved workspace. The control API does not
    report the selection; select(session:) changes it and the debounced save (1 s quiet, 10 s at
    most) writes it to state.json."""
    try:
        with open(os.path.join(inst.state_dir, "state.json")) as handle:
            windows = json.load(handle).get("windows") or []
    except (OSError, ValueError):
        return None
    return windows[0].get("selectedGroupID") if windows else None


def wait_for(check, seconds):
    end = time.time() + seconds
    while True:
        if check():
            return True
        if time.time() >= end:
            return False
        time.sleep(0.3)


def record(exe, root, shots_dir):
    inst = media.Instance(exe, root, selected="infra", args=("-inboxShown", "YES"))
    try:
        # Inside the try: a launch that fails after the app started (the window sizing, Ctrl+C in
        # its wait) must still kill the app.
        inst.launch()
        go_ask = os.path.join(root, "go-ask")
        web = [media.say("\n".join(media.HEADERS["web-app"])), media.tick(media.TICKS["web-app"], until=go_ask),
               media.say(f"{media.B}● Next: the e2e suite.{media.R}\n"), media.say(media.ASK_BOX), "read -s -k1"]
        inst.start_agents({"web-app": web})
        inst.front(settle=1.5)
        inst.park_pointer()
        time.sleep(2.0)
        shoot(inst, shots_dir, "working")

        open(go_ask, "w").close()
        inst.hook("web-app", "Notification", message="Claude needs your permission to use Bash")
        # inst.hook ignores a socket error: the instance's own answer says whether the question landed.
        if not wait_for(lambda: session(inst, "web-app").get("state") == "waiting", 5):
            raise SystemExit(f"web-app is not waiting after the Notification hook "
                             f"(state {session(inst, 'web-app').get('state')!r}): not recording a jump to nothing")
        time.sleep(2.0)
        shoot(inst, shots_dir, "asks")

        web_group = session(inst, "web-app").get("project_id")
        if not web_group:
            raise SystemExit("session.get reports no project for web-app")
        if selected_group(inst) == web_group:
            raise SystemExit("web-app is already the selected project before ⌘⇧K: the picture would show no jump")

        # A key press goes to the app in front: never send it to somebody else's.
        if media.frontmost_pid() != inst.app.pid:
            inst.front(settle=1.2)
            if media.frontmost_pid() != inst.app.pid:
                raise SystemExit("the instance is not in front: not pressing ⌘⇧K into another app")
        # inst.key ignores the tool's exit code: press it here and check it.
        pressed = subprocess.run([media.tool("inputs"), "key", "k", "cmd", "shift"], env=inst.env,
                                 capture_output=True, text=True)
        if pressed.returncode != 0:
            raise SystemExit(f"the key press ⌘⇧K failed ({pressed.returncode}): {pressed.stderr.strip()}")
        # The jump marks the terminal seen (control API) and selects its project (saved workspace).
        if not wait_for(lambda: selected_group(inst) == web_group, 12):
            raise SystemExit(f"⌘⇧K did not select web-app (the window shows {selected_group(inst)}, "
                             f"web-app is {web_group}): does this terminal have Accessibility?")
        after = session(inst, "web-app")
        if after.get("state") != "waiting" or not after.get("seen"):
            raise SystemExit(f"web-app after ⌘⇧K: state {after.get('state')!r}, seen {after.get('seen')!r} "
                             "(expected waiting and seen)")
        time.sleep(1.0)
        shoot(inst, shots_dir, "jump")
    finally:
        inst.kill()


def build_gif(shots_dir, out):
    frames = []
    for name, caption, seconds in STEPS:
        src, dst = f"{shots_dir}/{name}.png", f"{shots_dir}/{name}-done.png"
        subprocess.run(["magick", src, "-background", "#1d1d1f", "-alpha", "remove", "-resize", "960x",
                        "-font", FONT, "-gravity", "South", "-fill", "white", "-pointsize", "34",
                        "-splice", "0x70", "-annotate", "+0+18", caption, dst], check=True)
        frames += ["-delay", str(int(seconds * 100)), dst]
    subprocess.run(["magick", *frames, "-loop", "0", "+dither", "-colors", "64", "-layers", "Optimize", out],
                   check=True)
    print(f"[jump_hint] wrote {out} ({os.path.getsize(out) // 1024} KB)")


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    binary, scratch = os.path.abspath(sys.argv[1]), scratch_root(sys.argv[2])
    shots_dir = os.path.join(scratch, "shots")
    os.makedirs(shots_dir, exist_ok=True)
    user = media.frontmost_pid()
    files = UserFilesGuard()
    wait_until_idle(30, timeout=1800)
    holder = os.path.realpath(tempfile.mkdtemp(prefix="plt-jump-app-"))
    root = os.path.realpath(tempfile.mkdtemp(prefix="plt-jump-scene-"))
    try:
        exe = shots.make_app(binary, holder)
        record(exe, root, shots_dir)
    finally:
        subprocess.run(["pkill", "-f", f"{root}/"], capture_output=True)
        # The app runs from the holder (<holder>/…/Planchette -ApplePersistenceIgnoreState YES …): the
        # scene folder is only in its environment, so the line above does not match it.
        subprocess.run(["pkill", "-f", f"{holder}/"], capture_output=True)
        shutil.rmtree(root, ignore_errors=True)
        shutil.rmtree(holder, ignore_errors=True)
        shots.forget_wrapper()
        files.report("jump_hint")
        if user:
            subprocess.run(["osascript", "-e", 'tell application "System Events" to set frontmost of '
                            f"(first process whose unix id is {user}) to true"], capture_output=True)
    print(f"[jump_hint] frames in {shots_dir}")
    out = os.environ.get("HINT_GIF_OUT")
    if out:
        build_gif(shots_dir, out)


if __name__ == "__main__":
    main()
