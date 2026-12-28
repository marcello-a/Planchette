"""Records `hints/restart.gif`, the picture of the hint for agents on an old version (FeatureHint.agentUpdate).

usage: restart_hint.py <binary> <scratch-folder>          (run through with_displays.sh)
       HINT_GIF_OUT=hints/restart.gif writes the GIF; without it only the frames are taken.

Not a check (that is agent_update.py): a picture. It reuses media.py's made-up workspace in an
ISOLATED instance. Its agents are a small stand-in, compiled here and installed the way the native
Claude Code is: a versioned file under .local/share/claude/versions of a home folder of its own, and
a launcher link. The "update" moves that link; the list and the restarts are the app's own work.

The frame of the window is captured from the display, because the list is a popover, a window of
its own. It waits until nobody touched the machine for 30 s.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import media
import screenshots as shots
from jump_hint import FONT, session, wait_for
from perf_common import UserFilesGuard, scratch_root, system_events_process, tool, wait_until_idle

OLD, NEW = "2.1.340", "2.1.358"
TITLE = "Agent updates installed"       # the toolbar button's name (agentUpdateTitle)
STEPS = [
    # (frame, caption, seconds)
    ("old", "Your agent has an update. Your terminals run the old version", 2.4),
    ("list", "One list, one click", 2.4),
    ("restarting", "They restart, busy ones when they are done", 2.0),
    ("new", "New version, same chats", 3.0),
]

# Prints a header with its own version (its file's name) and the chat of its folder, and waits.
STAND_IN = r"""
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
#include <libproc.h>
static void done(int s) { (void)s; write(1, "\033[2J\033[H", 7); _exit(143); }
static void line(void) { for (int i = 0; i < 56; i++) fputs("─", stdout); puts(""); }
int main(void) {
    char path[4096] = ""; proc_pidpath(getpid(), path, sizeof path);
    signal(SIGTERM, done);
    printf("\033[2J\033[3J\033[H\033[1m Claude Code\033[0m  \033[1;36mv%s\033[0m\n\n", strrchr(path, '/') + 1);
    FILE *f = fopen(".chat", "r"); int c; while (f && (c = getc(f)) != EOF) putchar(c);
    puts(""); line(); puts("❯ "); line(); fflush(stdout);
    // At work while the file .busy is there: the footer says so, and Planchette reads it.
    for (int was = -1;; usleep(200000)) {
        int busy = access(".busy", F_OK) == 0;
        if (busy != was) { printf("\r\033[K  %s", busy ? "esc to interrupt" : "? for shortcuts"); fflush(stdout); }
        was = busy;
    }
}
"""


def shoot(shots_dir, name, frame):
    path = f"{shots_dir}/{name}.png"
    if os.path.exists(path):
        os.unlink(path)
    subprocess.run(["screencapture", "-x", "-R", ",".join(map(str, frame)), path], capture_output=True)
    if not os.path.exists(path):
        raise SystemExit(f"no picture for {name}: does this terminal have Screen Recording?")


def press(inst, text):
    if not wait_for(lambda: subprocess.run([tool("axpress"), str(inst.app.pid), text], capture_output=True).returncode == 0, 8):
        raise SystemExit(f"no button {text!r} to press")


def updates(inst, **fields):
    return inst.request({"planchette_request": "agent.updates", **fields})["result"]


def install(root):
    home = os.path.join(root, "home")
    versions, bin_dir = f"{home}/.local/share/claude/versions", f"{home}/.local/bin"
    os.makedirs(versions); os.makedirs(bin_dir)
    source = os.path.join(root, "agent.c")
    with open(source, "w") as handle:
        handle.write(STAND_IN)
    for version in (OLD, NEW):
        subprocess.run(["clang", "-o", f"{versions}/{version}", source], check=True)
    os.symlink(f"{versions}/{OLD}", f"{bin_dir}/claude")
    return home


def record(exe, root, shots_dir):
    home = install(root)
    launcher = f"{home}/.local/bin/claude"
    inst = media.Instance(exe, root, selected="infra")
    inst.env = {k: v for k, v in inst.env.items() if not k.startswith("TMUX")}
    with open(os.path.join(root, "zdot", ".zshrc"), "a") as handle:
        handle.write(f"export HOME={home} PATH={home}/.local/bin:$PATH\n")
    agents = [name for name, *_rest, agent in media.PROJECTS if agent]
    try:
        inst.launch()
        for name in agents:
            directory = inst.dirs[name][1]
            chat = media.HEADERS.get(name) or [media.STATIC[name]]
            with open(f"{directory}/.chat", "w") as handle:
                handle.write("\n".join(chat) + "\n")
            if name == "web-app":
                open(f"{directory}/.busy", "w").close()
            inst.run(name, "clear; claude")
        time.sleep(1.5)
        transcript = os.path.join(root, "chat.jsonl"); open(transcript, "w").close()
        for name, _folder, _fav, _branch, _summary, task, agent in media.PROJECTS:
            if not agent:
                continue
            inst.hook(name, "SessionStart", source="startup", transcript_path=transcript)
            inst.hook(name, "UserPromptSubmit", prompt=task, transcript_path=transcript)
            if name != "web-app":       # this one goes on working
                inst.hook(name, "Stop", transcript_path=transcript)
        target = system_events_process(inst.app.pid)
        # At the right edge of the screen: the list then opens inside the window, not beside it.
        width = int(float(subprocess.run(
            ["osascript", "-l", "JavaScript", "-e", 'ObjC.import("AppKit"); $.NSScreen.mainScreen.frame.size.width'],
            capture_output=True, text=True).stdout.strip()))
        subprocess.run(["osascript", "-e", f'tell application "System Events" to tell {target} to set position of window 1 to {{{width - 960}, 60}}',
                        "-e", f'tell application "System Events" to tell {target} to set size of window 1 to {{960, 560}}'],
                       capture_output=True)
        os.symlink(f"{home}/.local/share/claude/versions/{NEW}", launcher + "-new")
        os.replace(launcher + "-new", launcher)
        updates(inst, check=True)
        if not wait_for(lambda: len(updates(inst)["outdated"]) == len(agents), 10):
            raise SystemExit(f"not every agent is listed: {updates(inst)}")
        inst.front(settle=1.5)
        inst.park_pointer()
        time.sleep(4)                   # idle long enough to be restarted at once
        if media.frontmost_pid() != inst.app.pid:
            raise SystemExit("another app is in front: its window would be in the picture")
        frame = subprocess.run(["osascript", "-e", f'tell application "System Events" to tell {target} to get {{position, size}} of window 1'],
                               capture_output=True, text=True).stdout.strip().replace(" ", "").split(",")
        shoot(shots_dir, "old", frame)
        press(inst, TITLE)
        time.sleep(1.2)
        shoot(shots_dir, "list", frame)
        press(inst, "Restart *")
        if not wait_for(lambda: any(e["stage"] == "restarting" for e in updates(inst)["outdated"]), 8):
            raise SystemExit(f"nothing restarts: {updates(inst)}")
        shoot(shots_dir, "restarting", frame)
        os.unlink(f"{inst.dirs['web-app'][1]}/.busy")
        inst.hook("web-app", "Stop", transcript_path=transcript)
        if not wait_for(lambda: not updates(inst)["outdated"], 30):
            raise SystemExit(f"not all restarted: {updates(inst)}")
        press(inst, TITLE)              # closes the list; the button goes with it
        time.sleep(1.5)
        shoot(shots_dir, "new", frame)
        if f"v{NEW}" not in inst.screen("infra", 40):
            raise SystemExit("infra does not show the new version")
    finally:
        inst.kill()


def build_gif(shots_dir, out):
    frames = []
    for name, caption, seconds in STEPS:
        src, dst = f"{shots_dir}/{name}.png", f"{shots_dir}/{name}-done.png"
        # The window's corners are round: what is behind them stays out of the picture.
        subprocess.run(["magick", src, "-resize", "960x", "-alpha", "set", "(", "+clone", "-alpha", "transparent",
                        "-fill", "white", "-draw", "roundrectangle 1,1 %[fx:w-2],%[fx:h-2] 26,26", ")",
                        "-compose", "DstIn", "-composite", "-compose", "Over", "-background", "#1d1d1f",
                        "-alpha", "remove", "-font", FONT,
                        "-gravity", "South", "-background", "#1d1d1f", "-fill", "white", "-pointsize", "32",
                        "-splice", "0x70", "-annotate", "+0+18", caption, dst], check=True)
        frames += ["-delay", str(int(seconds * 100)), dst]
    subprocess.run(["magick", *frames, "-loop", "0", "+dither", "-colors", "64", "-layers", "Optimize", out], check=True)
    print(f"[restart_hint] wrote {out} ({os.path.getsize(out) // 1024} KB)")


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    binary, scratch = os.path.abspath(sys.argv[1]), scratch_root(sys.argv[2])
    shots_dir = os.path.join(scratch, "shots")
    os.makedirs(shots_dir, exist_ok=True)
    user = media.frontmost_pid()
    files = UserFilesGuard()
    wait_until_idle(30, timeout=1800)
    holder = os.path.realpath(tempfile.mkdtemp(prefix="plt-restart-app-"))
    root = os.path.realpath(tempfile.mkdtemp(prefix="plt-restart-scene-"))
    try:
        record(shots.make_app(binary, holder), root, shots_dir)
    finally:
        subprocess.run(["pkill", "-f", f"{root}/"], capture_output=True)
        subprocess.run(["pkill", "-f", f"{holder}/"], capture_output=True)
        shutil.rmtree(root, ignore_errors=True)
        shutil.rmtree(holder, ignore_errors=True)
        shots.forget_wrapper()
        files.report("restart_hint")
        if user:
            subprocess.run(["osascript", "-e", 'tell application "System Events" to set frontmost of '
                            f"(first process whose unix id is {user}) to true"], capture_output=True)
    print(f"[restart_hint] frames in {shots_dir}")
    out = os.environ.get("HINT_GIF_OUT")
    if out:
        build_gif(shots_dir, out)


if __name__ == "__main__":
    main()
