"""The launch sound, played by the same score as the launch animation.

    python3 branding/sound.py      (needs numpy, scipy and ffmpeg)

A soft tone sounds each time the groove reaches a turn: up to the first crown, down through the
bowl, up to the second crown, and home on a warm chord. On the first launch each letter adds one
note of a harp run. Leaving is a swell that opens with the arch and ends on a high, quiet bell.
Everything is synthesised here, so there are no samples to license.
"""

import math
import subprocess

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, fftconvolve, sosfilt

from brand import ARCH, BOWL, FOOT, PITCH, ROOT, SCORE, TURN

HERE = ROOT / "branding" / "sound"
DESKTOP = ROOT / "desktop" / "src" / "sound"
ANDROID = ROOT / "android" / "res" / "raw"
IPHONE = ROOT / "iphone" / "App" / "Sound"
SITE = ROOT / "website" / "sound"

RATE = 48000
S = SCORE
D3, A3, D4, FS4, A4, B4, D5, E5, FS5, A5, B5, D6, FS6, A6 = (
    440 * 2 ** (n / 12) for n in (-19, -12, -7, -3, 0, 2, 5, 7, 9, 12, 14, 17, 21, 24))
random = np.random.default_rng(7)


def clock(seconds):
    return np.arange(int(seconds * RATE)) / RATE


def ease(x):
    x = np.clip(x, 0, 1)
    return x ** 3 * (x * (6 * x - 15) + 10)


class Mix:
    def __init__(self, seconds):
        self.dry = np.zeros((int(seconds * RATE), 2))
        self.wet = np.zeros_like(self.dry)

    def add(self, sound, at, gain=1.0, pan=0.0, room=.4):
        """Pan runs from -1 to 1. Room is how much goes to the reverb."""
        if sound.ndim == 1:
            angle = (pan + 1) * math.pi / 4
            sound = np.stack([sound * math.cos(angle), sound * math.sin(angle)], 1) * math.sqrt(2)
        # Every sound ends at zero, or the cut would click
        release = len(sound) // 6
        sound = sound.copy()
        sound[-release:] *= (1 - ease(np.linspace(0, 1, release)))[:, None]
        start = max(0, int(at * RATE))
        sound = sound[: len(self.dry) - start] * gain
        self.dry[start:start + len(sound)] += sound
        self.wet[start:start + len(sound)] += sound * room

    def master(self, peak):
        """A soft hall, then a gentle ceiling."""
        n = clock(1.9)
        hall = random.normal(size=(len(n), 2)) * np.exp(-n * 3.4)[:, None]
        hall = sosfilt(butter(2, [240, 5200], "band", fs=RATE, output="sos"), hall, axis=0)
        hall *= ease(n / .03)[:, None]
        hall /= np.sqrt((hall ** 2).sum(0))
        tail = np.stack([fftconvolve(self.wet[:, c], hall[:, c])[: len(self.wet)]
                         for c in (0, 1)], 1)
        tail = np.roll(tail, int(.018 * RATE), 0)
        tail[: int(.018 * RATE)] = 0
        out = sosfilt(butter(2, 45, "high", fs=RATE, output="sos"), self.dry + tail, axis=0)
        out = np.tanh(out / np.abs(out).max() * 1.1) / math.tanh(1.1) * peak
        fade = int(.25 * RATE)
        out[-fade:] *= (1 - ease(np.linspace(0, 1, fade)))[:, None]
        return out


def tone(pitch, length=2.2, soft=.007, bright=1.0):
    """Between a kalimba and an electric piano, with a little drift between the ears."""
    n = clock(length)
    ears = []
    for detune in (-.0007, .0007):
        f = pitch * (1 + detune)
        body = np.sin(2 * math.pi * f * n) * np.exp(-n * 2.6)
        body += .30 * bright * np.sin(2 * math.pi * 2 * f * n + .4) * np.exp(-n * 4.6)
        body += .10 * bright * np.sin(2 * math.pi * 3 * f * n) * np.exp(-n * 7.5)
        body += .05 * bright * np.sin(2 * math.pi * 5.4 * f * n) * np.exp(-n * 30)
        ears.append(body * ease(n / soft))
    return np.stack(ears, 1)


def side(sound, pan):
    angle = (pan + 1) * math.pi / 4
    return sound * np.array([math.cos(angle), math.sin(angle)]) * math.sqrt(2)


def pad(pitch, length, rise, fall):
    n = clock(length)
    ears = []
    for spread in (-.0016, .0016):
        voice = sum(np.sin(2 * math.pi * pitch * k * (1 + spread * (1 if k % 2 else -1)) * n + k)
                    / k ** 2.1 for k in range(1, 7))
        ears.append(voice)
    return np.stack(ears, 1) * (ease(n / rise) * np.exp(-np.maximum(n - rise, 0) * fall))[:, None]


def thump():
    """Felt more than heard: the groove lands."""
    n = clock(.5)
    sweep = 2 * math.pi * np.cumsum(52 + 46 * np.exp(-n * 26)) / RATE
    return np.sin(sweep) * np.exp(-n * 11) * ease(n / .006)


def air(centre, level):
    """Filtered breath whose pitch and level follow curves."""
    noise = random.normal(size=(len(centre), 2))
    out = np.zeros_like(noise)
    low, band = np.zeros(2), np.zeros(2)
    warp = 2 * np.sin(math.pi * np.minimum(centre, 7500) / RATE)
    for i in range(len(centre)):  # state variable filter, so that it can glide
        low = low + warp[i] * band
        high = noise[i] - low - .9 * band
        band = band + warp[i] * high
        out[i] = band
    return out * level[:, None]


def turns():
    """When the pen reaches the first crown, the bowl, the second crown and the end."""
    leg, half, gap = FOOT - ARCH, math.pi * (TURN + PITCH) / 2, BOWL - ARCH
    dip = math.pi * (TURN - PITCH) / 2
    marks = np.cumsum([leg + half, half + gap + dip, dip + gap + half, half + leg])
    n = np.linspace(0, 1, 20001)
    drawn = ease(n)
    return [S["begin"] + (S["drawn"] - S["begin"] + .1) * n[np.searchsorted(drawn, m / marks[-1])]
            for m in marks[:3]] + [S["drawn"]]


def arrival(first):
    mix = Mix(4.6 if first else 3.4)
    one, two, three, home = turns()

    # The pen on the record: a breath that rises and falls with the line, quick where it is quick
    n = clock(S["drawn"] + .3)
    part = (n - S["begin"]) / (S["drawn"] - S["begin"] + .1)
    speed = np.clip(30 * part ** 2 * (1 - part) ** 2, 0, None) * ((part > 0) & (part < 1))
    height = np.interp(n, [S["begin"], one, two, three, home], [0, 1, .05, 1, .15])
    mix.add(air(900 * 2 ** (height * 1.3), speed / 1.9), 0, .035, room=.5)

    for at, pitch, pan, gain in ((one, FS4, -.45, .50), (two, D4, 0, .46), (three, A4, .45, .54)):
        mix.add(side(tone(pitch), pan), at, gain, room=.45)

    mix.add(thump(), home, .50, room=.08)
    for pitch, pan, gain in ((D3, 0, .30), (A3, -.3, .24), (D4, .25, .30), (FS4, -.2, .20),
                             (E5, .35, .13)):
        mix.add(side(pad(pitch, 2.3, .11, 1.5), pan), home - .05, gain * .55, room=.5)
    mix.add(tone(D5, bright=.7), home, .34, room=.6)

    if first:
        # The name: one note a letter, left to right, and a last high one
        for i, pitch in enumerate((D5, E5, FS5, A5, B5)):
            at = S["write"] + i * S["letterStep"] + .2
            mix.add(side(tone(pitch, 1.8, bright=.6), -.4 + .2 * i), at, .23, room=.7)
        mix.add(side(tone(D6, 2.2, bright=.4), .1), S["write"] + 5 * S["letterStep"] + .34, .24,
                room=.9)
        for pitch, pan in ((D3, 0), (B4 / 2, -.3), (FS4, .3)):
            mix.add(side(pad(pitch, 2.2, .3, 1.3), pan), S["write"] + .25, .13, room=.6)
    return mix.master(.34 if first else .40)


def departure():
    """Starts when the groove begins to run out. The arch is open at the end of the score."""
    mix = Mix(2.9)
    opened = S["leaveTime"]
    mix.add(side(tone(A4, 1.2, bright=.5), -.3), .02, .20, room=.6)

    n = clock(opened + .5)
    widen = np.clip((n - S["openFrom"] * .5) / (opened - S["openFrom"] * .5), 0, 1)
    shut = 1 - ease((n - opened * .93) / .3)
    mix.add(air(260 * 2 ** (widen ** 1.6 * 4.1), widen ** 2.2 * shut), 0, .16, room=.55)
    for pitch, pan in ((D3, 0), (A3, -.4), (D4, .4), (FS4, -.2), (A4, .2), (E5, 0)):
        k = np.arange(1, 9)
        glow = np.stack([
            sum(np.sin(2 * math.pi * pitch * h * (1 + e * .0014) * n + h) / h ** 2
                * np.clip(widen * 9 - h + 1, 0, 1) for h in k) for e in (-1, 1)], 1)
        mix.add(side(glow * (widen ** 2 * shut)[:, None], pan), 0, .11, room=.6)

    mix.add(thump(), opened * .86, .30, room=.1)
    for i, (pitch, pan) in enumerate(((D5, -.3), (A5, .3), (D6, 0), (FS6, .15))):
        mix.add(side(tone(pitch, 1.9, bright=.45), pan), opened * .84 + i * .035,
                (.26, .20, .17, .07)[i], room=.9)
    return mix.master(.40)


def save(name, sound):
    """Every app gets the same sound in the format it plays best."""
    source = HERE / f"{name}.wav"
    HERE.mkdir(exist_ok=True)
    wavfile.write(source, RATE, (np.clip(sound, -1, 1) * 32767).astype(np.int16))

    def convert(path, *how):
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", source, *how, path], check=True)

    apple = {"arrival": "Arrival", "arrivalfirst": "ArrivalFirst", "departure": "Departure"}[name]
    convert(DESKTOP / f"{name}.flac")
    convert(ANDROID / f"{name}.wav", "-c", "copy")
    convert(IPHONE / f"{apple}.caf", "-c:a", "alac")
    if name != "arrival":  # the page always arrives for the first time
        convert(SITE / f"{name}.mp3", "-b:a", "160k")


if __name__ == "__main__":
    print("Turns at", [round(float(t), 3) for t in turns()])
    save("arrival", arrival(False))
    save("arrivalfirst", arrival(True))
    save("departure", departure())
