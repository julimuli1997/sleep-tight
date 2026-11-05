"""Sleep session router: create sessions, upload events+audio, motion data, list/detail, analyze."""

import uuid
from datetime import datetime

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.security import get_current_active_user
from app.database import get_db
from app.models import AudioEvent, MotionSample, SleepAnalysis, SleepSession, User
from app.schemas import (
    AudioEventOut,
    MotionBatchCreate,
    SleepSessionCreate,
    SleepSessionOut,
    SleepSessionSummary,
)

router = APIRouter(prefix="/sessions")


@router.post("", response_model=SleepSessionOut, status_code=status.HTTP_201_CREATED)
async def create_session(
    payload: SleepSessionCreate,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Create a new sleep session (called when user stops recording / uploads)."""
    session = SleepSession(
        user_id=current_user.id,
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
    occurred_at: str = Form(...),
    event_type: str = Form("unknown"),
    duration_seconds: int = Form(30),
    audio: UploadFile = File(...),
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Upload a single audio event clip for a sleep session."""
    result = await db.execute(
        select(SleepSession).where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")

    ext = audio.filename.rsplit(".", 1)[-1] if audio.filename else "m4a"
    filename = f"{session_id}_{uuid.uuid4().hex[:12]}.{ext}"
    filepath = settings.storage_path / filename
    content = await audio.read()
    if not content:
        raise HTTPException(status_code=400, detail="Empty audio file")
    filepath.write_bytes(content)


    try:
        ts = datetime.fromisoformat(occurred_at)
    except ValueError:
        raise HTTPException(status_code=422, detail="occurred_at must be ISO 8601")

    event = AudioEvent(
        session_id=session_id,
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
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Trigger transcription for a session's audio events."""
    result = await db.execute(
        select(SleepSession)
        .options(selectinload(SleepSession.events))
        .where(SleepSession.id == session_id, SleepSession.user_id == current_user.id)
    )
    session = result.scalar_one_or_none()
    if not session:
        raise HTTPException(status_code=404, detail="Sleep session not found")

    if not session.events:
        raise HTTPException(status_code=400, detail="No audio events to analyze")

    from app.services.transcription import transcribe_audio_file

    transcripts = []
    for event in session.events:
        if event.transcript is None:
            filepath = settings.storage_path / event.audio_path
            text = await transcribe_audio_file(filepath)
            event.transcript = text
        transcripts.append({
            "event_id": event.id,
            "event_type": event.event_type,
            "occurred_at": event.occurred_at.isoformat(),
            "duration_seconds": event.duration_seconds,
            "transcript": event.transcript,
        })

    session.status = "analyzed"
    await db.commit()


    return {
        "session_id": session.id,
        "started_at": session.started_at.isoformat(),
        "ended_at": session.ended_at.isoformat() if session.ended_at else None,
        "events": transcripts,
    }


@router.get("/{session_id}/analysis")
async def get_analysis(
    session_id: int,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    """Get the transcribed events + motion data for a session — used by Hermes to analyze."""
    result = await db.execute(
        select(SleepSession)
        .options(selectinload(SleepSession.events), selectinload(SleepSession.motion_samples))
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
            "audio_url": f"/api/sleep/sessions/{session.id}/events/{event.id}/audio",
        })

    return {
        "session_id": session.id,
        "started_at": session.started_at.isoformat(),
        "ended_at": session.ended_at.isoformat() if session.ended_at else None,
        "status": session.status,
        "events": events_data,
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

    return FileResponse(filepath, media_type="audio/mpeg", filename=event.audio_path)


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
