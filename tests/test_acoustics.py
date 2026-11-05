"""Acoustic feature extraction: known signals in, known numbers out."""

import io
import math
import struct
import wave

from app.services import acoustics, privacy

RATE = 16000


def write_tone(path, frequency: float, seconds: float = 2.0, amplitude: float = 0.5) -> None:
    frames = b"".join(
        struct.pack("<h", int(amplitude * 32767 * math.sin(2 * math.pi * frequency * (i / RATE))))
        for i in range(int(RATE * seconds))
    )
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(frames)


def write_silence(path, seconds: float = 2.0) -> None:
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(b"\x00\x00" * int(RATE * seconds))


def test_tone_centroid_peak_and_bands(tmp_path):
    """A 1 kHz tone at half scale: -6 dBFS, centroid at 1 kHz, energy in the speech band."""
    clip = tmp_path / "tone.wav"
    write_tone(clip, 1000.0, amplitude=0.5)

    metrics = acoustics.analyse(clip)
    assert metrics is not None

    assert metrics["sample_rate"] == RATE
    assert abs(metrics["duration_seconds"] - 2.0) < 0.05
    assert abs(metrics["peak_dbfs"] - (-6.0)) < 0.6
    # RMS of a sine at amplitude A is A/sqrt(2): -6 dBFS peak → -9 dBFS RMS.
    assert abs(metrics["rms_dbfs"] - (-9.0)) < 0.6
    assert abs(metrics["spectral_centroid_hz"] - 1000.0) < 60
    # Two zero crossings per cycle at 1 kHz.
    assert abs(metrics["zcr_per_second"] - 2000.0) < 200

    bands = metrics["band_energy_db"]
    assert bands["speech_300_3400"] > bands["low_60_300"]
    assert bands["speech_300_3400"] > bands["high_8000_16000"]


def test_low_tone_lands_in_the_snore_band(tmp_path):
    """A 100 Hz rumble must look like a rumble, not like speech."""
    clip = tmp_path / "rumble.wav"
    write_tone(clip, 100.0, amplitude=0.4)

    metrics = acoustics.analyse(clip)
    assert metrics is not None
    assert abs(metrics["spectral_centroid_hz"] - 100.0) < 25
    assert metrics["band_energy_db"]["low_60_300"] > metrics["band_energy_db"]["speech_300_3400"]
    assert metrics["zcr_per_second"] < 400


def test_silence_is_floored_not_infinite(tmp_path):
    clip = tmp_path / "silence.wav"
    write_silence(clip)

    metrics = acoustics.analyse(clip)
    assert metrics is not None
    assert metrics["peak_dbfs"] == -160.0
    assert metrics["rms_dbfs"] == -160.0
    assert metrics["spectral_centroid_hz"] == 0.0


def test_undecodable_input_returns_none(tmp_path):
    broken = tmp_path / "broken.m4a"
    broken.write_bytes(b"not audio at all")
    assert acoustics.analyse(broken) is None

    missing = tmp_path / "nope.wav"
    assert acoustics.analyse(missing) is None


def test_whitelist_drops_unknown_keys():
    raw = {"peak_dbfs": -6.0, "internal_path": "/secret/clip.m4a", "rms_dbfs": -9.0}
    filtered = acoustics.whitelisted(raw)
    assert filtered == {"peak_dbfs": -6.0, "rms_dbfs": -9.0}
    assert acoustics.whitelisted("not a dict") == {}


def test_metrics_are_gated_by_the_policy():
    """The acoustic block only exists in the payload when the user allows it."""
    import json
    from datetime import datetime, timedelta, timezone

    start = datetime(2026, 1, 1, 22, 0, tzinfo=timezone.utc)

    class FakeEvent:
        id = 2
        event_type = "snoring"
        occurred_at = start + timedelta(minutes=40)
        duration_seconds = 30
        transcript = "zzz"
        metrics = json.dumps({"peak_dbfs": -8.2, "spectral_centroid_hz": 180.0, "secret": "x"})

    class FakeSession:
        started_at = start
        ended_at = start + timedelta(hours=7)
        events = [FakeEvent()]
        motion_samples = []

    with_metrics = privacy.build_payload(FakeSession())
    row = with_metrics["events"][0]
    assert row["metrics"]["peak_dbfs"] == -8.2
    assert row["metrics"]["spectral_centroid_hz"] == 180.0
    assert "secret" not in row["metrics"]  # whitelist, not passthrough

    without = privacy.build_payload(
        FakeSession(),
        {
            "transcripts": True,
            "event_details": True,
            "acoustic_metrics": False,
            "motion": True,
            "session_times": True,
            "redact_times": True,
        },
    )
    assert "metrics" not in without["events"][0]
    # The row still exists for the other allowed fields.
    assert without["events"][0]["event_type"] == "snoring"


def test_metrics_survive_a_corrupt_row():
    """A truncated/invalid JSON column must not break the whole payload."""
    from datetime import datetime, timezone

    class FakeEvent:
        id = 1
        event_type = "noise"
        occurred_at = datetime(2026, 1, 1, 23, 0, tzinfo=timezone.utc)
        duration_seconds = 30
        transcript = None
        metrics = '{"peak_dbfs": -12.0,'

    class FakeSession:
        started_at = datetime(2026, 1, 1, 22, 0, tzinfo=timezone.utc)
        ended_at = datetime(2026, 1, 2, 6, 0, tzinfo=timezone.utc)
        events = [FakeEvent()]
        motion_samples = []

    payload = privacy.build_payload(FakeSession())
    assert "metrics" not in payload["events"][0]
    assert payload["events"][0]["event_type"] == "noise"
