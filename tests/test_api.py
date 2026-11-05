"""Smoke test: register, login, create session, upload event, motion data, list, analyze."""

import io
import wave
from datetime import datetime, timezone

from fastapi.testclient import TestClient
from app.main import app


def _wav_bytes(seconds: float = 0.1, rate: int = 8000) -> bytes:
    """Minimal valid WAV container — uploads are magic-byte validated."""
    buf = io.BytesIO()
    with wave.open(buf, "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(rate)
        handle.writeframes(b"\x00\x00" * int(rate * seconds))
    return buf.getvalue()


def test_health():
    with TestClient(app) as client:
        r = client.get("/health")
        assert r.status_code == 200
        assert r.json()["status"] == "ok"


def test_full_flow():
    with TestClient(app) as client:
        _run_full_flow(client)


def _run_full_flow(client: TestClient):
    r = client.post("/api/auth/register", json={
        "username": "testuser",
        "email": "test@example.com",
        "password": "supersecret123",
        "full_name": "Test User",
    })
    assert r.status_code == 201, r.text
    user = r.json()
    assert user["username"] == "testuser"

    r = client.post("/api/auth/token", data={
        "username": "testuser",
        "password": "supersecret123",
    })
    assert r.status_code == 200, r.text
    token = r.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}

    r = client.get("/api/auth/me", headers=headers)
    assert r.status_code == 200
    assert r.json()["username"] == "testuser"

    now = datetime.now(timezone.utc).isoformat()
    r = client.post("/api/sleep/sessions", json={"started_at": now, "ended_at": now}, headers=headers)
    assert r.status_code == 201, r.text
    session = r.json()
    session_id = session["id"]

    fake_audio = io.BytesIO(_wav_bytes())
    r = client.post(
        f"/api/sleep/sessions/{session_id}/events",
        data={"occurred_at": now, "event_type": "snoring", "duration_seconds": 30},
        files={"audio": ("clip.m4a", fake_audio, "audio/m4a")},
        headers=headers,
    )
    assert r.status_code == 201, r.text
    event = r.json()
    assert event["event_type"] == "snoring"

    r = client.get("/api/sleep/sessions", headers=headers)
    assert r.status_code == 200
    sessions = r.json()
    assert len(sessions) == 1
    assert sessions[0]["event_count"] == 1

    r = client.get(f"/api/sleep/sessions/{session_id}", headers=headers)
    assert r.status_code == 200
    assert len(r.json()["events"]) == 1

    r = client.post(f"/api/sleep/sessions/{session_id}/analyze", headers=headers)
    assert r.status_code == 202, r.text
    analysis = r.json()
    assert analysis["session_id"] == session_id
    assert len(analysis["events"]) == 1

    r = client.get(f"/api/sleep/sessions/{session_id}/analysis", headers=headers)
    assert r.status_code == 200
    assert r.json()["status"] == "analyzed"

    r = client.delete(f"/api/sleep/sessions/{session_id}", headers=headers)
    assert r.status_code == 204

    r = client.get("/api/sleep/sessions", headers=headers)
    assert len(r.json()) == 0


def test_motion_upload():
    with TestClient(app) as client:
        _run_motion_test(client)


def _run_motion_test(client: TestClient):
    client.post("/api/auth/register", json={
        "username": "motion_user",
        "email": "motion@test.com",
        "password": "supersecret123",
    })
    r = client.post("/api/auth/token", data={"username": "motion_user", "password": "supersecret123"})
    headers = {"Authorization": f"Bearer {r.json()['access_token']}"}

    now = datetime.now(timezone.utc).isoformat()
    r = client.post("/api/sleep/sessions", json={"started_at": now, "ended_at": now}, headers=headers)
    session_id = r.json()["id"]

    r = client.post(f"/api/sleep/sessions/{session_id}/motion", json={
        "samples": [
            {"timestamp": now, "acc_x": 0.01, "acc_y": -0.02, "acc_z": 1.01},
            {"timestamp": now, "acc_x": 0.15, "acc_y": 0.03, "acc_z": 0.98},
            {"timestamp": now, "acc_x": -0.05, "acc_y": 0.1, "acc_z": 1.02},
        ]
    }, headers=headers)
    assert r.status_code == 201, r.text
    assert r.json()["samples_uploaded"] == 3

    r = client.get(f"/api/sleep/sessions/{session_id}/analysis", headers=headers)
    assert r.status_code == 200
    assert len(r.json()["motion_samples"]) == 3
