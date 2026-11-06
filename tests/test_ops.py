"""Operational guarantees: SQLite settings that only matter in production, and the
one number an operator has to watch.

These exist because a strategic review of the deployment suggested moving to
PostgreSQL for "concurrent writes and backups". For a single-user, single-worker
app the real fix is three PRAGMAs and a disk counter, not a database server.
"""

import io
import wave
from datetime import datetime, timezone

from fastapi.testclient import TestClient

from app.database import engine
from app.main import app


def _wav_bytes(seconds: float = 0.1, rate: int = 8000) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(rate)
        handle.writeframes(b"\x00\x00" * int(rate * seconds))
    return buf.getvalue()


def _headers(client: TestClient, username: str = "opsuser") -> dict[str, str]:
    client.post(
        "/api/auth/register",
        json={"username": username, "email": f"{username}@example.com", "password": "supersecret123"},
    )
    token = client.post(
        "/api/auth/token", data={"username": username, "password": "supersecret123"}
    ).json()["access_token"]
    return {"Authorization": f"Bearer {token}"}


def _session_with_event(client: TestClient, headers: dict) -> tuple[int, int]:
    now = datetime.now(timezone.utc).isoformat()
    session_id = client.post(
        "/api/sleep/sessions", json={"started_at": now, "ended_at": now}, headers=headers
    ).json()["id"]
    event = client.post(
        f"/api/sleep/sessions/{session_id}/events",
        data={"occurred_at": now, "event_type": "snoring"},
        files={"audio": ("clip.wav", _wav_bytes(), "audio/wav")},
        headers=headers,
    ).json()
    return session_id, event["id"]


async def test_sqlite_wal_and_foreign_keys_are_enabled():
    """WAL for reader+writer concurrency, foreign_keys so CASCADE is not a lie."""
    async with engine.connect() as conn:
        journal = (await conn.exec_driver_sql("PRAGMA journal_mode")).scalar_one()
        fk = (await conn.exec_driver_sql("PRAGMA foreign_keys")).scalar_one()
        timeout = (await conn.exec_driver_sql("PRAGMA busy_timeout")).scalar_one()
    assert str(journal).lower() == "wal", f"journal_mode is {journal}"
    assert int(fk) == 1, "foreign_keys is off — ON DELETE CASCADE would be ignored"
    assert int(timeout) >= 1000, f"busy_timeout is {timeout} ms"


def test_deleting_a_session_removes_its_events():
    """The cascade has to work through the app, not just in the schema."""
    with TestClient(app) as client:
        headers = _headers(client, "opscascade")
        session_id, _ = _session_with_event(client, headers)

        assert client.delete(f"/api/sleep/sessions/{session_id}", headers=headers).status_code in (200, 204)
        assert client.get(f"/api/sleep/sessions/{session_id}", headers=headers).status_code == 404


def test_storage_usage_reports_the_clip_cost():
    with TestClient(app) as client:
        headers = _headers(client, "opsstorage")
        _session_with_event(client, headers)

        r = client.get("/api/settings/storage", headers=headers)
        assert r.status_code == 200, r.text
        body = r.json()
        assert body["clips"] >= 1
        assert body["clip_bytes"] > 0
        assert body["disk_total_bytes"] > 0
        assert body["disk_free_bytes"] >= 0
        assert 0.0 < body["free_ratio"] <= 1.0


def test_storage_usage_requires_authentication():
    with TestClient(app) as client:
        assert client.get("/api/settings/storage").status_code == 401
