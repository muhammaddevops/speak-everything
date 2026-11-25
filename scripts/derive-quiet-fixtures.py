"""Derives the quiet-microphone clips from the committed voice clips (no new recordings):

- quiet-*:  a voice 30-36 dB quieter, over room noise, as a laptop's built-in microphone hears
            you from arm's length;
- fade-*:   two sentences in one recording, the second 12 dB quieter (trailing off);
- ptt-*:    push-to-talk as it really goes: you talk for nearly the whole recording, the room's
            echo fills the gaps between words, the last word is softer and the recording ends
            right after it;
- none-room-*: room noise with keyboard clicks or breathing, which must give no text.

Called by make-fixtures.sh; appends to manifest.tsv. Seeded, so reruns give the same files.
Usage: python3 -I derive-quiet-fixtures.py <fixtures dir>
"""
import array, math, random, sys, wave

OUT = sys.argv[1]
SR = 16000
rng = random.Random(20261125)


def load(name):
    with wave.open(f"{OUT}/{name}.wav") as w:
        assert w.getframerate() == SR and w.getnchannels() == 1 and w.getsampwidth() == 2
        data = array.array("h", w.readframes(w.getnframes()))
    return [s / 32768.0 for s in data]


def write(name, samples):
    data = array.array("h", (max(-32768, min(32767, int(s * 32767))) for s in samples))
    with wave.open(f"{OUT}/{name}.wav", "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(data.tobytes())


def gain(samples, db):
    g = 10 ** (db / 20)
    return [s * g for s in samples]


def room(n, rms_db=-62.0, r=None):
    """Low-pass filtered noise, closer to a quiet room than white hiss."""
    r = r or rng
    out, y = [], 0.0
    for _ in range(n):
        y = 0.9 * y + 0.1 * r.gauss(0, 1)
        out.append(y)
    rms = math.sqrt(sum(s * s for s in out) / n)
    return gain([s / rms for s in out], rms_db)


def mix(*tracks):
    n = max(len(t) for t in tracks)
    return [sum(t[i] for t in tracks if i < len(t)) for i in range(n)]


def silence(seconds):
    return [0.0] * int(seconds * SR)


def frame_levels(samples, n=480):
    return [math.sqrt(sum(s * s for s in samples[i:i + n]) / n) for i in range(0, len(samples) - n + 1, n)]


def speech_only(samples):
    """Cuts a clip to its speech: the 30 ms frames within 40 dB of the loudest."""
    levels = frame_levels(samples)
    top = max(levels)
    loud = [i for i, v in enumerate(levels) if v > top / 100]
    return samples[loud[0] * 480:(loud[-1] + 1) * 480]


def echo(samples, wet=0.5):
    """A small room's reverberation (Schroeder: four combs, two all-passes; RT60 about 0.5 s)."""
    out = [0.0] * len(samples)
    for delay_ms, g in ((29.7, 0.80), (37.1, 0.79), (41.1, 0.78), (43.7, 0.77)):
        d = int(delay_ms * SR / 1000)
        buf, k = [0.0] * d, 0
        for i, s in enumerate(samples):
            y = buf[k]
            buf[k] = s + g * y
            out[i] += y
            k = (k + 1) % d
    for delay_ms in (5.0, 1.7):
        d = int(delay_ms * SR / 1000)
        buf, k, g = [0.0] * d, 0, 0.7
        for i in range(len(out)):
            b = buf[k]
            y = -g * out[i] + b
            buf[k] = out[i] + g * y
            out[i] = y
            k = (k + 1) % d
    return [a + wet * b / 4 for a, b in zip(samples, out)]


def text_of(name):
    for line in open(f"{OUT}/manifest.tsv", encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if f[0] == f"{name}.wav":
            return f[1], f[2]
    raise SystemExit(f"{name}.wav is not in manifest.tsv")


rows = []

for name, db in [("en-standup", -30), ("en-report", -30), ("en-ship", -30), ("en-remind", -30),
                 ("en-names", -30), ("en-gb-settings", -30), ("en-fox", -36), ("en-au-shopping", -36),
                 ("en-ie-train", -36), ("en-in-review", -36), ("fr-table", -30), ("de-meeting", -30)]:
    lang, text = text_of(name)
    voice = silence(0.3) + gain(load(name), db) + silence(0.3)
    write(f"quiet-{name[3:]}", mix(voice, room(len(voice))))
    rows.append((f"quiet-{name[3:]}.wav", lang, text))

for a, b in [("en-standup", "en-report"), ("en-ship", "en-remind"), ("en-fox", "en-names"),
             ("en-gb-settings", "en-ie-train")]:
    _, ta = text_of(a)
    _, tb = text_of(b)
    voice = silence(0.3) + gain(load(a), -24) + silence(0.4) + gain(load(b), -36) + silence(0.3)
    write(f"fade-{a[3:]}-{b[3:]}", mix(voice, room(len(voice))))
    rows.append((f"fade-{a[3:]}-{b[3:]}.wav", "en", f"{ta} {tb}"))

# Keyboard clicks: short decaying bursts, louder than the quiet voices above.
clicks = room(3 * SR)
for k in range(7):
    at = int((0.3 + 0.37 * k) * SR)
    for i in range(int(0.006 * SR)):
        clicks[at + i] += 0.12 * math.exp(-i / 20) * rng.uniform(-1, 1)
write("none-room-clicks", clicks)
rows.append(("none-room-clicks.wav", "none", ""))

# Breathing: two soft, slow swells of filtered noise.
breath = room(3 * SR)
for start in (0.5, 1.9):
    n = int(0.45 * SR)
    burst = room(n, rms_db=-50)
    for i in range(n):
        breath[int(start * SR) + i] += burst[i] * math.sin(math.pi * i / n)
write("none-room-breath", breath)
rows.append(("none-room-breath.wav", "none", ""))

# Push-to-talk, at the levels measured on a MacBook Pro's built-in microphone: voice about
# -22 dBFS, room -63 dBFS, and the echo between words about 12 dB under the voice. The last
# 0.6 s fades by 12 dB, like a falling last word, and the key is let go 50 ms after it.
ptt_rng = random.Random(20261126)
for name in ["en-standup", "en-report", "en-ship", "en-remind", "en-names", "en-ie-train",
             "en-in-review", "de-meeting"]:
    lang, text = text_of(name)
    speech = speech_only(load(name))
    fade = int(0.6 * SR)
    start = len(speech) - fade
    speech = [s * 10 ** (-12 / 20 * max(0.0, (i - start) / fade)) for i, s in enumerate(speech)]
    wet = echo(speech)
    levels = sorted(frame_levels(wet))
    wet = gain(wet, -22 - 20 * math.log10(levels[len(levels) * 9 // 10]))
    voice = silence(0.1) + wet[:len(speech) + int(0.05 * SR)]
    write(f"ptt-{name[3:]}", mix(voice, room(len(voice), rms_db=-63, r=ptt_rng)))
    rows.append((f"ptt-{name[3:]}.wav", lang, text))

with open(f"{OUT}/manifest.tsv", "a", encoding="utf-8") as m:
    for row in rows:
        m.write("\t".join(row) + "\n")
print(f"Derived {len(rows)} quiet-microphone clips")
