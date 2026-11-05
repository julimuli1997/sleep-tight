"""SQLAlchemy ORM models."""

from datetime import datetime, timezone

from sqlalchemy import Boolean, Column, DateTime, Float, ForeignKey, Integer, String, Text, UniqueConstraint, func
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
    # Status: "recording", "uploaded", "analysis_queued", "analyzing",
    # "analyzed", "analysis_failed"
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
    # Acoustic features as JSON (see services/acoustics.py): peak/rms in dBFS,
    # zero-crossing rate, spectral centroid, band energies. Computed locally on
    # first analysis; None when the clip could not be decoded.
    metrics = Column(Text, nullable=True)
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
    # Analysis lifecycle: "queued" | "running" | "succeeded" | "failed"
    status = Column(String, nullable=False, default="queued", server_default="queued")
    attempts = Column(Integer, nullable=False, default=0, server_default="0")
    last_error = Column(Text, nullable=True)
    # Which model produced this, and a hash of the exact prompt for audit
    model = Column(String, nullable=True)
    prompt_sha256 = Column(String, nullable=True)
    updated_at = Column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())
    # The full AI-generated analysis as structured text
    summary = Column(Text, nullable=True)
    # Validated findings, JSON-encoded (list of {label, detail, confidence, event_ids})
    findings = Column(Text, nullable=True)
    # Overall sleep quality score 1-10
    quality_score = Column(Integer, nullable=True)
    # Raw model reply, truncated — audit trail for injection / regression checks
    raw_response = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())

    session = relationship("SleepSession", back_populates="analysis", lazy="selectin")


class UserSettings(Base):
    """Per-user intelligence settings: which provider is selected, and the policy."""

    __tablename__ = "user_settings"

    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    # Selected provider id, one of llm.PROVIDERS
    provider = Column(String, nullable=False, default="openai", server_default="openai")
    # JSON object of privacy booleans (see services/privacy.DEFAULT_POLICY)
    privacy = Column(Text, nullable=False, default="{}", server_default="{}")
    updated_at = Column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())


class ProviderSetting(Base):
    """One row per (user, provider): model, base URL and the encrypted key.

    The key never leaves the server in plaintext — the API only ever reports
    whether one is stored plus its last four characters.
    """

    __tablename__ = "provider_settings"
    __table_args__ = (UniqueConstraint("user_id", "provider", name="uq_provider_setting_user"),)

    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    provider = Column(String, nullable=False)
    model = Column(String, nullable=False, default="", server_default="")
    base_url = Column(String, nullable=False, default="", server_default="")
    api_key_enc = Column(Text, nullable=True)
    key_hint = Column(String, nullable=True)
    updated_at = Column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())


class AgentRun(Base):
    """Audit trail for one synchronous /agent call (and the queued worker's twin).

    Stores exactly what went out (``payload``) and what came back (``raw``), so a
    surprising analysis can be diagnosed without re-sending data anywhere.
    """

    __tablename__ = "agent_runs"

    id = Column(Integer, primary_key=True, index=True)
    session_id = Column(Integer, ForeignKey("sleep_sessions.id", ondelete="CASCADE"), nullable=False)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    provider = Column(String, nullable=True)
    model = Column(String, nullable=True)
    status = Column(String, nullable=False, default="succeeded", server_default="succeeded")
    latency_ms = Column(Integer, nullable=True)
    prompt_tokens = Column(Integer, nullable=True)
    completion_tokens = Column(Integer, nullable=True)
    # JSON: the exact envelope sent to the provider
    payload = Column(Text, nullable=True)
    # Raw assistant reply, truncated
    raw = Column(Text, nullable=True)
    last_error = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=func.now())
