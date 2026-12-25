"""Makes the original alert sounds in App/Sounds. Run: python3 Tools/make_sounds.py"""
import pathlib, wave
import numpy as np

RATE = 22050
OUT = pathlib.Path(__file__).resolve().parent.parent / "App" / "Sounds"


def hz(note):  # MIDI note number
    return 440 * 2 ** ((note - 69) / 12)


def tone(note, sec, partials=((1, 1),), attack=.005, decay=3.0, hold=False):
    t = np.arange(int(sec * RATE)) / RATE
    body = sum(a * np.sin(2 * np.pi * hz(note) * m * t) for m, a in partials)
    if hold:
        env = np.minimum(1, np.minimum(t / attack, (sec - t) / .02))
    else:
        env = np.minimum(1, t / attack) * np.exp(-decay * t)
    return body * np.clip(env, 0, 1)


BELL = ((1, 1), (2.01, .45), (2.99, .22), (4.2, .1))
WOOD = ((1, 1), (3.9, .3), (9.2, .08))
SOFT = ((1, 1), (2, .15))
REED = tuple((n, 1 / n) for n in range(1, 10))
SQUARE = tuple((n, 1 / n) for n in range(1, 14, 2))


def score(sec, events):
    out = np.zeros(int(sec * RATE))
    for at, sound in events:
        i = int(at * RATE)
        part = sound[: max(0, len(out) - i)]
        out[i:i + len(part)] += part
    return out


def loop(sec, step, make):
    return score(sec, [(k * step, s) for k in range(int(np.ceil(sec / step))) for s in make(k)])


def sweep(sec, low, high, cycle, partials):
    t = np.arange(int(sec * RATE)) / RATE
    f = low + (high - low) * ((t % cycle) / cycle) ** 1.5
    phase = 2 * np.pi * np.cumsum(f) / RATE
    gap = np.clip((cycle - (t % cycle)) / .05, 0, 1) * np.clip((t % cycle) / .02, 0, 1)
    return sum(a * np.sin(m * phase) for m, a in partials) * gap


def chord(notes, sec, swell):
    t = np.arange(int(sec * RATE)) / RATE
    shape = np.sin(np.pi * np.clip(t / sec, 0, 1)) ** swell
    return sum(np.sin(2 * np.pi * hz(n) * t) + .3 * np.sin(2 * np.pi * hz(n) * 1.003 * t) for n in notes) * shape


drift = [(57, 64, 69), (55, 62, 71), (52, 59, 67), (57, 62, 66)]
walk = [60, 67, 64, 71, 62, 69, 65, 72]
wheel = [72, 76, 79, 83, 81, 79, 76, 74]
SOUNDS = {
    # name: (seconds, loudness, samples)
    "pebble": (1, .45, lambda s: score(s, [(0, tone(79, 1, WOOD, decay=9))])),
    "dew": (2, .4, lambda s: score(s, [(0, tone(84, 1.5, SOFT, decay=4)), (.28, tone(88, 1.7, SOFT, decay=4))])),
    "lantern": (6, .42, lambda s: loop(s, 2, lambda k: [tone([69, 74, 71][k % 3], 2.4, BELL, .03, 1.8)])),
    "tide": (15, .42, lambda s: loop(s, 3.5, lambda k: [chord([(57, 64), (59, 66)][k % 2], 3.8, 2)])),
    "drift": (28, .42, lambda s: loop(s, 5, lambda k: [chord(drift[k % 4], 6, 1.5)])),
    "knock": (2, .7, lambda s: score(s, [(a, tone(64, .4, WOOD, decay=16)) for a in (0, .2, .4, 1.1, 1.3, 1.5)])),
    "chimes": (5, .68, lambda s: loop(s, 2.5, lambda k: [score(2.5, [(i * .22, tone(n, 2, BELL, decay=2.6)) for i, n in enumerate((83, 78, 81, 74))])])),
    "skylark": (8, .66, lambda s: loop(s, 2, lambda k: [score(2, [(i * .11, tone(n, .16, SOFT, decay=9)) for i, n in enumerate((88, 91, 86, 93, 90, 95))])])),
    "carousel": (12, .66, lambda s: loop(s, .3, lambda k: [tone(wheel[(k * 3) % 8], .8, BELL, decay=5)])),
    "footsteps": (20, .68, lambda s: loop(s, .5, lambda k: [tone(walk[k % 8], .6, WOOD, decay=8)])),
    "homeward": (28, .68, lambda s: loop(s, .4, lambda k: [tone(walk[(k * 5 + k // 8) % 8] + 5, 1, BELL, decay=4)] if k % 8 < 6 else [])),
    "signal": (3, .92, lambda s: loop(s, 1, lambda k: [score(1, [(i * .2, tone(81, .13, SQUARE, hold=True)) for i in range(3)])])),
    "klaxon": (6, .95, lambda s: loop(s, .75, lambda k: [tone(57 if k % 2 else 63, .62, REED, hold=True)])),
    "beacon": (10, .95, lambda s: loop(s, 1, lambda k: [score(1, [(0, tone(86, .22, SQUARE, hold=True)), (.26, tone(79, .22, SQUARE, hold=True)), (.52, tone(86, .22, SQUARE, hold=True))])])),
    "updraft": (15, .92, lambda s: sweep(s, 420, 1500, 1.25, ((1, 1), (2, .4), (3, .25)))),
    "hammer": (20, .95, lambda s: loop(s, .25, lambda k: [tone(76, .2, REED, decay=7)] if k % 8 < 6 else [])),
    "relentless": (29, .97, lambda s: loop(s, .5, lambda k: [score(.5, [(i * .125, tone(84 + 3 * (k // 8 % 3) + (i % 2) * 5, .1, SQUARE, hold=True)) for i in range(4)])] if k % 8 != 7 else [])),
}

OUT.mkdir(exist_ok=True)
for name, (sec, level, make) in SOUNDS.items():
    x = make(sec)
    x = x / np.abs(x).max() * level
    fade = int(.05 * RATE)
    x[-fade:] *= np.linspace(1, 0, fade)
    with wave.open(str(OUT / f"{name}.wav"), "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(RATE)
        f.writeframes((x * 32767).astype("<i2").tobytes())
