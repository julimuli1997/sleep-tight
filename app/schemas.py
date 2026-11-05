"""Pydantic v2 schemas for request/response validation."""

from datetime import datetime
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
    event_type: str
    occurred_at: datetime
    duration_seconds: int
    transcript: str | None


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


class SleepSessionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    user_id: int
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
