"""Idempotency: pushing the same night twice must not store it twice.

The concrete damage this prevents: a 248-event night was stored three times, 200
events each, because every retry created a fresh session and the client had no way
to say "this is the same recording".
"""

import io
import uuid
import wave
from datetime import datetime, timezone

from fastapi.testclient import TestClient

from app.main import app


def _wav_bytes(seconds: float = 0.1, rate: int = 8000) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(rate)
        handle.writeframes(b"\x00\x00" * int(rate * seconds))
    return buf.getvalue()


def _headers(client: TestClient, username: str = "idemuser") -> dict[str, str]:
    client.post(
        "/api/auth/register",
        json={"username": username, "email": f"{username}@example.com", "password": "supersecret123"},
    )
    token = client.post(
        "/api/auth/token",
        data={"username": username, "password": "supersecret123"},
    ).json()["access_token"]
    return {"Authorization": f"Bearer {token}"}


def _push_session(client: TestClient, headers: dict, client_id: str, ended_at: str | None = None):
    now = datetime.now(timezone.utc).isoformat()
    return client.post(
        "/api/sleep/sessions",
        json={"started_at": now, "ended_at": ended_at or now, "client_id": client_id},
        headers=headers,
    )


def test_session_push_is_idempotent():
    with TestClient(app) as client:
        headers = _headers(client)
        client_id = str(uuid.uuid4())

        first = _push_session(client, headers, client_id)
        assert first.status_code == 201, first.text
        session_id = first.json()["id"]
        assert first.json()["client_id"] == client_id

        second = _push_session(client, headers, client_id)
        # 200 = the same night, updated in place; 201 would mean a new row.
        assert second.status_code == 200, second.text
        assert second.json()["id"] == session_id

        listed = client.get("/api/sleep/sessions", headers=headers).json()
        assert len(listed) == 1, f"expected one session, got {len(listed)}"


def test_repush_updates_the_timeline_in_place():
    with TestClient(app) as client:
        headers = _headers(client, "idemtimeline")
        client_id = str(uuid.uuid4())

        first = _push_session(client, headers, client_id, ended_at="2026-11-06T03:00:00Z")
        assert first.status_code == 201

        # A longer recording: only the timeline changes, the row stays.
        longer = _push_session(client, headers, client_id, ended_at="2026-11-06T07:30:00Z")
        assert longer.status_code == 200
        assert longer.json()["id"] == first.json()["id"]
        assert longer.json()["ended_at"].startswith("2026-11-06T07:30")


def test_different_client_ids_create_different_sessions():
    with TestClient(app) as client:
        headers = _headers(client, "idemdistinct")

        a = _push_session(client, headers, str(uuid.uuid4()))
        b = _push_session(client, headers, str(uuid.uuid4()))
        assert a.status_code == 201
        assert b.status_code == 201
        assert a.json()["id"] != b.json()["id"]
        assert len(client.get("/api/sleep/sessions", headers=headers).json()) == 2


def test_session_without_client_id_still_works():
    """Older app builds send nothing; they must keep working, just not idempotent."""
    with TestClient(app) as client:
        headers = _headers(client, "idemlegacy")
        now = datetime.now(timezone.utc).isoformat()
        for _ in range(2):
            r = client.post(
                "/api/sleep/sessions",
                json={"started_at": now, "ended_at": now},
                headers=headers,
            )
            assert r.status_code == 201
            assert r.json()["client_id"] is None
        assert len(client.get("/api/sleep/sessions", headers=headers).json()) == 2


def test_event_upload_is_idempotent():
    with TestClient(app) as client:
        headers = _headers(client, "idemevent")
        session_id = _push_session(client, headers, str(uuid.uuid4())).json()["id"]
        event_id = str(uuid.uuid4())
        payload = {"occurred_at": datetime.now(timezone.utc).isoformat(), "event_type": "snoring"}
        files = {"audio": ("clip.wav", _wav_bytes(), "audio/wav")}
        form = {**payload, "client_id": event_id}

        first = client.post(f"/api/sleep/sessions/{session_id}/events", data=form, files=files, headers=headers)
        assert first.status_code == 201, first.text
        remote_event_id = first.json()["id"]

        second = client.post(f"/api/sleep/sessions/{session_id}/events", data=form, files=files, headers=headers)
        assert second.status_code == 200, second.text
        assert second.json()["id"] == remote_event_id

        detail = client.get(f"/api/sleep/sessions/{session_id}", headers=headers).json()
        assert len(detail["events"]) == 1, f"expected one event, got {len(detail['events'])}"


def test_event_without_client_id_still_works():
    with TestClient(app) as client:
        headers = _headers(client, "idemlegacyevent")
        session_id = _push_session(client, headers, str(uuid.uuid4())).json()["id"]
        form = {"occurred_at": datetime.now(timezone.utc).isoformat(), "event_type": "noise"}
        files = {"audio": ("clip.wav", _wav_bytes(), "audio/wav")}

        a = client.post(f"/api/sleep/sessions/{session_id}/events", data=form, files=files, headers=headers)
        b = client.post(f"/api/sleep/sessions/{session_id}/events", data=form, files=files, headers=headers)
        assert a.status_code == 201 and b.status_code == 201
        assert a.json()["id"] != b.json()["id"]
