"""The demo video's music, made here from nothing: no sample, no loop, nobody's licence.

usage: music.py <out.wav> <seconds> [bpm=118]

A light, forward electronic bed in C major (Am - F - C - G, one chord a bar): a soft pad, a plucked
arpeggio in sixteenths that moves between the speakers, a round bass in eighths, and a kick, a hat
and a clap that come in after the first bar and leave for the last two, where the pad rests on C.
The pad and the bass duck under each kick. 44.1 kHz, 16-bit stereo, peak at -1 dBFS; the video
step sets the loudness and the fade-out.

Pure Python (no numpy): about 10 s of work for a minute of music.
"""
import array
import math
import random
import sys
import wave

RATE = 44100
TAU = 2 * math.pi
TABLE_SIZE = 4096
SINE = [math.sin(TAU * i / TABLE_SIZE) for i in range(TABLE_SIZE)]

# Am, F, C, G: MIDI notes of the pad (a mid voicing) and the bass root
CHORDS = [([57, 60, 64], 45), ([53, 57, 60], 41), ([55, 60, 64], 48), ([55, 59, 62], 43)]
ARP = [0, 1, 2, 3, 2, 1, 0, 2, 1, 2, 3, 4, 3, 2, 1, 2]   # steps through the chord, two octaves


def hz(note, cents=0.0):
    return 440.0 * 2 ** ((note - 69 + cents / 100) / 12)


def tone(freq, seconds, harmonics=((1, 1.0),)):
    """A sum of sine harmonics from the table, as a list of floats."""
    n = int(seconds * RATE)
    out = [0.0] * n
    for mult, amp in harmonics:
        step = freq * mult * TABLE_SIZE / RATE
        if freq * mult > RATE / 2.2:
            continue
        phase = random.random() * TABLE_SIZE
        for i in range(n):
            out[i] += amp * SINE[int(phase) % TABLE_SIZE]
            phase += step
    return out


def add(track, start, samples, gain=1.0):
    s = int(start * RATE)
    end = min(len(track), s + len(samples))
    for i in range(max(0, s), end):
        track[i] += gain * samples[i - s]


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    out, seconds = sys.argv[1], float(sys.argv[2])
    bpm = float(sys.argv[3]) if len(sys.argv) > 3 else 118.0
    random.seed(7)
    beat = 60.0 / bpm
    bar = 4 * beat
    n = int(seconds * RATE)
    left, right = [0.0] * n, [0.0] * n
    pad_l, pad_r, bass = [0.0] * n, [0.0] * n, [0.0] * n
    drums_from, drums_to = bar, max(bar, seconds - 2 * bar)
    last_bar_start = math.floor(max(0.0, seconds - 2 * bar) / bar) * bar

    bars = int(math.ceil(seconds / bar))
    for b in range(bars):
        t0 = b * bar
        ending = t0 >= last_bar_start and b > 0
        notes, root = CHORDS[2] if ending else CHORDS[b % 4]
        length = (seconds - t0 + 0.1) if ending else bar + 0.6

        # the pad: two detuned voices a side, a slow swell, a soft top
        for note in notes:
            for cents, side in ((-6, pad_l), (5, pad_r), (-2, pad_r), (3, pad_l)):
                v = tone(hz(note, cents), length, ((1, 1.0), (2, 0.28), (3, 0.12), (4, 0.05)))
                count = len(v)
                for i in range(count):
                    t = i / RATE
                    env = min(1.0, t / 0.35) * min(1.0, (count - i) / (0.5 * RATE))
                    v[i] *= env
                add(side, t0, v, 0.045)
        # the arpeggio: sixteenths, plucked, from one speaker to the other
        pool = sorted(notes) + [notes[0] + 12, notes[1] + 12]
        steps = 16 if not ending else 8
        for k in range(steps):
            at = t0 + k * beat / 4 * (1 if not ending else 2)
            if at >= seconds:
                break
            note = pool[ARP[k % len(ARP)] % len(pool)] + 12
            v = tone(hz(note), 0.45, ((1, 1.0), (2, 0.35), (3, 0.18), (5, 0.06)))
            for i in range(len(v)):
                t = i / RATE
                v[i] *= math.exp(-t / 0.11) * min(1.0, t / 0.003)
            pan = 0.5 + 0.32 * math.sin(k * math.pi / 4)
            accent = 1.0 if k % 4 == 0 else 0.72
            add(left, at, v, 0.10 * accent * (1 - pan) * 2)
            add(right, at, v, 0.10 * accent * pan * 2)

        # the bass: round eighths on the root
        if not ending:
            for k in range(8):
                at = t0 + k * beat / 2
                if at >= seconds or at < drums_from - bar / 2:
                    continue
                v = tone(hz(root), beat / 2 * 0.95, ((1, 1.0), (2, 0.4), (3, 0.1)))
                for i in range(len(v)):
                    t = i / RATE
                    v[i] = math.tanh(1.6 * v[i]) * min(1.0, t / 0.005) * math.exp(-t / 0.22)
                add(bass, at, v, 0.16)

    # drums, and the duck under each kick
    duck = [1.0] * n
    kicks = []
    t = drums_from
    while t < drums_to:
        kicks.append(t)
        t += beat
    for at in kicks:
        k = int(0.32 * RATE)
        v, phase = [0.0] * k, 0.0
        for i in range(k):
            tt = i / RATE
            freq = 46 + 74 * math.exp(-tt / 0.035)
            phase += freq * TABLE_SIZE / RATE
            v[i] = SINE[int(phase) % TABLE_SIZE] * math.exp(-tt / 0.13) * min(1.0, tt / 0.002)
        add(left, at, v, 0.42)
        add(right, at, v, 0.42)
        s = int(at * RATE)
        for i in range(int(0.3 * RATE)):
            if s + i < n:
                duck[s + i] = min(duck[s + i], 1 - 0.55 * math.exp(-(i / RATE) / 0.09))
    noise = [random.uniform(-1, 1) for _ in range(int(0.25 * RATE))]
    hat = [noise[i] - noise[i - 1] for i in range(1, int(0.06 * RATE))]
    hat = [x * math.exp(-(i / RATE) / 0.018) for i, x in enumerate(hat)]
    clap = [(noise[i] - 0.6 * noise[i - 2]) * math.exp(-(i / RATE) / 0.07) for i in range(2, int(0.25 * RATE))]
    for j, at in enumerate(kicks):
        add(left, at + beat / 2, hat, 0.05)
        add(right, at + beat / 2, hat, 0.07)
        if j % 2 == 1:
            add(left, at, clap, 0.07)
            add(right, at, clap, 0.07)

    # a short room on the pad and the arpeggio: four combs, a side each
    for side, pad in ((left, pad_l), (right, pad_r)):
        send = [side[i] * 0.5 + pad[i] for i in range(n)]
        wet = [0.0] * n
        for delay_s, fb in ((0.0297, 0.72), (0.0371, 0.70), (0.0411, 0.68), (0.0437, 0.66)):
            d = int(delay_s * RATE * (1.0 if side is left else 1.07))
            buf = [0.0] * n
            for i in range(d, n):
                buf[i] = send[i - d] + fb * buf[i - d]
            for i in range(n):
                wet[i] += buf[i] * 0.06
        for i in range(n):
            side[i] += (pad[i] + bass[i]) * duck[i] + wet[i]

    peak = max(max(abs(x) for x in left), max(abs(x) for x in right)) or 1.0
    gain = 0.89 / peak
    frames = array.array("h")
    for l, r in zip(left, right):
        frames.append(int(max(-1.0, min(1.0, math.tanh(l * gain * 1.1) / math.tanh(1.1))) * 32767))
        frames.append(int(max(-1.0, min(1.0, math.tanh(r * gain * 1.1) / math.tanh(1.1))) * 32767))
    with wave.open(out, "wb") as handle:
        handle.setnchannels(2)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(frames.tobytes())
    print(f"music: {out}, {seconds:.1f} s at {bpm:.0f} bpm", flush=True)


if __name__ == "__main__":
    main()
