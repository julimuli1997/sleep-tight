"""Acoustic features for one clip, computed locally.

Why this exists: the model never hears the audio. It gets a transcript plus
whatever numbers we compute here. Without them a snoring event reaches the model
as the string "snoring" from a crude duration heuristic, which cannot tell a
quiet rumble from a violent one.

Portability: the predecessor project used macOS `afconvert` + a hand-rolled FFT.
PyAV decodes and numpy computes instead — both are already dependencies of
faster-whisper, so this runs unchanged on a Debian container.

Everything returned is JSON-serialisable and bounded, because it ends up in the
payload that leaves the machine.
"""

from __future__ import annotations

import math
from pathlib import Path
from typing import Any

import av
import numpy as np

# Bands chosen so the numbers are interpretable without a spectrogram:
#   low     — chest rumble, snoring fundamental
#   speech  — telephone band, where speech lives
#   mid     — hiss, mouth noise, some snoring harmonics
#   high    — room noise, rustling, air conditioning
BANDS: dict[str, tuple[float, float]] = {
    "low_60_300": (60.0, 300.0),
    "speech_300_3400": (300.0, 3400.0),
    "mid_3400_8000": (3400.0, 8000.0),
    "high_8000_16000": (8000.0, 16000.0),
}

# Clips are 30 s at 16 kHz. Anything longer is truncated: an analysis of the
# first 30 s is what the clip is for, and it bounds CPU on a small guest.
MAX_SECONDS = 30.0
_FRAME = 1024
_HOP = 512

# Keys that may leave the machine. A whitelist, not a blacklist: internal fields
# added later must not leak just because they happen to be in the dict.
METRIC_KEYS = (
    "duration_seconds",
    "sample_rate",
    "peak_dbfs",
    "rms_dbfs",
    "zcr_per_second",
    "spectral_centroid_hz",
    "band_energy_db",
)


def _db(amplitude: float) -> float:
    """Amplitude → dBFS, floored at -160 so silence is not -inf."""
    if amplitude <= 0:
        return -160.0
    return max(-160.0, 20.0 * math.log10(amplitude))


def _to_mono_f32(frame: av.AudioFrame) -> np.ndarray:
    """Decoded frame → mono float32 in -1..1, whatever the source layout was."""
    data = frame.to_ndarray()
    if data.ndim == 2:
        # PyAV gives (channels, samples) for planar, (1, samples*ch) for packed.
        channels = len(frame.layout.channels)
        if data.shape[0] == channels:
            data = data.mean(axis=0)
        else:
            data = data.reshape(-1)
    else:
        data = data.reshape(-1)
    audio = data.astype(np.float32)
    if audio.size and float(np.max(np.abs(audio))) > 1.5:
        audio /= 32768.0  # int16 source
    return audio


def analyse(path: Path, max_seconds: float = MAX_SECONDS) -> dict[str, Any] | None:
    """Return acoustic metrics for a clip, or None when it cannot be decoded.

    None is the honest answer for a truncated/corrupt file: the caller stores
    nothing and the payload simply has no metrics for that event.
    """
    try:
        with av.open(str(path)) as container:
            stream = next((s for s in container.streams if s.type == "audio"), None)
            if stream is None:
                return None
            rate = int(stream.rate or 0) or 16000
            limit = int(rate * max_seconds)
            chunks: list[np.ndarray] = []
            taken = 0
            for frame in container.decode(stream):
                chunk = _to_mono_f32(frame)
                chunks.append(chunk)
                taken += chunk.size
                if taken >= limit:
                    break
    except (av.error.FFmpegError, OSError, ValueError):
        return None

    if not chunks:
        return None

    audio = np.concatenate(chunks)[:limit]
    if audio.size < _FRAME:
        return None

    peak = float(np.max(np.abs(audio)))
    rms = float(np.sqrt(np.mean(np.square(audio, dtype=np.float64))))

    # Zero crossings via sign *classes*, not np.sign: a sample that is exactly 0
    # (which a digitally generated tone has) would otherwise count as two
    # transitions (+ → 0 → −) and double the rate. Real audio rarely hits 0
    # exactly, but the metric should not depend on that.
    nonnegative = audio >= 0
    crossings = int(np.count_nonzero(nonnegative[1:] != nonnegative[:-1]))
    zcr = crossings / audio.size * rate

    # Frame-wise power spectrum, averaged: one FFT over the whole clip would let a
    # single click dominate every band.
    window = np.hanning(_FRAME).astype(np.float32)
    freqs = np.fft.rfftfreq(_FRAME, 1.0 / rate)
    power_sum = np.zeros_like(freqs, dtype=np.float64)
    frames = 0
    for start in range(0, audio.size - _FRAME + 1, _HOP):
        segment = audio[start : start + _FRAME] * window
        power_sum += np.abs(np.fft.rfft(segment)) ** 2
        frames += 1
    if frames == 0:
        return None
    power = power_sum / frames
    total = float(power.sum())

    centroid = float((power * freqs).sum() / total) if total > 0 else 0.0
    band_energy = {}
    for name, (low, high) in BANDS.items():
        mask = (freqs >= low) & (freqs < high)
        band = float(power[mask].sum())
        band_energy[name] = round(10.0 * math.log10(band) if band > 0 else -160.0, 1)

    return {
        "duration_seconds": round(audio.size / rate, 2),
        "sample_rate": rate,
        "peak_dbfs": round(_db(peak), 1),
        "rms_dbfs": round(_db(rms), 1),
        "zcr_per_second": round(zcr, 1),
        "spectral_centroid_hz": round(centroid, 1),
        "band_energy_db": band_energy,
    }


def whitelisted(metrics: Any) -> dict[str, Any]:
    """Only the documented keys survive — used before anything leaves the machine."""
    if not isinstance(metrics, dict):
        return {}
    return {key: metrics[key] for key in METRIC_KEYS if key in metrics}
