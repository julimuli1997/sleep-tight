"""Sleep session router: create sessions, upload events+audio, motion data, list/detail, analyze."""

import json
import mimetypes
import uuid
from datetime import datetime

from fastapi import APIRouter, Depends, File, Form, HTTPException, Response, UploadFile, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.security import get_current_active_user
from app.database import get_db
from app.models import AgentRun, AudioEvent, MotionSample, SleepAnalysis, SleepSession, User
from app.schemas import (
    AgentRunOut,
    AudioEventOut,
    MotionBatchCreate,
    SleepSessionCreate,
    SleepSessionOut,
    SleepSessionSummary,
)
from app.services import agent, provider_config
from app.services.analysis_queue import analysis_queue
from app.services.analysis_worker import AnalysisError, enrich_session
from app.services.rate_limit import SlidingWindowLimiter

router = APIRouter(prefix="/sessions")

analyze_limiter = SlidingWindowLimiter(settings.ANALYSIS_RATE_LIMIT_PER_HOUR, window_seconds=3600.0)

# Magic-byte sniffing: the stored extension is decided by content, never by the
# client-supplied filename (which can carry traversal or a misleading suffix).
_M4A_BRANDS = {b"M4A ", b"M4B ", b"mp42", b"mp41", b"isom", b"iso2", b"dash"}


def sniff_audio_extension(head: bytes) -> str | None:
    if len(head) >= 12 and head[:4] == b"RIFF" and head[8:12] == b"WAVE":
        return "wav"
    if head[:4] == b"caff":
        return "caf"
    if len(head) >= 12 and head[4:8] == b"ftyp":
        return "m4a" if head[8:12] in _M4A_BRANDS else "mp4"
    if head[:3] == b"ID3":
        return "mp3"
    if head[:1] == b"\xff" and len(head) > 1 and (head[1] & 0xE0) == 0xE0:
        # MPEG frame sync; ADTS AAC has layer bits 00, MPEG audio has 01/10/11.
        return "aac" if ((head[1] >> 1) & 0x03) == 0 else "mp3"
    return None



def _parse_metrics(value: str | None) -> dict | None:
    """Stored acoustic metrics, or None when the clip was never measured."""
    if not value:
        return None
    try:
        parsed = json.loads(value)
    except json.JSONDecodeError:
        return None
    return parsed if isinstance(parsed, dict) else None


async def _owned_session(db: AsyncSession, session_id: int, user_id: int) -> SleepSession:
    """Fetch a session with everything the analysis paths touch, scoped to the owner."""
    result = await db.execute(
        select(SleepSession)
        .options(
            selectinload(SleepSession.events),
            selectinload(SleepSession.motion_samples),
            selectinload(SleepSession.analysis),
        )
        .where(SleepSession.id == session_id, SleepSession.user_id == user_id)
    )
    session = result.scalar_one_or_none()
    if session is None:
        raise HTTPException(status_code=404, detail="Sleep session not found")
    return session


@router.post("", response_model=SleepSessionOut, status_code=status.HTTP_201_CREATED)
async def create_session(
    payload: SleepSessionCreate,
    response: Response,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Create — or update — the sleep session identified by the app's own id.

    The app generates a UUID when recording starts and sends it as `client_id`.
    Pushing the same night twice therefore lands on the same row: the timeline is
    updated in place and the events already stored are kept. Without this every
    retry created another session — one 248-event night ended up stored three
    times, in full, before anybody noticed.
    """
    if payload.client_id:
        result = await db.execute(
            select(SleepSession).where(
                SleepSession.user_id == current_user.id,
                SleepSession.client_id == payload.client_id,
            )
        )
        existing = result.scalar_one_or_none()
        if existing is not None:
            # Same night pushed again. Only a longer recording can change the
            # timeline; status stays, so an analysis already running is not reset.
            existing.started_at = payload.started_at
            existing.ended_at = payload.ended_at
            await db.commit()
            await db.refresh(existing)
            response.status_code = status.HTTP_200_OK
            return existing

    session = SleepSession(
        user_id=current_user.id,
        client_id=payload.client_id,
        started_at=payload.started_at,
        ended_at=payload.ended_at,
        status="uploaded",
    )
    db.add(session)
    await db.commit()
    await db.refresh(session)
    return session


@router.get("", response_model=list[SleepSessionSummary])
async def list_sessions(
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """List all sleep sessions for the current user with event counts."""
    result = await db.execute(
        select(
            SleepSession.id,
            SleepSession.started_at,
            SleepSession.ended_at,
            SleepSession.status,
            func.count(AudioEvent.id).label("event_count"),
        )
        .outerjoin(AudioEvent, AudioEvent.session_id == SleepSession.id)
        .where(SleepSession.user_id == current_user.id)
        .group_by(SleepSession.id)
        .order_by(SleepSession.started_at.desc())
    )
    rows = result.all()
    return [
        SleepSessionSummary(
            id=row.id,
            started_at=row.started_at,
            ended_at=row.ended_at,
            status=row.status,
            event_count=row.event_count,
        )
        for row in rows
    ]


@router.get("/{session_id}", response_model=SleepSessionOut)
async def get_session(
    session_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    result = await db.execute(
        select(SleepSession)
        .options(selectinload(SleepSession.events))
        .where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")
    return session


@router.post("/{session_id}/events", response_model=AudioEventOut, status_code=status.HTTP_201_CREATED)
async def upload_event(
    session_id: int,
    response: Response,
    occurred_at: str = Form(...),
    event_type: str = Form("unknown"),
    duration_seconds: int = Form(30),
    client_id: str | None = Form(None),
    audio: UploadFile = File(...),
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Upload a single audio event clip for a sleep session.

    Hardened: the body is streamed to disk with a byte cap, the extension is
    decided by magic bytes (never by the client filename), and the per-session
    event count is bounded.

    Idempotent when `client_id` (the app's event UUID) is sent: a re-upload
    returns the stored row and does not write a second file.
    """
    result = await db.execute(
        select(SleepSession).where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")

    if client_id:
        replay = await db.execute(
            select(AudioEvent).where(
                AudioEvent.session_id == session_id,
                AudioEvent.client_id == client_id,
            )
        )
        existing_event = replay.scalar_one_or_none()
        if existing_event is not None:
            # Already stored: answer with what is there instead of writing the
            # clip to disk a second time.
            await audio.close()
            response.status_code = status.HTTP_200_OK
            return existing_event

    existing = await db.execute(
        select(func.count(AudioEvent.id)).where(AudioEvent.session_id == session_id)
    )
    if int(existing.scalar_one() or 0) >= settings.MAX_EVENTS_PER_SESSION:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=f"session already has the maximum of {settings.MAX_EVENTS_PER_SESSION} events",
        )

    head = await audio.read(64)
    if not head:
        raise HTTPException(status_code=400, detail="Empty audio file")

    ext = sniff_audio_extension(head)
    if ext is None:
        raise HTTPException(
            status_code=status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            detail="Unsupported audio container (expected m4a, mp4, wav, mp3, caf or aac)",
        )
    if ext not in settings.allowed_audio_extensions:
        raise HTTPException(
            status_code=status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            detail=f"Audio type '{ext}' is not allowed",
        )

    filename = f"{session_id}_{uuid.uuid4().hex[:12]}.{ext}"
    filepath = settings.storage_path / filename

    written = 0
    try:
        with filepath.open("wb") as target:
            written += len(head)
            if written > settings.MAX_AUDIO_BYTES:
                raise HTTPException(status_code=413, detail="Audio clip too large")
            target.write(head)
            while True:
                chunk = await audio.read(1 << 20)
                if not chunk:
                    break
                written += len(chunk)
                if written > settings.MAX_AUDIO_BYTES:
                    raise HTTPException(status_code=413, detail="Audio clip too large")
                target.write(chunk)
    except BaseException:
        filepath.unlink(missing_ok=True)
        raise

    try:
        ts = datetime.fromisoformat(occurred_at)
    except ValueError:
        filepath.unlink(missing_ok=True)
        raise HTTPException(status_code=422, detail="occurred_at must be ISO 8601")

    event = AudioEvent(
        session_id=session_id,
        client_id=client_id,
        event_type=event_type,
        occurred_at=ts,
        duration_seconds=duration_seconds,
        audio_path=filename,
    )
    db.add(event)
    await db.commit()
    await db.refresh(event)
    return event


@router.post("/{session_id}/motion", status_code=status.HTTP_201_CREATED)
async def upload_motion_data(
    session_id: int,
    payload: MotionBatchCreate,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Batch upload accelerometer samples for sleep phase analysis (Phase 3)."""
    result = await db.execute(
        select(SleepSession).where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")

    import math

    samples = []
    for s in payload.samples:
        magnitude = math.sqrt(s.acc_x**2 + s.acc_y**2 + s.acc_z**2) - 1.0
        samples.append(MotionSample(
            session_id=session_id,
            timestamp=s.timestamp,
            acc_x=s.acc_x,
            acc_y=s.acc_y,
            acc_z=s.acc_z,
            magnitude=round(magnitude, 6),
        ))

    db.add_all(samples)
    await db.commit()


    return {"session_id": session_id, "samples_uploaded": len(samples)}


@router.post("/{session_id}/analyze", status_code=status.HTTP_202_ACCEPTED)
async def trigger_analysis(
    session_id: int,
    force: bool = False,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Trigger analysis for a session.

    ANALYSIS_MODE=inline  — transcribe here and return the transcripts (legacy).
    ANALYSIS_MODE=worker  — queue one fixed-shape, tool-less analysis run and
                            return immediately with the queue state.
    """
    result = await db.execute(
        select(SleepSession)
        .options(selectinload(SleepSession.events), selectinload(SleepSession.analysis))
        .where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")

    if not session.events:
        raise HTTPException(status_code=400, detail="No audio events to analyze")

    if not analyze_limiter.allow(f"user:{current_user.id}"):
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="analysis rate limit reached",
            headers={"Retry-After": str(analyze_limiter.retry_after(f"user:{current_user.id}"))},
        )

    if settings.ANALYSIS_MODE == "worker":
        if not settings.analysis_enabled:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="analysis worker not configured: set ANALYSIS_API_KEY or OLLAMA_API_KEY",
            )
        existing = session.analysis
        if existing is not None and existing.status in ("queued", "running") and not force:
            return {
                "session_id": session.id,
                "status": existing.status,
                "queued": False,
                "events": [],
            }

        queued = await analysis_queue.submit(session.id)
        return {
            "session_id": session.id,
            "status": "queued" if queued else "running",
            "queued": queued,
            "events": [],
        }

    # --- inline mode (legacy) -------------------------------------------
    await enrich_session(session)
    transcripts = []
    for event in session.events:
        transcripts.append({
            "event_id": event.id,
            "event_type": event.event_type,
            "occurred_at": event.occurred_at.isoformat(),
            "duration_seconds": event.duration_seconds,
            "transcript": event.transcript,
            "metrics": _parse_metrics(event.metrics),
        })

    session.status = "analyzed"
    await db.commit()

    return {
        "session_id": session.id,
        "started_at": session.started_at.isoformat(),
        "ended_at": session.ended_at.isoformat() if session.ended_at else None,
        "status": session.status,
        "events": transcripts,
    }


@router.post("/{session_id}/agent/preview")
async def preview_agent_payload(
    session_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Exactly the envelope a run would send, with the current privacy policy.

    Nothing leaves the machine and no model is called; the app shows this so the
    user can see what "off" means before flipping a switch.
    """
    session = await _owned_session(db, session_id, current_user.id)
    if not session.events:
        raise HTTPException(status_code=400, detail="No audio events to analyze")

    policy = await provider_config.policy_for(db, current_user.id)
    return await agent.preview(db, session, policy)


@router.post("/{session_id}/agent", response_model=AgentRunOut)
async def run_agent(
    session_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Run one analysis synchronously and return it (the app's detail view path).

    Same prompt, contract and validation as the queued worker; the run is
    recorded in ``agent_runs`` and mirrored into ``sleep_analyses``.
    """
    session = await _owned_session(db, session_id, current_user.id)
    if not session.events:
        raise HTTPException(status_code=400, detail="No audio events to analyze")

    if not analyze_limiter.allow(f"user:{current_user.id}"):
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="analysis rate limit reached",
            headers={"Retry-After": str(analyze_limiter.retry_after(f"user:{current_user.id}"))},
        )

    policy = await provider_config.policy_for(db, current_user.id)
    config = await provider_config.resolve(db, current_user.id)
    try:
        return await agent.run(db, session, current_user.id, config, policy)
    except AnalysisError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc)) from exc


@router.get("/{session_id}/agent", response_model=AgentRunOut)
async def latest_agent_run(
    session_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """The most recent stored run for this session, or 404 if there is none."""
    session = await _owned_session(db, session_id, current_user.id)
    result = await db.execute(
        select(AgentRun)
        .where(AgentRun.session_id == session.id, AgentRun.user_id == current_user.id)
        .order_by(AgentRun.id.desc())
        .limit(1)
    )
    run = result.scalar_one_or_none()
    if run is None:
        raise HTTPException(status_code=404, detail="No analysis run for this session")
    return agent.serialize_stored(run, session.analysis)


@router.get("/{session_id}/analysis")
async def get_analysis(
    session_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Transcribed events + motion data + the stored analysis result (if any)."""
    result = await db.execute(
        select(SleepSession)
        .options(
            selectinload(SleepSession.events),
            selectinload(SleepSession.motion_samples),
            selectinload(SleepSession.analysis),
        )
        .where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")

    events_data = []
    for event in session.events:
        events_data.append({
            "event_id": event.id,
            "event_type": event.event_type,
            "occurred_at": event.occurred_at.isoformat(),
            "duration_seconds": event.duration_seconds,
            "transcript": event.transcript,
            "metrics": _parse_metrics(event.metrics),
            "audio_url": f"/api/sleep/sessions/{session.id}/events/{event.id}/audio",
        })

    analysis = session.analysis
    analysis_data = None
    if analysis is not None:
        stored: dict = {}
        if analysis.findings:
            try:
                stored = json.loads(analysis.findings) or {}
            except json.JSONDecodeError:
                stored = {}
        # Flat shape on purpose: findings/recommendations/confidence are their own
        # fields. Nesting the whole AnalysisResult under "findings" made clients
        # decode into a dict where a list was expected.
        analysis_data = {
            "id": analysis.id,
            "status": analysis.status,
            "attempts": analysis.attempts,
            "model": analysis.model,
            "last_error": analysis.last_error,
            "summary": analysis.summary,
            "quality_score": analysis.quality_score,
            "confidence": stored.get("confidence"),
            "findings": stored.get("findings") or [],
            "recommendations": stored.get("recommendations") or [],
            "updated_at": analysis.updated_at.isoformat() if analysis.updated_at else None,
        }

    return {
        "session_id": session.id,
        "started_at": session.started_at.isoformat(),
        "ended_at": session.ended_at.isoformat() if session.ended_at else None,
        "status": session.status,
        "events": events_data,
        "analysis": analysis_data,
        "motion_samples": [
            {
                "timestamp": ms.timestamp.isoformat(),
                "acc_x": ms.acc_x,
                "acc_y": ms.acc_y,
                "acc_z": ms.acc_z,
                "magnitude": ms.magnitude,
            }
            for ms in sorted(session.motion_samples, key=lambda m: m.timestamp)
        ] if session.motion_samples else [],
    }


@router.get("/{session_id}/events/{event_id}/audio")
async def download_audio(
    session_id: int,
    event_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Download an audio clip (for playback or verification)."""
    result = await db.execute(
        select(AudioEvent).join(SleepSession).where(
            AudioEvent.id == event_id,
            AudioEvent.session_id == session_id,
            SleepSession.user_id == current_user.id,
        )
    )
    event = result.scalar_one_or_none()
    if not event:
        raise HTTPException(status_code=404, detail="Audio event not found")

    from fastapi.responses import FileResponse

    filepath = settings.storage_path / event.audio_path
    if not filepath.exists():
        raise HTTPException(status_code=410, detail="Audio file no longer available")

    media_type = mimetypes.guess_type(event.audio_path)[0] or "application/octet-stream"
    return FileResponse(filepath, media_type=media_type, filename=event.audio_path)


@router.delete("/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_session(
    session_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    result = await db.execute(
        select(SleepSession)
        .options(selectinload(SleepSession.events), selectinload(SleepSession.motion_samples))
        .where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")

    for event in session.events:
        filepath = settings.storage_path / event.audio_path
        if filepath.exists():
            filepath.unlink()

    await db.delete(session)
    await db.commit()
