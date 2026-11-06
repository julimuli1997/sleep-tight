"""Pydantic v2 schemas for request/response validation."""

from datetime import datetime
from typing import Any

from pydantic import BaseModel, ConfigDict, EmailStr, Field


# --- Auth ---
class UserCreate(BaseModel):
    username: str = Field(min_length=3, max_length=50)
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)
    full_name: str | None = None


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    email: str
    full_name: str | None
    disabled: bool
    created_at: datetime


class Token(BaseModel):
    access_token: str
    token_type: str = "bearer"


# --- Sleep events ---
class AudioEventCreate(BaseModel):
    event_type: str = "unknown"
    occurred_at: datetime
    duration_seconds: int = 30


class AudioEventOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    session_id: int
    client_id: str | None = None
    event_type: str
    occurred_at: datetime
    duration_seconds: int
    transcript: str | None
    # JSON string here (ORM attribute); /analysis returns it parsed as an object.
    metrics: str | None = None


# --- Motion (Phase 3) ---
class MotionSampleCreate(BaseModel):
    timestamp: datetime
    acc_x: float
    acc_y: float
    acc_z: float


class MotionBatchCreate(BaseModel):
    samples: list[MotionSampleCreate] = Field(min_length=1, max_length=5000)


class MotionSampleOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    timestamp: datetime
    acc_x: float
    acc_y: float
    acc_z: float
    magnitude: float


# --- Sleep sessions ---
class SleepSessionCreate(BaseModel):
    started_at: datetime
    ended_at: datetime | None = None
    # Idempotency key: the app's own UUID for this night. Sending it again
    # updates that session instead of creating a second row.
    client_id: str | None = Field(default=None, max_length=64)


class SleepSessionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    user_id: int
    client_id: str | None = None
    started_at: datetime
    ended_at: datetime | None
    status: str
    events: list[AudioEventOut] = []
    created_at: datetime


class SleepSessionSummary(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    started_at: datetime
    ended_at: datetime | None
    status: str
    event_count: int = 0


# --- Analysis ---
class AnalysisFinding(BaseModel):
    """One model-produced finding. extra='forbid' so injected fields are rejected."""

    model_config = ConfigDict(extra="forbid")

    label: str = Field(min_length=1, max_length=120)
    detail: str = Field(min_length=1, max_length=600)
    confidence: float = Field(ge=0, le=1)
    event_ids: list[int] = Field(default_factory=list, max_length=20)


class AnalysisResult(BaseModel):
    """Strict contract for the analysis worker's model output."""

    model_config = ConfigDict(extra="forbid")

    summary: str = Field(min_length=1, max_length=2000)
    quality_score: int = Field(ge=1, le=10)
    confidence: float = Field(ge=0, le=1)
    findings: list[AnalysisFinding] = Field(default_factory=list, max_length=20)
    recommendations: list[str] = Field(default_factory=list, max_length=10)


class AnalysisOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    session_id: int
    status: str
    attempts: int
    last_error: str | None = None
    model: str | None = None
    summary: str | None
    findings: str | None
    quality_score: int | None
    created_at: datetime
    updated_at: datetime | None = None


class SessionWithAnalysis(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    session: SleepSessionOut
    analysis: AnalysisOut | None = None


# --- Intelligence settings --------------------------------------------------
class ProviderPresetOut(BaseModel):
    """One entry in the app's provider picker."""

    id: str
    label: str
    kind: str
    base_url: str
    model: str
    needs_key: bool


class LLMConfigOut(BaseModel):
    """The selected provider. The key itself is write-only."""

    provider: str
    model: str
    base_url: str
    has_key: bool
    key_hint: str | None = None


class SavedProviderOut(BaseModel):
    """What is already stored for one provider, so switching back is lossless."""

    model: str
    base_url: str
    has_key: bool
    key_hint: str | None = None


class PrivacyPolicy(BaseModel):
    """Which fields the backend may put on the wire. Absent key = unchanged default."""

    model_config = ConfigDict(extra="ignore")

    transcripts: bool = True
    event_details: bool = True
    acoustic_metrics: bool = True
    motion: bool = True
    session_times: bool = True
    redact_times: bool = True


class LLMUpdate(BaseModel):
    provider: str
    model: str = ""
    base_url: str = ""
    # omitted -> keep this provider's stored key, "" -> delete it, value -> replace it
    api_key: str | None = None


class SettingsOut(BaseModel):
    llm: LLMConfigOut
    privacy: PrivacyPolicy
    providers: list[ProviderPresetOut]
    saved: dict[str, SavedProviderOut]


class LLMTestOut(BaseModel):
    ok: bool
    provider: str
    model: str
    latency_ms: int
    reply: str


# --- Agent runs -------------------------------------------------------------
class AgentPreviewOut(BaseModel):
    policy: PrivacyPolicy
    payload: dict


class AgentRunOut(BaseModel):
    id: int
    provider: str | None = None
    model: str | None = None
    status: str
    latency_ms: int | None = None
    prompt_tokens: int | None = None
    completion_tokens: int | None = None
    result: AnalysisResult | None = None
    raw: str | None = None
    payload: Any | None = None
    error: str | None = None
    created_at: str | None = None


# --- Storage / operations ---
class StorageUsageOut(BaseModel):
    """Disk cost of the recordings — the number an operator has to watch."""

    clips: int
    clip_bytes: int
    disk_total_bytes: int
    disk_free_bytes: int
    # 0.0 … 1.0; alert below 0.15.
    free_ratio: float
