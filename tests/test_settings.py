"""Settings, privacy gating and the synchronous /agent path."""

import json
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.core.config import settings
from app.database import async_session
from app.main import app
from app.models import AgentRun, AudioEvent, SleepAnalysis, SleepSession, User
from app.services import llm, privacy
from app.services.llm import LLMResult

VALID_REPLY = json.dumps(
    {
        "summary": "One talking event, otherwise quiet.",
        "quality_score": 7,
        "confidence": 0.6,
        "findings": [
            {"label": "Talking", "detail": "A short exchange.", "confidence": 0.8, "event_ids": [1]}
        ],
        "recommendations": ["Keep a fan running."],
    }
)


def register(client: TestClient, username: str) -> dict[str, str]:
    client.post(
        "/api/auth/register",
        json={"username": username, "email": f"{username}@test.com", "password": "supersecret123"},
    )
    token = client.post(
        "/api/auth/token", data={"username": username, "password": "supersecret123"}
    ).json()["access_token"]
    return {"Authorization": f"Bearer {token}"}


async def make_session(transcript: str | None = "hello there") -> int:
    async with async_session() as db:
        user = User(username="agentuser", email="agent@test.com", hashed_password="x")
        db.add(user)
        await db.flush()
        start = datetime.now(timezone.utc) - timedelta(hours=6)
        session = SleepSession(user_id=user.id, started_at=start, ended_at=start + timedelta(hours=6))
        db.add(session)
        await db.flush()
        db.add(
            AudioEvent(
                session_id=session.id,
                event_type="talking",
                occurred_at=start + timedelta(minutes=30),
                duration_seconds=30,
                audio_path="does-not-exist.m4a",
                transcript=transcript,
            )
        )
        await db.commit()
        return session.id


# --- settings ---------------------------------------------------------------

def test_settings_reports_presets_and_env_fallback():
    with TestClient(app) as client:
        headers = register(client, "settingsuser")
        body = client.get("/api/settings", headers=headers).json()

        assert {p["id"] for p in body["providers"]} >= {"openai", "anthropic", "ollama", "custom"}
        assert body["saved"] == {}
        # No user key stored -> the environment config is reported, not an error.
        assert body["llm"]["model"] == settings.ANALYSIS_MODEL
        assert body["llm"]["has_key"] is False
        assert body["privacy"] == {
            "transcripts": True,
            "event_details": True,
            "acoustic_metrics": True,
            "motion": True,
            "session_times": True,
            "redact_times": True,
        }


def test_llm_key_is_write_only_and_omission_keeps_it():
    with TestClient(app) as client:
        headers = register(client, "keyuser")

        first = client.put(
            "/api/settings/llm",
            json={"provider": "openai", "model": "gpt-4o-mini", "base_url": "", "api_key": "sk-abcdef123456"},
            headers=headers,
        )
        assert first.status_code == 200, first.text
        assert first.json()["has_key"] is True
        assert first.json()["key_hint"] == "…3456"
        assert "sk-abcdef123456" not in first.text

        # Omitted api_key must not wipe the stored one.
        second = client.put(
            "/api/settings/llm",
            json={"provider": "openai", "model": "gpt-4o", "base_url": ""},
            headers=headers,
        )
        assert second.json()["model"] == "gpt-4o"
        assert second.json()["has_key"] is True

        # Empty string deletes it.
        third = client.put(
            "/api/settings/llm",
            json={"provider": "openai", "model": "gpt-4o", "base_url": "", "api_key": ""},
            headers=headers,
        )
        assert third.json()["has_key"] is False


def test_unknown_provider_is_rejected():
    with TestClient(app) as client:
        headers = register(client, "badprovider")
        response = client.put(
            "/api/settings/llm", json={"provider": "not-a-provider"}, headers=headers
        )
        assert response.status_code == 422


def test_privacy_roundtrip_ignores_unknown_keys():
    with TestClient(app) as client:
        headers = register(client, "privacyuser")
        response = client.put(
            "/api/settings/privacy",
            json={"transcripts": False, "motion": False, "bogus": True},
            headers=headers,
        )
        assert response.status_code == 200, response.text
        body = response.json()
        assert body["transcripts"] is False and body["motion"] is False
        assert "bogus" not in body

        again = client.get("/api/settings", headers=headers).json()
        assert again["privacy"]["transcripts"] is False


# --- privacy gating ---------------------------------------------------------

def test_policy_removes_fields_from_the_payload():
    start = datetime(2026, 1, 1, 22, 0, tzinfo=timezone.utc)

    class FakeEvent:
        id = 4
        event_type = "snoring"
        occurred_at = start + timedelta(minutes=40)
        duration_seconds = 30
        transcript = "secret words"

    class FakeSession:
        started_at = start
        ended_at = start + timedelta(hours=7)
        events = [FakeEvent()]
        motion_samples = []

    full = privacy.build_payload(FakeSession())
    assert full["events"][0]["transcript"] == "secret words"
    assert full["window_minutes"] == 420.0
    assert full["events"][0]["at"].startswith("+")

    no_text = privacy.build_payload(
        FakeSession(), {"transcripts": False, "event_details": True, "motion": True,
                        "session_times": True, "redact_times": True}
    )
    assert "transcript" not in no_text["events"][0]

    no_times = privacy.build_payload(
        FakeSession(), {"transcripts": True, "event_details": True, "motion": True,
                        "session_times": False, "redact_times": True}
    )
    assert "window_minutes" not in no_times
    assert "at" not in no_times["events"][0]

    nothing = privacy.build_payload(
        FakeSession(), {"transcripts": False, "event_details": False, "motion": False,
                        "session_times": False, "redact_times": True}
    )
    assert "events" not in nothing and "motion" not in nothing


# --- /agent -----------------------------------------------------------------

def test_preview_sends_nothing_and_calls_no_model(monkeypatch):
    called = {"chat": 0}

    async def fake_chat(**kwargs):
        called["chat"] += 1
        return LLMResult(text=VALID_REPLY, latency_ms=1)

    monkeypatch.setattr(llm, "chat", fake_chat)

    with TestClient(app) as client:
        headers = register(client, "previewuser")
        session_id = client.post(
            "/api/sleep/sessions",
            json={"started_at": datetime.now(timezone.utc).isoformat(),
                  "ended_at": datetime.now(timezone.utc).isoformat()},
            headers=headers,
        ).json()["id"]
        client.post(
            f"/api/sleep/sessions/{session_id}/events",
            data={"occurred_at": datetime.now(timezone.utc).isoformat(),
                  "event_type": "talking", "duration_seconds": 30},
            files={"audio": ("clip.wav", __import__("io").BytesIO(b"RIFF\x00\x00\x00\x00WAVEfmt "), "audio/wav")},
            headers=headers,
        )

        response = client.post(f"/api/sleep/sessions/{session_id}/agent/preview", headers=headers)
        assert response.status_code == 200, response.text
        body = response.json()
        assert "payload" in body and "policy" in body
        assert called["chat"] == 0


def test_agent_run_persists_audit_and_mirrors_analysis(monkeypatch):
    monkeypatch.setattr(settings, "ANALYSIS_API_KEY", "test-key")

    async def fake_chat(**kwargs):
        # Data framing is intact: the transcript is in the user message only.
        assert "hello there" not in kwargs["messages"][0]["content"]
        return LLMResult(text=VALID_REPLY, latency_ms=123, prompt_tokens=10, completion_tokens=20)

    monkeypatch.setattr(llm, "chat", fake_chat)

    with TestClient(app) as client:
        headers = register(client, "agentuser")
        session_id = client.post(
            "/api/sleep/sessions",
            json={"started_at": datetime.now(timezone.utc).isoformat(),
                  "ended_at": datetime.now(timezone.utc).isoformat()},
            headers=headers,
        ).json()["id"]
        client.post(
            f"/api/sleep/sessions/{session_id}/events",
            data={"occurred_at": datetime.now(timezone.utc).isoformat(),
                  "event_type": "talking", "duration_seconds": 30},
            files={"audio": ("clip.wav", __import__("io").BytesIO(b"RIFF\x00\x00\x00\x00WAVEfmt "), "audio/wav")},
            headers=headers,
        )

        before = client.get(f"/api/sleep/sessions/{session_id}/agent", headers=headers)
        assert before.status_code == 404

        response = client.post(f"/api/sleep/sessions/{session_id}/agent", headers=headers)
        assert response.status_code == 200, response.text
        run = response.json()
        assert run["status"] == "succeeded"
        assert run["result"]["summary"].startswith("One talking event")
        assert run["latency_ms"] == 123 and run["prompt_tokens"] == 10
        assert run["payload"]["events"][0]["event_type"] == "talking"

        after = client.get(f"/api/sleep/sessions/{session_id}/agent", headers=headers)
        assert after.status_code == 200
        assert after.json()["result"]["quality_score"] == 7

        # The same run is visible through the flat /analysis shape clients use.
        analysis = client.get(f"/api/sleep/sessions/{session_id}/analysis", headers=headers).json()
        assert analysis["status"] == "analyzed"
        assert analysis["analysis"]["findings"][0]["label"] == "Talking"
        assert analysis["analysis"]["recommendations"] == ["Keep a fan running."]
        assert analysis["analysis"]["confidence"] == 0.6


def test_agent_run_records_provider_failure(monkeypatch):
    monkeypatch.setattr(settings, "ANALYSIS_API_KEY", "test-key")

    async def boom(**kwargs):
        raise llm.LLMError("401 from provider: bad key")

    monkeypatch.setattr(llm, "chat", boom)

    with TestClient(app) as client:
        headers = register(client, "failuser")
        session_id = client.post(
            "/api/sleep/sessions",
            json={"started_at": datetime.now(timezone.utc).isoformat(),
                  "ended_at": datetime.now(timezone.utc).isoformat()},
            headers=headers,
        ).json()["id"]
        client.post(
            f"/api/sleep/sessions/{session_id}/events",
            data={"occurred_at": datetime.now(timezone.utc).isoformat(),
                  "event_type": "snoring", "duration_seconds": 30},
            files={"audio": ("clip.wav", __import__("io").BytesIO(b"RIFF\x00\x00\x00\x00WAVEfmt "), "audio/wav")},
            headers=headers,
        )

        response = client.post(f"/api/sleep/sessions/{session_id}/agent", headers=headers)
        assert response.status_code == 200, response.text
        body = response.json()
        assert body["status"] == "failed"
        assert "401" in body["error"]
        assert body["result"] is None
