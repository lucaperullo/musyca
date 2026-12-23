"""Eight short pieces for the live demo on the website, played on the instruments of the launch sound.

    python3 branding/songs.py      (needs numpy, scipy and ffmpeg)

Composed and synthesised here, so the demo borrows nobody's music. Each one is a chord progression, a
picking pattern and a melody drawn from the chords, always the same because the dice are seeded.
"""

import json
import math
import subprocess
import tempfile
from pathlib import Path

import numpy as np
from scipy.io import wavfile

from sound import RATE, ROOT, Mix, pad, thump, tone

OUT = ROOT / "website" / "demo" / "songs"
MAJOR, MINOR = (0, 2, 4, 7, 9), (0, 3, 5, 7, 10)
M, m, M7, m7, s2 = (0, 4, 7), (0, 3, 7), (0, 4, 7, 11), (0, 3, 7, 10), (0, 2, 7)

# name: beats a minute, key (from A at 220), scale, chords, picking (steps of a bar in eighths), drums, bars
SONGS = {
    "porch-light": (84, -3, MAJOR, [(0, M7), (5, M7), (9, m7), (7, s2)], [0, 2, 1, 2, 3, 2, 1, 2], "soft", 22),
    "paper-boats": (96, 2, MAJOR, [(0, s2), (9, m7), (5, M7), (5, M)], [0, 1, 2, 3, 2, 1, 2, 3], "soft", 26),
    "half-moon": (66, 0, MINOR, [(0, m7), (8, M7), (3, M7), (10, M)], [0, None, 2, 1, None, 3, 2, None], "none", 18),
    "open-doors": (104, -5, MAJOR, [(0, M), (7, M), (9, m), (5, M7)], [0, 2, 3, 1, 2, 3, 1, 2], "walk", 28),
    "low-hills": (90, 0, MAJOR, [(0, M), (4, m7), (5, M7), (7, s2)], [0, 1, 2, 1, 3, 1, 2, 1], "walk", 24),
    "weather": (76, 5, MINOR, [(0, m7), (5, m7), (8, M7), (7, m7)], [0, 3, 2, 3, 1, 3, 2, 3], "none", 20),
    "first-light": (112, 2, MAJOR, [(0, M7), (5, M7), (0, M7), (7, s2)], [0, 2, None, 3, 1, None, 2, 3], "walk", 30),
    "groove-study": (100, 5, MAJOR, [(0, M7), (9, m7), (2, m7), (7, M)], [0, 1, 2, 3, 3, 2, 1, 0], "walk", 26),
}


def pitch(key, step):
    return 220 * 2 ** ((key + step) / 12)


def shaker(dice, level):
    n = np.arange(int(.09 * RATE)) / RATE
    noise = np.diff(dice.normal(size=(len(n) + 1, 2)), axis=0)
    return noise * (np.exp(-n * 60) * np.minimum(n / .004, 1))[:, None] * level


def play(name):
    speed, key, scale, chords, picking, drums, bars = SONGS[name]
    dice = np.random.default_rng(sum(map(ord, name)))
    beat, bar = 60 / speed, 240 / speed
    mix = Mix(bars * bar + 3.5)
    # A few bars of melody that come back, as a tune does.
    walk, phrases = 2, []
    for _ in range(4):
        phrase = []
        for spot in (0, 1.5, 2, 3) if dice.random() < .6 else (0, 1, 2.5, 3.5):
            walk = int(np.clip(walk + dice.choice([-2, -1, 1, 1, 2]), 0, 9))
            phrase.append((spot, walk, dice.random()))
        phrases.append(phrase)
    for at in range(bars):
        start, (root, shape) = at * bar + .15, chords[at % len(chords)]
        rise = min(1, (at + 1) / 4) * min(1, (bars - at) / 3)
        for i, step in enumerate(shape):
            mix.add(pad(pitch(key, root + step - (12 if i == 0 else 0)), bar * 1.25, bar * .3, 1.1), start, .032 * rise, (i - 1) * .4, .7)
        if at > 1:
            for spot in (0, 2.5) if drums == "walk" else (0,):
                mix.add(tone(pitch(key, root - 24 if key + root > 4 else root - 12), 1.6, .012, .5), start + spot * beat, .3 * rise, 0, .1)
        for i, step in enumerate(picking):
            if step is None or at >= bars - 1:
                continue
            up = shape[step % len(shape)] + 12 * (step // len(shape))
            mix.add(tone(pitch(key, root + up), 1.5, .006, .7), start + i * beat / 2 + dice.normal() * .006,
                    (.17 if i % 4 else .23) * rise, math.sin(i * 1.7) * .5, .35)
        if 3 < at < bars - 1 and at % 8 != 7:
            for spot, note, luck in phrases[at % 4]:
                if luck > .18:
                    mix.add(tone(pitch(key, 12 + scale[note % 5] + 12 * (note // 5)), 2.2, .008, .9),
                            start + spot * beat + dice.normal() * .008, .26, .12, .55)
        if drums != "none" and 3 < at < bars - 2:
            for spot in (0, 2) if drums == "walk" else (0,):
                mix.add(thump(), start + spot * beat, .34, 0, .05)
            for i in range(8):
                mix.add(shaker(dice, .035 if i % 2 else .018), start + i * beat / 2, 1, .35, .2)
    for i, step in enumerate(chords[0][1]):
        mix.add(tone(pitch(key, step + (12 if i else 0)), 3.2, .01, .8), bars * bar + .15 + i * .07, .3, (i - 1) * .3, .7)
    return mix.master(.72)


OUT.mkdir(parents=True, exist_ok=True)
lengths = {}
for name in SONGS:
    music = play(name)
    lengths[name] = round(len(music) / RATE, 2)
    with tempfile.TemporaryDirectory() as room:
        raw = Path(room) / "song.wav"
        wavfile.write(raw, RATE, (np.clip(music, -1, 1) * 32767).astype(np.int16))
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", raw, "-ar", "44100", "-b:a", "96k", OUT / f"{name}.mp3"], check=True)
(OUT / "songs.json").write_text(json.dumps(lengths, indent=1) + "\n")
print(lengths)
