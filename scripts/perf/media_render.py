"""Turns the raw clips of media.py into the finished media.

usage: media_render.py <scratch-folder> [target ...]
targets: site gif film formats stills ph        (default: all)

Reads <scratch>/raw/<clip>.mov (ProRes 4444 with alpha, the window at its pixel scale) and
<scratch>/raw/<clip>.json — the clip's log: when each beat happened (seconds after the first
frame), and where the things it shows are in the window (points, from the accessibility tree).
Writes into <scratch>/out:

  site/<clip>.mp4, site/<clip>.av1.mp4, site/<clip>.jpg   the website: the window only (the page's
                        CSS adds the corners and the shadow), the camera on what changes, keycaps
                        at each key press, a seamless loop, the first frame as the poster
  gif/<clip>.gif        the README: the same picture, 1200 px, at most 4 MB
  film/film-16x9.mp4    the demo video: an intro, the clips with captions, an end card; 60 fps
  film/film-4x5.mp4, film/film-1x1.mp4    the same for feeds (formats)
  stills/*.png          pictures for Product Hunt (2540x1520) and a 240x240 thumbnail (ph)

The look follows the website (site/style.css): the night palette, SF Pro for captions and keys,
Young Serif for titles. Every move of the camera is eased (smootherstep), takes 0.8 s and ends
before the event it shows; a framing holds at least 1.2 s.

Needs ffmpeg and ImageMagick (`magick`); the text is drawn by tools/textpng.swift.
"""
import json
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from perf_common import REPO, tool

NIGHT, NIGHT_RAISED, NIGHT_DEEP, VIOLET = "#221a3d", "#2b2250", "#120d24", "#3b2c6b"
BONE, INK, MIST = "#f6f4fb", "#dcd6ec", "#a9a0c8"
STATE = {"waiting": "#0a84ff", "running": "#bf5af2", "error": "#ff453a", "done": "#30d158", "free": "#8e8e93"}
SERIF = os.path.join(REPO, "site", "fonts", "YoungSerif-Regular.woff2")
POINTER_SVG = os.path.join(REPO, "site", "pointer-board.svg")
ICON = os.path.join(REPO, "docs", "images", "icon.png")

MOVE = 0.7          # seconds a camera move takes
LEAD = 0.3          # a move ends this long before the event it frames
MAX_ZOOM = 2.0
GLOW = "#7b5cf0"    # the light that drifts behind the window in the film


# ---- small tools ---------------------------------------------------------------------------------

def run(cmd, quiet=True):
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        raise SystemExit(f"failed: {' '.join(str(c) for c in cmd[:8])} …\n{result.stderr[-2500:]}")
    return result.stdout


def size_of(path):
    w, h = run(["magick", "identify", "-format", "%w %h", path + "[0]"]).split()
    return int(w), int(h)


def duration_of(path):
    return float(run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path]).strip())


def text_png(out, text, px, weight="semibold", color=BONE):
    run([tool("textpng"), out, str(px), weight, color, text])
    return out


def pill(out, text, px, fill=NIGHT_DEEP + "e0", border="#f6f4fb1f", pad=(0.8, 0.45)):
    """Text on a fully rounded pill."""
    label = text_png(out + ".t.png", text, px)
    w, h = size_of(label)
    pw, ph = w + int(px * pad[0] * 2), h + int(px * pad[1] * 2)
    r = ph // 2
    run(["magick", "-size", f"{pw}x{ph}", "xc:none", "-fill", fill, "-stroke", border, "-strokewidth", "2",
         "-draw", f"roundrectangle 1,1 {pw - 2},{ph - 2} {r},{r}", label, "-gravity", "center", "-composite", out])
    os.unlink(label)
    return out


def keycaps(out, keys, px, pressed=False):
    """One cap per key, side by side: the site's violet, a lighter rim, a darker lip below that a
    press takes away."""
    caps = []
    for n, key in enumerate(keys):
        glyph = text_png(f"{out}.g{n}.png", key, int(px * 0.5))
        gw, gh = size_of(glyph)
        side = max(px, gw + int(px * 0.5))
        lip = 0 if pressed else max(3, px // 16)
        r = px // 5
        cap = f"{out}.c{n}.png"
        top = "#4a3a85" if pressed else "#3b2c6b"
        shift = max(2, px // 24) if pressed else 0
        run(["magick", "-size", f"{side}x{px + max(3, px // 16)}", "xc:none",
             "-fill", NIGHT_DEEP, "-draw", f"roundrectangle 0,{lip} {side - 1},{px - 1 + lip} {r},{r}",
             "-fill", top, "-stroke", "#f6f4fb40", "-strokewidth", "1.5",
             "-draw", f"roundrectangle 1,{1 + shift} {side - 2},{px - 2 + shift} {r},{r}",
             glyph, "-gravity", "north", "-geometry", f"+0+{(px - gh) // 2 + shift}", "-composite", cap])
        os.unlink(glyph)
        caps.append(cap)
    gap = ["-background", "none", "-splice", f"{px // 7}x0"]
    run(["magick", caps[0], *sum((["(", c, *gap, ")"] for c in caps[1:]), []), "+append", out])
    for c in caps:
        os.unlink(c)
    return out


def smoother(a, d):
    """smootherstep of (T - a) / d, clamped, as an ffmpeg expression."""
    s = f"clip((T-{a:.4f})/{d:.4f},0,1)"
    return f"pow({s},3)*({s}*({s}*6-15)+10)"


def piecewise(values):
    """values: [(time the move ends, value)], the first one being the start. An expression of T
    that holds each value and moves to the next one in the MOVE before its time."""
    expr = f"{values[0][1]:.3f}"
    for (_, v0), (t1, v1) in zip(values, values[1:]):
        if abs(v1 - v0) < 0.01:
            continue
        a = max(0.0, t1 - MOVE)
        d = max(0.05, t1 - a)
        expr = f"if(lt(T,{a:.4f}),{expr},{v0:.3f}+({v1 - v0:.3f})*{smoother(a, d)})"
    return expr


# ---- the stage: where the window sits, and the camera over it -----------------------------------

class Stage:
    """`film`: the window on the night backdrop with its shadow, 3840x2160 (16:9 at 2x).
    `window`: only the window (its corners filled with the page colour), at its pixel size."""

    def __init__(self, kind, log, aspect):
        self.kind, self.log, self.aspect = kind, log, aspect
        self.scale = log["scale"]
        ww, wh = log["window"]
        self.win_w, self.win_h = int(ww * self.scale), int(wh * self.scale)
        if kind == "film":
            self.w, self.h = 3840, 2160
            # the window low in the frame: the band above it holds the headline
            fit = min(3200 / self.win_w, 1720 / self.win_h)
            self.k = fit
            self.wx = (self.w - int(self.win_w * fit)) // 2
            self.wy = self.h - int(self.win_h * fit) - 120
        else:
            self.w, self.h, self.k, self.wx, self.wy = self.win_w, self.win_h, 1.0, 0, 0
        # the view at zoom 1: the biggest rectangle of the output's aspect that fits
        if self.w / self.h > aspect:
            self.base = (self.h * aspect, self.h)
        else:
            self.base = (self.w, self.w / aspect)

    def rect(self, name):
        """A rectangle of the log (window points) in stage pixels; names can be joined with '+'."""
        boxes = []
        for part in name.split("+"):
            if part == "window":
                boxes.append((0, 0, *self.log["window"]))
            else:
                if part not in self.log["rects"]:
                    print(f"  (no rectangle '{part}' in the log; the whole window instead)", flush=True)
                    boxes.append((0, 0, *self.log["window"]))
                    continue
                boxes.append(tuple(self.log["rects"][part]))
        x0 = min(b[0] for b in boxes)
        y0 = min(b[1] for b in boxes)
        x1 = max(b[0] + b[2] for b in boxes)
        y1 = max(b[1] + b[3] for b in boxes)
        f = self.scale * self.k
        return self.wx + x0 * f, self.wy + y0 * f, (x1 - x0) * f, (y1 - y0) * f

    def view(self, target, zoom=None):
        """Centre and width of the view that frames `target`."""
        bw, bh = self.base
        if target == "full":
            if self.kind == "film":
                return self.w / 2, self.h / 2, bw
            # the window stage at another aspect: centre on the window
            return self.w / 2, self.h / 2, bw
        x, y, w, h = self.rect(target)
        if zoom is None:
            zoom = min(MAX_ZOOM, bw / (w * 1.3), bh / (h * 1.3))
        zoom = max(1.0, min(MAX_ZOOM, zoom))
        vw, vh = bw / zoom, bh / zoom
        cx = min(max(x + w / 2, vw / 2), self.w - vw / 2)
        cy = min(max(y + h / 2, vh / 2), self.h - vh / 2)
        return cx, cy, vw

    def camera(self, keys, fps):
        """keys: [(time, target[, zoom])]. The perspective filter that follows them."""
        views = [(t, self.view(*rest)) for t, *rest in keys]
        cx = piecewise([(t, v[0]) for t, v in views])
        cy = piecewise([(t, v[1]) for t, v in views])
        vw = piecewise([(t, v[2]) for t, v in views])
        ratio = self.base[1] / self.base[0]
        x0 = f"(({cx})-({vw})/2)"
        y0 = f"(({cy})-({vw})*{ratio:.6f}/2)"
        x1 = f"(({cx})+({vw})/2)"
        y1 = f"(({cy})+({vw})*{ratio:.6f}/2)"
        expr = lambda e: e.replace("T", f"(in/{fps})")
        return (f"perspective=x0='{expr(x0)}':y0='{expr(y0)}':x1='{expr(x1)}':y1='{expr(y0)}':"
                f"x2='{expr(x0)}':y2='{expr(y1)}':x3='{expr(x1)}':y3='{expr(y1)}':"
                f"interpolation=cubic:eval=frame")


def backdrop(stage, out):
    """The film's backdrop: an off-centre glow like og.png, with a little noise against banding."""
    w, h = stage.w, stage.h
    run(["magick", "-size", f"{w}x{h}",
         "-define", f"gradient:center={w // 2},{int(h * 0.3)}", "-define", f"gradient:radii={int(w * 0.8)},{int(h * 0.95)}",
         f"radial-gradient:{NIGHT_RAISED}-{NIGHT_DEEP}", "-attenuate", "0.08", "+noise", "Gaussian",
         "-depth", "8", out])
    return out


SHADOW_PAD = 340


def window_chrome(stage, work):
    """What moves with the window: its shadow in two layers (a tight one and a soft key light
    below), drawn SHADOW_PAD pixels out from the window, and a hairline rim over its edge."""
    sw, sh = int(stage.win_w * stage.k), int(stage.win_h * stage.k)
    r = int(24 * stage.scale * stage.k / 2)
    pad = SHADOW_PAD
    shadow, rim = os.path.join(work, "shadow.png"), os.path.join(work, "rim.png")
    run(["magick", "-size", f"{sw + 2 * pad}x{sh + 2 * pad}", "xc:none",
         "(", "-size", f"{sw + 400}x{sh + 400}", "xc:none", "-fill", "#000000",
         "-draw", f"translate 200,200 roundrectangle 0,0 {sw - 1},{sh - 1} {r},{r}",
         "-channel", "A", "-blur", "0x12", "-evaluate", "multiply", "0.35", "+channel", ")",
         "-geometry", f"+{pad - 200}+{pad - 200 + 4}", "-compose", "over", "-composite",
         "(", "-size", f"{sw + 600}x{sh + 600}", "xc:none", "-fill", "#000000",
         "-draw", f"translate 340,340 roundrectangle 0,0 {sw - 81},{sh - 81} {r},{r}",
         "-channel", "A", "-blur", "0x80", "-evaluate", "multiply", "0.6", "+channel", ")",
         "-geometry", f"+{pad - 300}+{pad - 300 + 72}", "-compose", "over", "-composite", shadow])
    run(["magick", "-size", f"{sw}x{sh}", "xc:none", "-fill", "none", "-stroke", "#ffffff1a", "-strokewidth", "2",
         "-draw", f"roundrectangle 1,1 {sw - 2},{sh - 2} {r},{r}", rim])
    return shadow, rim


def glow_blob(stage, out):
    """A wide soft light in the brand violet; the film lets it drift slowly behind the window."""
    side = int(stage.h * 1.1)
    run(["magick", "-size", f"{side}x{side}", f"radial-gradient:{GLOW}-none", "-channel", "A",
         "-evaluate", "multiply", "0.30", "+channel", out])
    return out, side


def words_of(text):
    """'One is {done:done.}' -> [('One', None), ('is', None), ('done.', 'done')]."""
    import re
    found = []
    for m in re.finditer(r"\{(\w+):([^}]*)\}|(\S+)", text):
        if m.group(3):
            found.append((m.group(3), None))
        else:
            found.extend((word, m.group(1)) for word in m.group(2).split())
    return found


def headline_words(work, tag, text, px, max_width, weight="bold"):
    """The words of a headline as PNGs and where each one sits: [(png, x, y)] relative to the
    block, and the block's size. Coloured words take their state's colour; lines wrap at max_width."""
    pngs = []
    for n, (word, state) in enumerate(words_of(text)):
        color = STATE[state] if state else BONE
        pngs.append(text_png(os.path.join(work, f"{tag}-w{n}.png"), word, px, weight, color))
    sizes = [size_of(p) for p in pngs]
    space, line_h = int(px * 0.27), max(h for _, h in sizes)
    lines, current, width = [], [], 0
    for png, (w, h) in zip(pngs, sizes):
        extra = w if not current else space + w
        if current and width + extra > max_width:
            lines.append((current, width))
            current, width = [], 0
            extra = w
        current.append((png, w))
        width += extra
    lines.append((current, width))
    block_w = max(width for _, width in lines)
    placed = []
    for i, (line, width) in enumerate(lines):
        x = (block_w - width) // 2
        for png, w in line:
            placed.append((png, x, int(i * line_h * 1.08)))
            x += w + space
    return placed, block_w, int(len(lines) * line_h * 1.08)


def spotlight(stage, rect_name, color, out):
    """The stage dimmed except a soft-edged window around one thing, ringed in its state colour."""
    x, y, w, h = stage.rect(rect_name)
    pad = 6 * stage.scale * stage.k
    x, y, w, h = x - pad, y - pad, w + 2 * pad, h + 2 * pad
    r = int(10 * stage.scale * stage.k)
    ring = max(3, int(1.5 * stage.scale * stage.k))
    box = f"roundrectangle {x:.0f},{y:.0f} {x + w:.0f},{y + h:.0f} {r},{r}"
    alpha, dim, glow = out + ".a.png", out + ".d.png", out + ".r.png"
    # how dark: 50 % everywhere, nothing inside the box, a soft edge between
    run(["magick", "-size", f"{stage.w}x{stage.h}", "xc:gray50", "-fill", "black", "-draw", box,
         "-blur", "0x14", alpha])
    run(["magick", "-size", f"{stage.w}x{stage.h}", f"xc:{NIGHT_DEEP}", alpha, "-alpha", "off",
         "-compose", "CopyOpacity", "-composite", dim])
    # the ring and its glow
    run(["magick", "-size", f"{stage.w}x{stage.h}", "xc:none", "-fill", "none", "-stroke", color,
         "-strokewidth", str(ring), "-draw", box, "(", "+clone", "-blur", "0x10", ")", "-compose", "over",
         "-composite", glow])
    run(["magick", dim, glow, "-compose", "over", "-composite", out])
    for f in (alpha, dim, glow):
        os.unlink(f)
    return out


# ---- one rendered piece ---------------------------------------------------------------------------

class Piece:
    """One clip through the stage, the camera, and the overlays, into one file."""

    def __init__(self, raw_dir, clip, spec, kind, size, fps, work):
        self.mov = os.path.join(raw_dir, f"{clip}.mov")
        with open(os.path.join(raw_dir, f"{clip}.json")) as handle:
            self.log = json.load(handle)
        self.spec, self.kind, self.size, self.fps, self.work = spec, kind, size, fps, work
        self.stage = Stage(kind, self.log, size[0] / size[1])
        os.makedirs(work, exist_ok=True)

    def t(self, mark):
        """A time from the spec: a number, a mark of the log, or 'mark+0.5' / 'mark-1'."""
        if isinstance(mark, (int, float)):
            return float(mark)
        for sign in ("+", "-"):
            if sign in mark[1:]:
                name, offset = mark.rsplit(sign, 1)
                return self.log["marks"][name] + (float(offset) if sign == "+" else -float(offset))
        return self.log["marks"][mark]

    def render(self, out, captions=(), crf=18, codec="h264", trim=None, fade_window=None, speed=(), clock=0.0):
        """captions: [(from, to, text)]; in the film they are big headlines whose words rise in
        one after another. speed: [(from, to, factor)] plays those stretches faster. clock: where
        the piece starts in the whole film, so the drifting light runs on without a jump."""
        st, sp, (ow, oh) = self.stage, self.spec, self.size
        start, end = (self.t(trim[0]), self.t(trim[1])) if trim else (0.0, self.t("end"))
        inputs, chains, n = [], [], 0

        def add_input(*args):
            nonlocal n
            inputs.extend(args)
            n += 1
            return n - 1

        # the stage
        if self.kind == "film":
            bg = backdrop(st, os.path.join(self.work, "bg.png"))
            add_input("-loop", "1", "-framerate", str(self.fps), "-i", bg)
            blob, side = glow_blob(st, os.path.join(self.work, "glow.png"))
            g = add_input("-loop", "1", "-framerate", str(self.fps), "-i", blob)
            c = f"(t+{clock:.3f})"
            gx = f"{st.w * 0.52 - side / 2:.0f}+{st.w * 0.16:.0f}*sin({c}*0.23)"
            gy = f"{st.h * 0.30 - side / 2:.0f}+{st.h * 0.10:.0f}*cos({c}*0.31)"
            chains.append(f"[0:v][{g}:v]overlay=x='{gx}':y='{gy}':shortest=1[bg0]")
        else:
            add_input("-f", "lavfi", "-i", f"color=c={NIGHT}:s={st.w}x{st.h}:r={self.fps}")
        mv = add_input("-ss", f"{start:.3f}", "-to", f"{end:.3f}", "-i", self.mov)
        win = f"[{mv}:v]fps={self.fps},setpts=PTS-STARTPTS,format=yuva444p"
        mask = self.log.get("mask")
        if mask and os.path.exists(os.path.join(os.path.dirname(self.mov), mask)):
            # The recorder's corners are not transparent; the screenshot's alpha cuts them.
            m = add_input("-loop", "1", "-i", os.path.join(os.path.dirname(self.mov), mask))
            chains.append(f"[{m}:v]scale={st.win_w}:{st.win_h},format=gray[mask]")
            chains.append(win + f",scale={st.win_w}:{st.win_h}[raw]")
            win = "[raw][mask]alphamerge,format=yuva444p"
        if st.k != 1.0:
            win += f",scale={int(st.win_w * st.k) & ~1}:{int(st.win_h * st.k) & ~1}:flags=lanczos"
        fade, dy = "", "0"
        if fade_window:
            kind, at, d = fade_window
            fade = f",fade={kind}:st={at:.3f}:d={d}:alpha=1"
            lift = 70 * st.scale * st.k
            if kind == "in":     # rises into place, easing out
                dy = f"{lift:.1f}*pow(1-clip((t-{at:.3f})/{d + 0.35:.3f},0,1),3)"
            else:                # sinks away, easing in
                dy = f"{lift:.1f}*pow(clip((t-{at:.3f})/{d:.3f},0,1),2)"
        chains.append(win + fade + "[win]")
        if self.kind == "film":
            shadow, rim = window_chrome(st, self.work)
            sh = add_input("-loop", "1", "-framerate", str(self.fps), "-i", shadow)
            ri = add_input("-loop", "1", "-framerate", str(self.fps), "-i", rim)
            chains.append(f"[{sh}:v]format=yuva444p{fade}[shd]")
            chains.append(f"[{ri}:v]format=yuva444p{fade}[rim]")
            chains.append(f"[bg0][shd]overlay=x={st.wx - SHADOW_PAD}:y='{st.wy - SHADOW_PAD}+{dy}':shortest=1[sa]")
            chains.append(f"[sa][win]overlay=x={st.wx}:y='{st.wy}+{dy}':shortest=1:format=auto[sb]")
            chains.append(f"[sb][rim]overlay=x={st.wx}:y='{st.wy}+{dy}':shortest=1[s0]")
        else:
            chains.append(f"[0:v][win]overlay={st.wx}:{st.wy}:shortest=1:format=auto[s0]")
        last = "s0"

        # spotlights: (from, to, rect, state)
        for i, (a, b, rect, state) in enumerate(sp.get("spots", [])):
            a, b = self.t(a) - start, self.t(b) - start
            if b <= 0:
                continue
            png = spotlight(st, rect, STATE[state], os.path.join(self.work, f"spot{i}.png"))
            k = add_input("-loop", "1", "-framerate", str(self.fps), "-t", f"{b + 0.5:.3f}", "-i", png)
            chains.append(f"[{k}:v]format=rgba,fade=in:st={max(0, a):.3f}:d=0.25:alpha=1,"
                          f"fade=out:st={b - 0.3:.3f}:d=0.3:alpha=1[sp{i}]")
            chains.append(f"[{last}][sp{i}]overlay=0:0:enable='between(t,{max(0, a):.3f},{b:.3f})'[s{i + 1}]")
            last = f"s{i + 1}"

        # the brand pointer gliding onto something: (from, to, rect)
        for i, (a, b, rect) in enumerate(sp.get("pointer", [])):
            a, b = self.t(a) - start, self.t(b) - start
            png = os.path.join(self.work, "pointer.png")
            size = int(64 * st.scale * st.k)
            run(["magick", "-background", "none", "-density", "600", POINTER_SVG, "-resize", f"{size}x{size}",
                 "(", "+clone", "-background", "#000000", "-shadow", "60x6+0+8", ")", "+swap",
                 "-background", "none", "-layers", "merge", "+repage", png])
            x, y, w, h = st.rect(rect)
            tx, ty = x + w + size * 0.1, y + h / 2 - size / 2
            fx, fy = tx + size * 4, ty + size * 2.5
            k = add_input("-loop", "1", "-framerate", str(self.fps), "-i", png)
            s = smoother(a, 0.8).replace("T", "t")
            chains.append(f"[{k}:v]format=rgba,fade=in:st={a:.3f}:d=0.2:alpha=1[pt{i}]")
            chains.append(f"[{last}][pt{i}]overlay=x='{fx:.1f}+({tx - fx:.1f})*{s}':y='{fy:.1f}+({ty - fy:.1f})*{s}':"
                          f"enable='between(t,{a:.3f},{b:.3f})':shortest=1[pp{i}]")
            last = f"pp{i}"

        # the camera
        keys = [(max(0.0, self.t(m) - start), *rest) for m, *rest in sp.get("camera", [(0, "full")])]
        if keys[0][0] > 0:
            keys.insert(0, (0.0, *keys[0][1:]))
        chains.append(f"[{last}]{st.camera(keys, self.fps)},scale={ow}:{oh}:flags=lanczos,setsar=1[cam]")
        last = "cam"

        unit = min(ow, oh) / 1080

        # keycaps at each press: (time, keys); shown 0.35 s before, pressed for 0.18 s, gone 0.9 s after
        for i, (at, keys_) in enumerate(sp.get("keys", [])):
            at = self.t(at) - start
            px = int((92 if self.kind == "film" else 76) * unit)
            up = keycaps(os.path.join(self.work, f"key{i}.png"), keys_, px)
            down = keycaps(os.path.join(self.work, f"key{i}d.png"), keys_, px, pressed=True)
            kw, kh = size_of(up)
            x = (ow - kw) // 2
            y = oh - kh - int(64 * unit) if self.kind == "film" else oh - kh - int(48 * unit)
            a, b = at - 0.35, at + 1.1
            k1 = add_input("-loop", "1", "-framerate", str(self.fps), "-t", f"{b + 0.4:.3f}", "-i", up)
            k2 = add_input("-loop", "1", "-framerate", str(self.fps), "-t", f"{b + 0.4:.3f}", "-i", down)
            chains.append(f"[{k1}:v]format=rgba,fade=in:st={max(0, a):.3f}:d=0.2:alpha=1,"
                          f"fade=out:st={b - 0.25:.3f}:d=0.25:alpha=1[ku{i}]")
            chains.append(f"[{last}][ku{i}]overlay={x}:{y}:enable='between(t,{max(0, a):.3f},{b:.3f})*not(between(t,{at:.3f},{at + 0.18:.3f}))'[kk{i}]")
            chains.append(f"[kk{i}][{k2}:v]overlay={x}:{y}:enable='between(t,{at:.3f},{at + 0.18:.3f})'[kd{i}]")
            last = f"kd{i}"

        # headlines: (from, to, text); over a dark band at the top, each word rises and fades in
        # 0.07 s after the one before it, and all leave together
        if captions:
            band = os.path.join(self.work, "band.png")
            run(["magick", "-size", f"{ow}x{int(300 * unit)}", f"gradient:{NIGHT_DEEP}e6-{NIGHT_DEEP}00", band])
            b = add_input("-loop", "1", "-framerate", str(self.fps), "-i", band)
            chains.append(f"[{last}][{b}:v]overlay=0:0:shortest=1[band]")
            last = "band"
        px = int(72 * unit)
        for i, (a, b, text) in enumerate(captions):
            a, b = max(0.0, self.t(a) - start), self.t(b) - start
            placed, bw, bh = headline_words(self.work, f"h{i}", text, px, int(ow * 0.88))
            x0, y0 = (ow - bw) // 2, int(44 * unit)
            for j, (png, wx, wy) in enumerate(placed):
                at = a + 0.07 * j
                k = add_input("-loop", "1", "-framerate", str(self.fps), "-t", f"{b + 0.4:.3f}", "-i", png)
                chains.append(f"[{k}:v]format=rgba,fade=in:st={at:.3f}:d=0.3:alpha=1,"
                              f"fade=out:st={b - 0.22:.3f}:d=0.22:alpha=1[hw{i}_{j}]")
                rise = f"{26 * unit:.1f}*pow(1-clip((t-{at:.3f})/0.42,0,1),3)"
                chains.append(f"[{last}][hw{i}_{j}]overlay=x={x0 + wx}:y='{y0 + wy}+{rise}':"
                              f"enable='between(t,{at:.3f},{b:.3f})'[hc{i}_{j}]")
                last = f"hc{i}_{j}"

        # faster stretches: the time between the beats runs at `factor`
        length = end - start
        if speed:
            cut = []
            for a, b, factor in speed:
                a, b = max(0.0, self.t(a) - start), min(length, self.t(b) - start)
                if b > a:
                    cut.append((a, b - a, 1 - 1 / factor))
            mapped = "T" + "".join(f"-{c:.4f}*clip(T-{a:.4f},0,{d:.4f})" for a, d, c in cut)
            chains.append(f"[{last}]setpts='({mapped})/TB',fps={self.fps}[fast]")
            last = "fast"
            length -= sum(d * c for _, d, c in cut)

        chains.append(f"[{last}]format=yuv420p[out]")
        codec_args = {
            "h264": ["-c:v", "libx264", "-profile:v", "high", "-preset", "slow", "-crf", str(crf), "-tune", "animation"],
            "prores": ["-c:v", "prores_ks", "-profile:v", "3"],
        }[codec]
        run(["ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", ";".join(chains), "-map", "[out]",
             "-r", str(self.fps), "-t", f"{length:.3f}", *codec_args, "-an", out])
        return out


# ---- what each clip shows --------------------------------------------------------------------------

# Marks come from the clip's log (media.py writes them when the beat happens). Rect names too:
# row:<project> (its row in the project panel), panel (the notifications panel), panel:first (its
# first row), terminal (the terminal in front), pad (the notepad), switcher (the quick switcher).
SPECS = {
    "hero": {
        "camera": [(0, "full"), ("done-" + str(LEAD), "row:ios-app+row:web-app+row:design-system", 1.6),
                   ("ask+1.6", "panel+row:web-app"), ("jump-" + str(LEAD), "full"),
                   ("jump+0.9", "terminal", 1.45), ("next-" + str(LEAD), "full")],
        "spots": [("done", "done+1.8", "row:ios-app", "done"),
                  ("ask", "jump", "row:web-app", "waiting"),
                  ("answer", "answer+1.6", "row:web-app", "running"),
                  ("next+0.2", "back", "row:api", "error"),
                  ("back+0.2", "back+1.8", "row:web-app", "running")],
        "pointer": [("ask+0.2", "jump", "row:web-app")],
        "keys": [("jump", ["⌘", "⇧", "."]), ("answer", ["↩"]), ("next", ["⌘", "⇧", ","]),
                 ("back", ["⌘", "⇧", "-"])],
    },
    "notepad": {
        "camera": [(0, "full"), ("open+0.5", "terminal+pad", 1.35), ("send-" + str(LEAD), "pad+terminal", 1.35),
                   ("end-1.0", "full")],
        "spots": [("done", "send", "row:web-app", "done")],
        "keys": [("open", ["⌘", "J"]), ("send", ["⌘", "↩"])],
    },
    "search": {
        "camera": [(0, "full"), ("open+0.4", "switcher", 1.5), ("jump+0.9", "full")],
        "spots": [("jump+0.6", "end", "row:api", "error")],
        "keys": [("open", ["⌘", "K"]), ("jump", ["↩"])],
    },
    "restore-a": {
        "camera": [(0, "full"), ("quit-1.4", "terminal", 1.5)],
        "keys": [("quit", ["⌘", "Q"])],
    },
    "restore-b": {
        "camera": [(0, "terminal", 1.5), ("end-1.6", "full")],
    },
}

# The demo video: (clip, from, to, [(from, to, headline)], [(from, to, speed)]) — times are marks or
# seconds of the clip. {state:words} colours words in that state's colour; the keycaps show the keys.
FILM = [
    ("hero", 0, "end", [
        (0.5, "done-0.2", "Five agents. One window."),
        ("done", "ask-0.2", "One is {done:done.}"),
        ("ask", "jump-0.2", "One {waiting:needs you.}"),
        ("jump", "answer-0.2", "Jump right there."),
        ("answer", "next-0.2", "Answer. It {running:keeps working.}"),
        ("next", "back-0.2", "On to the next active one."),
        ("back", "end", "And back again."),
    ], [(1.6, "done-0.5", 1.7), ("done+1.5", "ask-0.4", 1.6), ("jump+1.3", "answer-0.4", 1.6),
        ("answer+1.6", "next-0.4", 1.6), ("next+1.3", "back-0.4", 1.4), ("back+1.4", "end", 1.6)]),
    ("notepad", 0, "end", [
        ("open", "done-0.2", "Line up your next prompts."),
        ("done", "end", "{done:Done?} Send the next one."),
    ], [(0, "open-0.4", 1.5), ("open+1.0", "typed", 1.7), ("typed+0.3", "done-0.4", 1.8),
        ("done+1.2", "send-0.4", 1.6), ("send+1.4", "end", 1.8)]),
    ("restore-a", 0, "end", [(0.3, "end", "Quit Planchette.")], [(0.9, "quit-0.7", 1.6)]),
    ("restore-b", 0, "end", [(0.3, "end", "The agents {running:kept running.}")], [(1.6, "end", 1.4)]),
    ("search", 0, "end", [("open", "end", "Find any terminal. Fast.")], [(0, "open-0.4", 1.5), ("jump+1.3", "end", 1.6)]),
]

SITE_CLIPS = ["hero", "notepad", "search", "restore"]


# ---- targets ------------------------------------------------------------------------------------------

def loop_close(src, out, fade=0.5):
    """Cross-fade the last `fade` seconds into the first frames, so a looping video has no seam."""
    dur = duration_of(src)
    run(["ffmpeg", "-y", "-v", "error", "-i", src, "-filter_complex",
         f"[0:v]split[a][b];[b]trim=end={fade},setpts=PTS-STARTPTS[head];"
         f"[a]trim=start={fade},setpts=PTS-STARTPTS[body];[body][head]xfade=transition=fade:duration={fade}:"
         f"offset={dur - 2 * fade:.3f},format=yuv420p[v]",
         "-map", "[v]", "-c:v", "prores_ks", "-profile:v", "3", "-an", out])
    return out


def encode_site(master, base):
    run(["ffmpeg", "-y", "-v", "error", "-i", master, "-c:v", "libx264", "-profile:v", "high", "-preset", "slow",
         "-crf", "23", "-tune", "animation", "-g", "120", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
         "-an", base + ".mp4"])
    run(["ffmpeg", "-y", "-v", "error", "-i", master, "-c:v", "libsvtav1", "-crf", "36", "-preset", "5",
         "-g", "240", "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-an", base + ".av1.mp4"])
    run(["ffmpeg", "-y", "-v", "error", "-i", master, "-frames:v", "1", "-q:v", "3", base + ".jpg"])


def encode_gif(master, out, limit=int(2.2 * 1024 * 1024)):
    """A README GIF: the most frames and pixels that stay under `limit` (GitHub shows big GIFs slowly)."""
    for fps, width in ((12, 1200), (10, 1200), (10, 1000), (8, 900)):
        run(["ffmpeg", "-y", "-v", "error", "-i", master, "-vf",
             f"fps={fps},scale={width}:-1:flags=lanczos,tpad=stop_mode=clone:stop_duration=1.2,split[a][b];"
             f"[a]palettegen=max_colors=128:stats_mode=diff[p];"
             f"[b][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle", "-loop", "0", out])
        if os.path.getsize(out) <= limit:
            return fps, width
    return fps, width


def site(raw_dir, out_dir):
    """The website's videos and the README's GIFs, from the same render."""
    os.makedirs(os.path.join(out_dir, "site"), exist_ok=True)
    os.makedirs(os.path.join(out_dir, "gif"), exist_ok=True)
    for clip in SITE_CLIPS:
        work = os.path.join(out_dir, "work", f"site-{clip}")
        if clip == "restore":
            parts = []
            for part, fade in (("restore-a", ("out", None, 0.35)), ("restore-b", ("in", 0.0, 0.35))):
                if not os.path.exists(os.path.join(raw_dir, f"{part}.json")):
                    break
                piece = Piece(raw_dir, part, SPECS[part], "window", (1920, 1200), 30, work + part)
                length = piece.t("end")
                fw = ("out", length - 0.35, 0.35) if fade[0] == "out" else fade
                parts.append(piece.render(os.path.join(work + part, "p.mov"), codec="prores", fade_window=fw))
            if len(parts) < 2:
                continue
            listing = os.path.join(work + "restore-a", "list.txt")
            with open(listing, "w") as handle:
                handle.write(f"file '{parts[0]}'\n")
                handle.write(f"file '{parts[1]}'\n")
            master = os.path.join(out_dir, "work", "restore-master.mov")
            run(["ffmpeg", "-y", "-v", "error", "-f", "concat", "-safe", "0", "-i", listing,
                 "-vf", "tpad=start_mode=add:start_duration=0", "-c:v", "prores_ks", "-profile:v", "3", master])
        else:
            if not os.path.exists(os.path.join(raw_dir, f"{clip}.json")):
                print(f"site: {clip} has no raw clip", flush=True)
                continue
            piece = Piece(raw_dir, clip, SPECS[clip], "window", (1920, 1200), 30, work)
            master = piece.render(os.path.join(work, "master.mov"), codec="prores")
        looped = loop_close(master, os.path.join(out_dir, "work", f"{clip}-loop.mov"))
        base = os.path.join(out_dir, "site", clip)
        encode_site(looped, base)
        fps, width = encode_gif(looped, os.path.join(out_dir, "gif", f"{clip}.gif"))
        print(f"site {clip}: mp4 {os.path.getsize(base + '.mp4') // 1024} KB, av1 "
              f"{os.path.getsize(base + '.av1.mp4') // 1024} KB, gif "
              f"{os.path.getsize(os.path.join(out_dir, 'gif', clip + '.gif')) // 1024} KB ({fps} fps, {width} px)",
              flush=True)


def card(out, size, layers, seconds, fps):
    """A still card whose layers rise and fade in one after another: [(png, x, y, delay)]."""
    w, h = size
    inputs = ["-loop", "1", "-framerate", str(fps), "-t", str(seconds), "-i", layers[0][0]]
    chains, last = [], "0:v"
    for i, (png, x, y, delay) in enumerate(layers[1:], start=1):
        inputs += ["-loop", "1", "-framerate", str(fps), "-t", str(seconds), "-i", png]
        chains.append(f"[{i}:v]format=rgba,fade=in:st={delay}:d=0.45:alpha=1[l{i}]")
        rise = f"{h * 0.022:.1f}*pow(1-clip((t-{delay})/0.5,0,1),3)"
        chains.append(f"[{last}][l{i}]overlay=x={x}:y='{y}+{rise}'[o{i}]")
        last = f"o{i}"
    chains.append(f"[{last}]scale={w}:{h},format=yuv420p[out]")
    run(["ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", ";".join(chains), "-map", "[out]",
         "-r", str(fps), "-t", str(seconds), "-c:v", "libx264", "-preset", "slow", "-crf", "16", "-an", out])
    return out


def card_background(out, size):
    w, h = size
    run(["magick", "-size", f"{w}x{h}", "-define", f"gradient:center={w // 2},{int(h * 0.3)}",
         "-define", f"gradient:radii={int(w * 0.8)},{int(h * 0.95)}", f"radial-gradient:{NIGHT_RAISED}-{NIGHT_DEEP}",
         "-attenuate", "0.08", "+noise", "Gaussian", "-depth", "8", out])
    return out


def serif_png(out, text, px, color=BONE, width=None):
    args = ["magick", "-background", "none", "-fill", color, "-font", SERIF, "-pointsize", str(px)]
    if width:
        args += ["-size", f"{width}x", "-gravity", "center", f"caption:{text}"]
    else:
        args += [f"label:{text}"]
    run(args + [out])
    return out


def centred(png, size, y):
    w, _ = size_of(png)
    return (size[0] - w) // 2, y


def intro(out, size, fps, work):
    """The site's H1, word by word in Young Serif: the first line in ink, the second in bone."""
    w, h = size
    unit = min(w, h) / 1080
    bg = card_background(os.path.join(work, "intro-bg.png"), size)
    px = int(88 * unit)
    lines = [("Run many coding agents at once.", INK), ("See which one needs you.", BONE)]
    rendered = []
    for i, (text, color) in enumerate(lines):
        words = [serif_png(os.path.join(work, f"intro-{i}-{n}.png"), word, px, color)
                 for n, word in enumerate(text.split())]
        rendered.append(words)
    space, gap = int(px * 0.26), int(20 * unit)
    heights = [max(size_of(p)[1] for p in words) for words in rendered]
    widths = [sum(size_of(p)[0] for p in words) + space * (len(words) - 1) for words in rendered]
    if max(widths) > w * 0.9:        # a narrow format: smaller type
        return intro_narrow(out, size, fps, work, lines, unit)
    y = (h - sum(heights) - gap) // 2
    layers, delay = [(bg, 0, 0, 0)], 0.15
    for words, width, height in zip(rendered, widths, heights):
        x = (w - width) // 2
        for png in words:
            layers.append((png, x, y, round(delay, 2)))
            x += size_of(png)[0] + space
            delay += 0.08
        y += height + gap
        delay += 0.25
    return card(out, size, layers, 2.6, fps)


def intro_narrow(out, size, fps, work, lines, unit):
    w, h = size
    bg = os.path.join(work, "intro-bg.png")
    pngs = [serif_png(os.path.join(work, f"intro-n{i}.png"), text, int(76 * unit), color, width=int(w * 0.86))
            for i, (text, color) in enumerate(lines)]
    h1, h2 = size_of(pngs[0])[1], size_of(pngs[1])[1]
    top = (h - h1 - h2 - int(24 * unit)) // 2
    return card(out, size, [(bg, 0, 0, 0), (pngs[0], *centred(pngs[0], size, top), 0.15),
                            (pngs[1], *centred(pngs[1], size, top + h1 + int(24 * unit)), 0.7)], 2.6, fps)


def end_card(out, size, fps, work):
    w, h = size
    unit = min(w, h) / 1080
    bg = card_background(os.path.join(work, "end-bg.png"), size)
    icon = os.path.join(work, "end-icon.png")
    side = int(200 * unit)
    run(["magick", ICON, "-resize", f"{side}x{side}", "(", "+clone", "-background", "#000000",
         "-shadow", "55x18+0+14", ")", "+swap", "-background", "none", "-layers", "merge", "+repage", icon])
    title = serif_png(os.path.join(work, "end-title.png"), "Planchette", int(120 * unit))
    line = text_png(os.path.join(work, "end-line.png"), "Run many coding agents at once. See which one needs you.",
                    int(36 * unit), "regular", INK)
    if size_of(line)[0] > w * 0.9:
        line = text_png(line, "See which coding agent needs you.", int(36 * unit), "regular", INK)
    cta = pill(os.path.join(work, "end-cta.png"), "Download for macOS", int(34 * unit), fill=BONE, border=BONE)
    cta_text = text_png(os.path.join(work, "end-cta-t.png"), "Download for macOS", int(34 * unit), "semibold", NIGHT)
    tw, th = size_of(cta_text)
    cw, ch = tw + int(34 * unit * 1.6), th + int(34 * unit * 0.9)
    run(["magick", "-size", f"{cw}x{ch}", "xc:none", "-fill", BONE,
         "-draw", f"roundrectangle 0,0 {cw - 1},{ch - 1} {ch // 2},{ch // 2}", cta_text, "-gravity", "center",
         "-composite", cta])
    urls = text_png(os.path.join(work, "end-urls.png"),
                    "marcello-a.github.io/Planchette   ·   github.com/marcello-a/Planchette", int(30 * unit), "medium", BONE)
    if size_of(urls)[0] > w * 0.92:
        urls = text_png(urls, "github.com/marcello-a/Planchette", int(30 * unit), "medium", BONE)
    small = text_png(os.path.join(work, "end-small.png"), "Free and open source · MIT", int(26 * unit), "regular", MIST)
    heights = [size_of(p)[1] for p in (icon, title, line, cta, urls, small)]
    gaps = [int(g * unit) for g in (10, 18, 44, 36, 14)]
    y = (h - sum(heights) - sum(gaps)) // 2
    layers, delays = [(bg, 0, 0, 0)], (0.0, 0.2, 0.4, 0.6, 0.75, 0.85)
    for png, height, gap, delay in zip((icon, title, line, cta, urls, small), heights, gaps + [0], delays):
        layers.append((png, *centred(png, size, y), delay))
        y += height + gap
    return card(out, size, layers, 5.0, fps)


def film(raw_dir, out_dir, size=(1920, 1080), name="film-16x9", fps=60):
    work = os.path.join(out_dir, "work", name)
    os.makedirs(work, exist_ok=True)
    os.makedirs(os.path.join(out_dir, "film"), exist_ok=True)
    parts = [intro(os.path.join(work, "intro.mp4"), size, fps, work)]
    joins = []          # how each part meets the one before: "fade" or "cut"
    previous_clip = None
    clock = duration_of(parts[0]) - 0.4
    for clip, a, b, captions, speed in FILM:
        if not os.path.exists(os.path.join(raw_dir, f"{clip}.json")):
            print(f"film: {clip} has no raw clip; left out", flush=True)
            continue
        piece = Piece(raw_dir, clip, SPECS[clip], "film", size, fps, os.path.join(work, clip))
        fade = None
        if clip == "restore-a":       # the window sinks away as the app quits ...
            fade = ("out", piece.t("end") - 0.4, 0.4)
        elif clip in ("restore-b", "hero"):    # ... and rises in as it opens
            fade = ("in", 0.0, 0.45)
        out = piece.render(os.path.join(work, f"{len(parts):02d}-{clip}.mp4"), captions=captions,
                           trim=(a, b), fade_window=fade, speed=speed, clock=clock)
        if clip == "restore-a":       # the empty backdrop for a moment: the app is closed
            held = out[:-4] + "-held.mp4"
            run(["ffmpeg", "-y", "-v", "error", "-i", out, "-vf", "tpad=stop_mode=clone:stop_duration=0.7",
                 "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-an", held])
            out = held
        joins.append("cut" if previous_clip == "restore-a" and clip == "restore-b" else "fade")
        parts.append(out)
        clock += duration_of(out) - (0.04 if joins[-1] == "cut" else 0.4)
        previous_clip = clip
    parts.append(end_card(os.path.join(work, "end.mp4"), size, fps, work))
    joins.append("fade")

    # join: a 0.4 s cross-fade between different clips, a cut inside the restore beat
    inputs, chains = [], []
    for p in parts:
        inputs += ["-i", p]
    offset, last = duration_of(parts[0]), "0:v"
    for i, join in enumerate(joins, start=1):
        d = 0.4 if join == "fade" else 0.04
        chains.append(f"[{last}]settb=AVTB,fps={fps}[a{i}];[{i}:v]settb=AVTB,fps={fps}[b{i}];"
                      f"[a{i}][b{i}]xfade=transition=fade:duration={d}:offset={offset - d:.3f}[x{i}]")
        offset += duration_of(parts[i]) - d
        last = f"x{i}"
    out = os.path.join(out_dir, "film", f"{name}.mp4")
    run(["ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", ";".join(chains) + f";[{last}]format=yuv420p[v]",
         "-map", "[v]", "-c:v", "libx264", "-profile:v", "high", "-preset", "slow", "-crf", "19",
         "-movflags", "+faststart", "-an", out])
    add_music(out, work)
    print(f"film {name}: {duration_of(out):.1f} s, {os.path.getsize(out) // 1024} KB", flush=True)
    return out


def add_music(video, work):
    """Lay music.py's track under the film: made to its length, -16 LUFS, a 2.5 s fade at the end."""
    seconds = duration_of(video)
    wav = os.path.join(work, "music.wav")
    run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "music.py"), wav, f"{seconds:.3f}"])
    mixed = video[:-4] + "-music.mp4"
    run(["ffmpeg", "-y", "-v", "error", "-i", video, "-i", wav, "-map", "0:v", "-map", "1:a", "-c:v", "copy",
         "-af", f"afade=t=in:d=0.3,afade=t=out:st={seconds - 2.5:.3f}:d=2.5,loudnorm=I=-16:TP=-1.5:LRA=11,"
         "aresample=48000", "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart", mixed])
    os.replace(mixed, video)


def stills(raw_dir, out_dir):
    """Product Hunt: 2540x1520 pictures (their 1270x760 at 2x) and a 240x240 thumbnail GIF. The
    window fills most of the width and runs off the bottom edge; the headline sits above it on the
    same backdrop, and the row the headline is about is lit as in the film."""
    d = os.path.join(out_dir, "stills")
    work = os.path.join(out_dir, "work", "stills")
    os.makedirs(d, exist_ok=True)
    os.makedirs(work, exist_ok=True)
    shots = [("hero", "ask+1.2", "See which agent needs you.", [("ask", "jump", "row:web-app", "waiting")]),
             ("hero", "answer+1.0", "Answer it, and it keeps working.",
              [("answer", "answer+1.6", "row:web-app", "running")]),
             ("notepad", "done+0.3", "Queue the next prompts.", [("done", "send", "row:web-app", "done")]),
             ("search", "typed+0.1", "Find any terminal in any project.", [])]
    out_w, out_h, zoom = 2540, 1520, 1.15
    for n, (clip, mark, headline, spots) in enumerate(shots, start=1):
        if not os.path.exists(os.path.join(raw_dir, f"{clip}.json")):
            continue
        piece = Piece(raw_dir, clip, {"camera": [(0, "full")], "spots": spots}, "film", (3840, 2160), 30,
                      os.path.join(work, clip))
        frame_png = os.path.join(work, f"frame{n}.png")
        # from a little before the mark: the light on the row fades in over the first 0.25 s
        mov = piece.render(os.path.join(work, f"s{n}.mp4"), trim=(piece.t(mark) - 0.4, piece.t(mark) + 0.1), crf=12)
        run(["ffmpeg", "-y", "-v", "error", "-ss", "0.4", "-i", mov, "-frames:v", "1", frame_png])
        # a view of the stage at the picture's aspect, a little closer than the whole stage, from its top
        vw = piece.stage.w / zoom
        vh = vw * out_h / out_w
        title = serif_png(os.path.join(work, f"h{n}.png"), headline, 92)
        top = (piece.stage.wy * out_w / vw - size_of(title)[1]) / 2
        run(["magick", frame_png, "-crop", f"{int(vw)}x{int(vh)}+{int((piece.stage.w - vw) / 2)}+0", "+repage",
             "-resize", f"{out_w}x{out_h}!", title, "-gravity", "north", "-geometry", f"+0+{int(top)}",
             "-composite", os.path.join(d, f"ph-{n}.png")])
    loop = os.path.join(out_dir, "work", "hero-loop.mov")
    if os.path.exists(loop):
        piece_log = json.load(open(os.path.join(raw_dir, "hero.json")))
        x, y, w, h = piece_log["rects"].get("sidebar", (0, 0, 300, 300))
        s = 1920 / piece_log["window"][0]
        run(["ffmpeg", "-y", "-v", "error", "-i", loop, "-vf",
             f"crop={int(min(w, h) * s)}:{int(min(w, h) * s)}:{int(x * s)}:{int(y * s)},fps=10,scale=240:240:flags=lanczos,"
             "split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse=dither=bayer:bayer_scale=3",
             "-loop", "0", os.path.join(d, "ph-thumbnail.gif")])
    print(f"stills: {', '.join(sorted(os.listdir(d)))}", flush=True)


def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    root = os.path.realpath(args.pop(0))
    wanted = args or ["site", "film", "formats", "stills"]
    raw_dir, out_dir = os.path.join(root, "raw"), os.path.join(root, "out")
    os.makedirs(out_dir, exist_ok=True)
    if "site" in wanted or "gif" in wanted:
        site(raw_dir, out_dir)
    if "film" in wanted:
        film(raw_dir, out_dir)
    if "formats" in wanted:
        film(raw_dir, out_dir, size=(1080, 1350), name="film-4x5")
        film(raw_dir, out_dir, size=(1080, 1080), name="film-1x1")
    if "stills" in wanted or "ph" in wanted:
        stills(raw_dir, out_dir)


if __name__ == "__main__":
    main()
