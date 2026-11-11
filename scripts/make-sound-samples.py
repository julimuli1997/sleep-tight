#!/usr/bin/env python3
"""Generate the bundled sound samples — synthesised, so nothing has to be licensed.

Four loops, one per category, each ~30 s, stereo, seamless: the tail is crossfaded
into the head so the loop point cannot click. That crossfade is the same trick the
app's "soften loop point" option applies to imported files, and it is why a
synthesised sample is a fair reference for the player.

    uv run --with numpy python3 scripts/make-sound-samples.py

Writes `ios/SleepTracker/Resources/Sounds/<category>.wav`, then converts each to
`.m4a` (AAC 96 kbit/s) with `afconvert` and deletes the WAV. Only the `.m4a` files
ship; the script is here so the samples are reproducible instead of mysterious
binaries in the tree.

Design notes, per loop:

* **rain** — high-passed pink noise plus sparse droplet transients and a slow swell.
* **water** — brown noise through a speech-band filter: a stream running over stones.
* **waves** — brown noise with a slow amplitude cycle at exactly 4 periods per loop,
  so the swell does not stutter at the seam.
* **fan** — low-passed white noise with a faint 0.3 Hz beat: the boring sound that
  actually puts people to sleep.
"""

from __future__ import annotations

import math
import random
import struct
import subprocess
import wave
from pathlib import Path

import numpy as np

SAMPLE_RATE = 44_100
SECONDS = 30
CROSSFADE = int(1.5 * SAMPLE_RATE)      # seam length, also the app's default softening
OUT_DIR = Path(__file__).resolve().parent.parent / "ios/SleepTracker/Resources/Sounds"
TARGET_PEAK = 10 ** (-3 / 20)           # -3 dBFS
TARGET_RMS = 10 ** (-20 / 20)           # -20 dBFS: ambience, not an alarm


def white(n: int, rng: np.random.Generator) -> np.ndarray:
    return rng.normal(0.0, 1.0, n)


def pink(n: int, rng: np.random.Generator) -> np.ndarray:
    """Pink noise by summing octave-spaced low-passed white noise (fast, no FFT)."""
    out = np.zeros(n)
    for octave in range(1, 9):
        block = white(n, rng)
        # crude one-pole low-pass, per octave band
        alpha = 1.0 / (2 ** octave)
        filtered = np.empty(n)
        acc = 0.0
        for i in range(n):
            acc += alpha * (block[i] - acc)
            filtered[i] = acc
        out += filtered * (2 ** (octave - 1)) ** 0.5
    return out


def brown(n: int, rng: np.random.Generator) -> np.ndarray:
    """Integrated white noise with leak, i.e. the 1/f² rumble under water."""
    steps = np.cumsum(white(n, rng))
    leak = np.linspace(1.0, 0.0, n)  # pull the drift back so it cannot run away
    out = steps - np.linspace(0, steps[-1], n)
    return out * (0.5 + 0.5 * leak)


def lowpass(signal: np.ndarray, cutoff_hz: float) -> np.ndarray:
    alpha = 1.0 / (1.0 + SAMPLE_RATE / (2 * math.pi * cutoff_hz))
    out = np.empty_like(signal)
    acc = 0.0
    for i, value in enumerate(signal):
        acc += alpha * (value - acc)
        out[i] = acc
    return out


def highpass(signal: np.ndarray, cutoff_hz: float) -> np.ndarray:
    return signal - lowpass(signal, cutoff_hz)


def droplets(n: int, rng: np.random.Generator) -> np.ndarray:
    """Sparse decaying clicks: rain on a window, not a hiss generator."""
    out = np.zeros(n)
    for _ in range(int(SECONDS * 18)):
        start = rng.integers(0, n)
        length = int(SAMPLE_RATE * rng.uniform(0.004, 0.02))
        end = min(n, start + length)
        envelope = np.exp(-np.linspace(0, 6, end - start))
        out[start:end] += envelope * rng.uniform(0.15, 0.5)
    return out


def swell(n: int, hz: float, depth: float, phase: float = 0.0) -> np.ndarray:
    t = np.arange(n) / SAMPLE_RATE
    return 1.0 - depth * (0.5 + 0.5 * np.sin(2 * math.pi * hz * t + phase))


def loopify(signal: np.ndarray, crossfade: int) -> np.ndarray:
    """Crossfade the tail into the head, then drop the tail: the loop cannot click."""
    body = signal[:-crossfade].copy()
    ramp = np.linspace(0.0, 1.0, crossfade)
    body[:crossfade] = signal[:-crossfade][:crossfade] * ramp + signal[-crossfade:] * (1 - ramp)
    return body


def normalise(signal: np.ndarray) -> np.ndarray:
    peak = np.max(np.abs(signal)) or 1.0
    signal = signal / peak * TARGET_PEAK
    rms = math.sqrt(float(np.mean(signal ** 2))) or 1.0
    return signal / rms * TARGET_RMS


def stereo(mono: np.ndarray, rng: np.random.Generator) -> np.ndarray:
    """Tiny L/R delay and level difference: mono ambience sounds like a test tone."""
    delay = int(SAMPLE_RATE * 0.0007)
    left = mono
    right = np.concatenate([np.zeros(delay), mono[:-delay]]) * 0.97
    right += rng.normal(0.0, 0.0005, len(right))
    return np.stack([left, right], axis=1)


def build(category: str, rng: np.random.Generator) -> np.ndarray:
    n = SECONDS * SAMPLE_RATE
    if category == "rain":
        base = lowpass(highpass(pink(n, rng), 500), 9_000)
        base *= swell(n, 0.07, 0.25)
        base += droplets(n, rng) * 0.8
    elif category == "water":
        base = lowpass(brown(n, rng), 2_500)
        base = highpass(base, 120)
        base *= swell(n, 0.11, 0.15)
    elif category == "waves":
        base = lowpass(brown(n, rng), 900)
        base *= swell(n, 4 / SECONDS, 0.75)      # exactly four swells per loop
    elif category == "fan":
        base = lowpass(white(n, rng), 1_400)
        base *= swell(n, 0.3, 0.18)
    else:
        raise SystemExit(f"unknown category {category}")
    return normalise(loopify(base, CROSSFADE))


def write_wav(path: Path, frames: np.ndarray) -> None:
    pcm = np.clip(frames, -1.0, 1.0)
    ints = (pcm * 32767).astype("<i2")
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(2)
        handle.setsampwidth(2)
        handle.setframerate(SAMPLE_RATE)
        handle.writeframes(ints.tobytes())


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for index, category in enumerate(("rain", "water", "waves", "fan")):
        rng = np.random.default_rng(20261111 + index)   # reproducible output
        random.seed(20261111 + index)
        frames = stereo(build(category, rng), rng)
        wav = OUT_DIR / f"{category}.wav"
        m4a = OUT_DIR / f"{category}.m4a"
        write_wav(wav, frames)
        subprocess.run(
            ["afconvert", "-f", "m4af", "-d", "aac", "-b", "96000", str(wav), str(m4a)],
            check=True,
        )
        wav.unlink()
        seconds = frames.shape[0] / SAMPLE_RATE
        print(f"{category:6s} {seconds:5.1f}s  {m4a.stat().st_size / 1024:7.0f} KB  {m4a.name}")


if __name__ == "__main__":
    main()
