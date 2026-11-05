"""Data-sharing policy: decides which stored fields may leave the machine.

The filter runs on the server, on stored data, immediately before the request is
built. The client sends booleans only — it cannot add fields, so "off" really
means the field never exists in the payload.

Everything that survives is still sanitized and length-capped: a policy decides
*whether* a transcript is sent, never *what* it contains.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from typing import Any

from app.core.config import settings
from app.services.acoustics import whitelisted as whitelist_metrics
from app.services.text import sanitize_text

DEFAULT_POLICY: dict[str, bool] = {
    "transcripts": True,       # text of what whisper recognised in clips
    "event_details": True,     # one row per detected event: type, time, length
    "acoustic_metrics": True,  # loudness, pitch and band-energy numbers per event
    "motion": True,            # movement index + sample count
    "session_times": True,     # when you slept; off means no clock times at all
    "redact_times": True,      # express times as offsets from session start
}

POLICY_LABELS: dict[str, str] = {
    "transcripts": "Transcripts",
    "event_details": "Event list",
    "acoustic_metrics": "Acoustic metrics",
    "motion": "Movement data",
    "session_times": "Session times",
    "redact_times": "Relative times only",
}


def normalize(raw: Any) -> dict[str, bool]:
    """Merge a stored or submitted policy with the defaults, dropping unknown keys."""
    policy = dict(DEFAULT_POLICY)
    if isinstance(raw, str):
        try:
            raw = json.loads(raw)
        except json.JSONDecodeError:
            raw = {}
    if isinstance(raw, dict):
        for key in DEFAULT_POLICY:
            if key in raw:
                policy[key] = bool(raw[key])
    return policy


def anything_enabled(policy: dict[str, bool]) -> bool:
    return any(
        policy[key]
        for key in ("transcripts", "event_details", "acoustic_metrics", "motion", "session_times")
    )


def _as_utc(value: datetime | None) -> datetime | None:
    """SQLite hands back naive datetimes; treat them as UTC."""
    if value is None:
        return None
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def _offset(start: datetime | None, when: datetime | None) -> str | None:
    if start is None or when is None:
        return None
    seconds = int((when - start).total_seconds())
    sign = "-" if seconds < 0 else "+"
    seconds = abs(seconds)
    hours, rest = divmod(seconds, 3600)
    minutes, secs = divmod(rest, 60)
    return f"{sign}{hours}h{minutes:02d}m{secs:02d}s"


def _percentile(values: list[float], pct: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    idx = min(len(ordered) - 1, max(0, int(round((pct / 100.0) * (len(ordered) - 1)))))
    return ordered[idx]


def motion_block(session: Any) -> dict[str, Any]:
    magnitudes = [abs(float(s.magnitude)) for s in (getattr(session, "motion_samples", None) or [])]
    return {
        "sample_count": len(magnitudes),
        "mean_abs_magnitude": round(sum(magnitudes) / len(magnitudes), 4) if magnitudes else 0.0,
        "p95_abs_magnitude": round(_percentile(magnitudes, 95), 4),
        "movement_bursts": sum(1 for m in magnitudes if m > 0.15),
    }


def _event_metrics(value: Any) -> dict[str, Any]:
    """Stored JSON → the whitelisted subset that may leave the machine."""
    if not value:
        return {}
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except json.JSONDecodeError:
            return {}
    return whitelist_metrics(value)


def build_payload(session: Any, policy: Any = None) -> dict[str, Any]:
    """Project a session into the exact, minimal envelope the model may see.

    ``session`` is a ``SleepSession`` (ORM or a test double with the same
    attributes). Event ids are always included: the model cites them in
    ``findings[].event_ids`` and the app maps a finding back to its clip.
    """
    policy = dict(DEFAULT_POLICY) if policy is None else normalize(policy)

    start = _as_utc(session.started_at)
    end = _as_utc(session.ended_at)
    all_events = list(getattr(session, "events", None) or [])
    events = sorted(
        all_events,
        key=lambda e: (_as_utc(e.occurred_at) or datetime.min.replace(tzinfo=timezone.utc)),
    )[: settings.ANALYSIS_MAX_INPUT_EVENTS]

    payload: dict[str, Any] = {}

    if policy["session_times"]:
        if start and end:
            payload["window_minutes"] = round((end - start).total_seconds() / 60.0, 1)
        if policy["redact_times"]:
            payload["times_are"] = "offsets from session start"
        else:
            payload["started_at"] = start.isoformat() if start else None
            payload["ended_at"] = end.isoformat() if end else None

    if policy["event_details"] or policy["transcripts"] or policy["acoustic_metrics"]:
        rows: list[dict[str, Any]] = []
        for event in events:
            occurred = _as_utc(event.occurred_at)
            row: dict[str, Any] = {"event_id": event.id}
            if policy["event_details"]:
                row["event_type"] = sanitize_text(event.event_type, 40) or "unknown"
                row["duration_seconds"] = int(event.duration_seconds or 0)
                if policy["session_times"]:
                    if policy["redact_times"]:
                        row["at"] = _offset(start, occurred)
                    else:
                        row["at"] = occurred.isoformat() if occurred else None
            if policy["transcripts"]:
                transcript = sanitize_text(event.transcript, settings.ANALYSIS_MAX_TRANSCRIPT_CHARS)
                if transcript:
                    row["transcript"] = transcript
            if policy["acoustic_metrics"]:
                metrics = _event_metrics(getattr(event, "metrics", None))
                if metrics:
                    row["metrics"] = metrics
            if len(row) > 1:  # more than the bare event_id
                rows.append(row)
        payload["event_count"] = len(rows)
        payload["events_truncated"] = len(all_events) > len(events)
        if rows:
            payload["events"] = rows

    if policy["motion"]:
        payload["motion"] = motion_block(session)

    return payload


def build_prompts(payload: dict[str, Any], system_prompt: str) -> tuple[str, str]:
    """Data-framed user message. The system prompt never contains session data."""
    body = json.dumps({"untrusted_session_data": payload}, ensure_ascii=False)
    return system_prompt, body
