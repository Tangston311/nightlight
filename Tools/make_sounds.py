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
    "tide": (3, .42, lambda s: score(s, [(0, chord((57, 64), 1.8, 2)), (1.2, chord((59, 66), 1.8, 2))])),
    "drift": (3, .42, lambda s: score(s, [(0, chord(drift[0], 1.8, 1.5)), (1.2, chord(drift[1], 1.8, 1.5))])),
    "knock": (2, .7, lambda s: score(s, [(a, tone(64, .4, WOOD, decay=16)) for a in (0, .2, .4, 1.1, 1.3, 1.5)])),
    "chimes": (5, .68, lambda s: loop(s, 2.5, lambda k: [score(2.5, [(i * .22, tone(n, 2, BELL, decay=2.6)) for i, n in enumerate((83, 78, 81, 74))])])),
    "skylark": (2, .66, lambda s: loop(s, 2, lambda k: [score(2, [(i * .11, tone(n, .16, SOFT, decay=9)) for i, n in enumerate((88, 91, 86, 93, 90, 95))])])),
    "carousel": (3, .66, lambda s: loop(s, .3, lambda k: [tone(wheel[(k * 3) % 8], .8, BELL, decay=5)])),
    "footsteps": (3, .68, lambda s: loop(s, .5, lambda k: [tone(walk[k % 8], .6, WOOD, decay=8)])),
    "homeward": (3, .68, lambda s: loop(s, .4, lambda k: [tone(walk[(k * 5 + k // 8) % 8] + 5, 1, BELL, decay=4)] if k % 8 < 6 else [])),
    "signal": (3, .92, lambda s: loop(s, 1, lambda k: [score(1, [(i * .2, tone(81, .13, SQUARE, hold=True)) for i in range(3)])])),
    "klaxon": (6, .95, lambda s: loop(s, .75, lambda k: [tone(57 if k % 2 else 63, .62, REED, hold=True)])),
    "beacon": (3, .95, lambda s: loop(s, 1, lambda k: [score(1, [(0, tone(86, .22, SQUARE, hold=True)), (.26, tone(79, .22, SQUARE, hold=True)), (.52, tone(86, .22, SQUARE, hold=True))])])),
    "updraft": (3, .92, lambda s: sweep(s, 420, 1500, 1, ((1, 1), (2, .4), (3, .25)))),
    "hammer": (2, .95, lambda s: loop(s, .25, lambda k: [tone(76, .2, REED, decay=7)] if k % 8 < 6 else [])),
    "relentless": (4, .97, lambda s: loop(s, .5, lambda k: [score(.5, [(i * .125, tone(84 + 3 * (k // 8 % 3) + (i % 2) * 5, .1, SQUARE, hold=True)) for i in range(4)])] if k % 8 != 7 else [])),
    "raindrop": (1, .42, lambda s: score(s, [(0, tone(91, .5, SOFT, decay=12)), (.16, tone(86, .8, SOFT, decay=8))])),
    "feather": (2, .4, lambda s: score(s, [(i * .3, tone(n, 1.2, SOFT, .04, 4)) for i, n in enumerate((76, 74, 69))])),
    "glimmer": (2, .4, lambda s: score(s, [(i * .09, tone(n, 1.3, BELL, decay=4.5)) for i, n in enumerate((81, 85, 88, 93))])),
    "harbor": (3, .45, lambda s: score(s, [(0, tone(57, 1.8, BELL, .02, 2)), (1.4, tone(62, 1.6, BELL, .02, 2.2))])),
    "marble": (1, .7, lambda s: score(s, [(a, tone(83, .3, WOOD, decay=22)) for a in (0, .3, .52, .68, .79)])),
    "ripple": (1, .66, lambda s: score(s, [(i * .1, tone(n, .5, BELL, decay=8)) for i, n in enumerate((74, 79, 83, 86))])),
    "copper": (2, .68, lambda s: score(s, [(0, tone(67, 1, BELL, decay=4)), (.45, tone(75, 1.5, BELL, decay=3.2))])),
    "hopscotch": (2, .68, lambda s: score(s, [(a, tone(n, .35, WOOD, decay=11)) for a, n in ((0, 72), (.18, 72), (.45, 79), (.63, 79), (.9, 75), (1.2, 84))])),
    "cricket": (2, .66, lambda s: score(s, [(b + i * .06, tone(96, .05, SOFT, decay=20)) for b in (0, .55, 1.1) for i in range(5)])),
    "porchlight": (3, .68, lambda s: score(s, [(b + i * .24, tone(n, .9, BELL, decay=4)) for b in (0, 1.4) for i, n in enumerate((70, 77, 74))])),
    "dart": (1, .92, lambda s: sweep(s, 1700, 700, .33, ((1, 1), (2, .35)))),
    "buzzer": (1, .93, lambda s: score(s, [(a, tone(59, .38, REED, hold=True)) for a in (0, .48)])),
    "rally": (2, .93, lambda s: score(s, [(a, tone(n, d, SQUARE, hold=True)) for a, n, d in ((0, 72, .14), (.18, 72, .14), (.36, 79, .4), (1, 72, .14), (1.18, 72, .14), (1.36, 84, .5))])),
    "sparks": (2, .92, lambda s: loop(s, .1, lambda k: [tone((93, 86, 98, 89, 95)[(k * 3) % 5], .07, SQUARE, hold=True)] if k % 10 < 7 else [])),
    "foghorn": (3, .95, lambda s: score(s, [(0, tone(46, 1.25, REED, .08, hold=True)), (1.6, tone(46, 1.25, REED, .08, hold=True))])),
    "tripwire": (3, .94, lambda s: loop(s, 1, lambda k: [score(1, [(i * .09, tone(90, .05, SQUARE, hold=True)) for i in range(4)] + [(.45, tone(78, .4, REED, hold=True))])])),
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
