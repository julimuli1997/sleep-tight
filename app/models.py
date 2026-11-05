"""SQLAlchemy ORM models."""

from datetime import datetime, timezone

from sqlalchemy import Boolean, Column, DateTime, Float, ForeignKey, Integer, String, Text, func
from sqlalchemy.orm import relationship

from app.database import Base


class User(Base):
    __tablename__ = "users"

    id = Column(Integer, primary_key=True, index=True)
    username = Column(String, unique=True, index=True, nullable=False)
    email = Column(String, unique=True, index=True, nullable=False)
    full_name = Column(String, nullable=True)
    hashed_password = Column(String, nullable=False)
    disabled = Column(Boolean, default=False)
    created_at = Column(DateTime(timezone=True), server_default=func.now())

    sleep_sessions = relationship("SleepSession", back_populates="user", cascade="all, delete-orphan", lazy="selectin")


class SleepSession(Base):
    __tablename__ = "sleep_sessions"

    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    started_at = Column(DateTime(timezone=True), nullable=False)
    ended_at = Column(DateTime(timezone=True), nullable=True)
    # Status: "recording", "uploaded", "analyzed"
    status = Column(String, default="uploaded", nullable=False)
    created_at = Column(DateTime(timezone=True), server_default=func.now())

    user = relationship("User", back_populates="sleep_sessions", lazy="selectin")
    events = relationship("AudioEvent", back_populates="session", cascade="all, delete-orphan", lazy="selectin")
    motion_samples = relationship("MotionSample", back_populates="session", cascade="all, delete-orphan", lazy="selectin")
    analysis = relationship("SleepAnalysis", back_populates="session", uselist=False, cascade="all, delete-orphan", lazy="selectin")


class AudioEvent(Base):
    __tablename__ = "audio_events"

    id = Column(Integer, primary_key=True, index=True)
    session_id = Column(Integer, ForeignKey("sleep_sessions.id", ondelete="CASCADE"), nullable=False)
    # Event type hint from the app: "snoring", "talking", "breathing", "noise", "unknown"
    event_type = Column(String, default="unknown", nullable=False)
    # Timestamp within the session when the event was detected
    occurred_at = Column(DateTime(timezone=True), nullable=False)
    duration_seconds = Column(Integer, nullable=False, default=30)
    # Relative path to the audio clip in storage
    audio_path = Column(String, nullable=False)
    # Whisper transcription (filled after analysis)
    transcript = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())

    session = relationship("SleepSession", back_populates="events", lazy="selectin")


class MotionSample(Base):
    """Accelerometer sample for sleep phase analysis (Phase 3)."""
    __tablename__ = "motion_samples"

    id = Column(Integer, primary_key=True, index=True)
    session_id = Column(Integer, ForeignKey("sleep_sessions.id", ondelete="CASCADE"), nullable=False)
    timestamp = Column(DateTime(timezone=True), nullable=False)
    acc_x = Column(Float, nullable=False)
    acc_y = Column(Float, nullable=False)
    acc_z = Column(Float, nullable=False)
    # Pre-computed magnitude: sqrt(x^2 + y^2 + z^2) - 1 (deviation from gravity)
    magnitude = Column(Float, nullable=False)
    created_at = Column(DateTime(timezone=True), server_default=func.now())

    session = relationship("SleepSession", back_populates="motion_samples", lazy="selectin")


class SleepAnalysis(Base):
    __tablename__ = "sleep_analyses"

    id = Column(Integer, primary_key=True, index=True)
    session_id = Column(Integer, ForeignKey("sleep_sessions.id", ondelete="CASCADE"), nullable=False, unique=True)
    # The full AI-generated analysis as structured text
    summary = Column(Text, nullable=True)
    # Key findings as a simple delimited string (could be JSON later)
    findings = Column(Text, nullable=True)
    # Overall sleep quality score 1-10
    quality_score = Column(Integer, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())

    session = relationship("SleepSession", back_populates="analysis", lazy="selectin")
