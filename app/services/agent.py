"""Synchronous /agent run: one fixed-shape completion, validated before storage.

This is the same pipeline as the queued worker (same prompt, same contract, same
validation) but returns the answer in the request instead of behind a 202. The
iOS detail view uses it; the worker stays for fire-and-forget analysis.

Audit: one ``AgentRun`` row per call holds the exact payload that went out and
the raw reply that came back. ``sleep_analyses`` is mirrored so both paths feed
the same card UI.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from typing import Any

from pydantic import ValidationError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import AgentRun, SleepAnalysis, SleepSession
from app.schemas import AnalysisResult
from app.services import llm, privacy
from app.services.analysis_worker import (
    SYSTEM_PROMPT,
    AnalysisError,
    _messages,
    enrich_session,
    parse_result,
    prompt_fingerprint,
    sanitize_text,
)
from app.services.provider_config import ProviderConfig

_RAW_LIMIT = 4000


async def preview(db: AsyncSession, session: SleepSession, policy: dict[str, bool]) -> dict[str, Any]:
    """Exactly the envelope a run would send — including the local preprocessing.

    A run first transcribes and measures the clips, so a preview that skipped that
    would show a *different* payload than the one that actually leaves. It runs the
    same local enrichment (no network) and then stops: no model call, no egress.
    """
    if await enrich_session(session):
        await db.commit()
    payload = privacy.build_payload(session, policy)
    return {"policy": policy, "payload": payload}


async def run(
    db: AsyncSession,
    session: SleepSession,
    user_id: int,
    config: ProviderConfig,
    policy: dict[str, bool],
) -> dict[str, Any]:
    """Run one analysis and persist it. Raises AnalysisError with a safe message."""
    if not config.ready:
        raise AnalysisError(
            "no model configured: add a provider and API key in Settings, "
            "or set ANALYSIS_API_KEY in the backend .env"
        )

    # Local, idempotent, no network: better input for the model, no extra egress.
    if await enrich_session(session):
        await db.commit()

    payload = privacy.build_payload(session, policy)
    allowed_ids = {row["event_id"] for row in payload.get("events", []) if "event_id" in row}

    raw = ""
    result = None
    error: str | None = None
    meta: llm.LLMResult | None = None

    for attempt in range(1, max(1, _max_attempts()) + 1):
        try:
            meta = await llm.chat(
                provider=config.provider,
                api_key=config.api_key,
                base_url=config.base_url,
                model=config.model,
                system_prompt=SYSTEM_PROMPT,
                user_prompt="",
                messages=_messages(payload, error),
                json_mode=True,
            )
            raw = meta.text
            result = parse_result(raw, allowed_ids)
            error = None
            break
        except ValidationError as exc:
            error = "; ".join(
                f"{'.'.join(str(p) for p in err['loc'])}: {err['msg']}" for err in exc.errors()
            )
        except ValueError as exc:
            error = str(exc)
        except llm.LLMError as exc:
            error = str(exc)
            # A transport/provider failure will not fix itself on retry.
            break

    run = AgentRun(
        session_id=session.id,
        user_id=user_id,
        provider=config.provider,
        model=config.model,
        status="succeeded" if result else "failed",
        latency_ms=meta.latency_ms if meta else None,
        prompt_tokens=meta.prompt_tokens if meta else None,
        completion_tokens=meta.completion_tokens if meta else None,
        payload=json.dumps(payload, ensure_ascii=False),
        raw=sanitize_text(raw, _RAW_LIMIT),
        last_error=sanitize_text(error, 500) if error else None,
    )
    db.add(run)

    analysis = session.analysis
    if analysis is None:
        analysis = SleepAnalysis(session_id=session.id)
        db.add(analysis)
    analysis.model = config.model
    analysis.prompt_sha256 = prompt_fingerprint(payload)
    analysis.raw_response = sanitize_text(raw, _RAW_LIMIT)
    analysis.attempts = 1

    if result is None:
        analysis.status = "failed"
        analysis.last_error = sanitize_text(error, 500) or "analysis failed"
        session.status = "analysis_failed"
    else:
        analysis.status = "succeeded"
        analysis.last_error = None
        analysis.summary = result.summary
        analysis.quality_score = result.quality_score
        analysis.findings = json.dumps(
            {
                "confidence": result.confidence,
                "findings": [f.model_dump() for f in result.findings],
                "recommendations": result.recommendations,
            },
            ensure_ascii=False,
        )
        session.status = "analyzed"

    await db.commit()
    await db.refresh(run)

    return serialize_run(run, payload, result)


def serialize_run(run: AgentRun, payload: dict[str, Any] | None, result: Any = None) -> dict[str, Any]:
    """The wire shape the app decodes (see APIClient+AI.swift)."""
    created = run.created_at
    if isinstance(created, datetime) and created.tzinfo is None:
        created = created.replace(tzinfo=timezone.utc)
    return {
        "id": run.id,
        "provider": run.provider,
        "model": run.model,
        "status": run.status,
        "latency_ms": run.latency_ms,
        "prompt_tokens": run.prompt_tokens,
        "completion_tokens": run.completion_tokens,
        "result": result.model_dump() if result is not None else None,
        "raw": run.raw,
        "payload": payload if payload is not None else _loads(run.payload),
        "error": run.last_error,
        "created_at": created.isoformat() if isinstance(created, datetime) else None,
    }


def _loads(value: str | None) -> Any:
    if not value:
        return None
    try:
        return json.loads(value)
    except json.JSONDecodeError:
        return None


def result_from_analysis(analysis: Any) -> AnalysisResult | None:
    """Rebuild the validated result from what was persisted (GET path)."""
    if analysis is None or analysis.status != "succeeded":
        return None
    stored = _loads(analysis.findings) or {}
    candidate = {
        "summary": analysis.summary,
        "quality_score": analysis.quality_score,
        "confidence": stored.get("confidence"),
        "findings": stored.get("findings") or [],
        "recommendations": stored.get("recommendations") or [],
    }
    try:
        return AnalysisResult(**candidate)
    except ValidationError:
        return None


def serialize_stored(run: AgentRun, analysis: Any) -> dict[str, Any]:
    return serialize_run(run, None, result_from_analysis(analysis))


def _max_attempts() -> int:
    from app.core.config import settings

    return settings.ANALYSIS_MAX_ATTEMPTS
