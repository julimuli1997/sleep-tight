"""Application configuration loaded from environment variables."""

import os
from pathlib import Path
from typing import Literal

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # Core
    SECRET_KEY: str = "dev-secret-change-me"
    DATABASE_URL: str = "sqlite+aiosqlite:///./sleep_tracker.db"

    # JWT
    ALGORITHM: str = "HS256"
    # There is no refresh flow, and the app keeps the token in the Keychain and
    # uses it for hours (a night's recording, then reading it back the next
    # morning). A one-hour token meant every request after the first hour came
    # back 401 - uploads had already succeeded, so it looked like the server was
    # rejecting the user. 30 days trades that for a monthly re-login; narrow it
    # with the env var if you expose the API beyond a private network.
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 60 * 24 * 30

    # Whisper model for local transcription (faster-whisper)
    WHISPER_MODEL: str = "base"  # tiny, base, small, medium, large-v3
    WHISPER_DEVICE: str = "cpu"  # cpu or auto
    WHISPER_COMPUTE_TYPE: str = "int8"  # int8, float16, float32

    # Audio clip storage
    STORAGE_DIR: str = "./storage"

    # --- Upload hardening -------------------------------------------------
    # Hard cap per audio clip. Bodies are streamed to disk and aborted past this.
    MAX_AUDIO_BYTES: int = 10 * 1024 * 1024
    # Per-session event cap, so one client cannot fill the disk.
    MAX_EVENTS_PER_SESSION: int = 200
    # Extensions we will store. The actual file type is decided by magic bytes,
    # not by this list or by the client-supplied filename.
    ALLOWED_AUDIO_EXTENSIONS: str = "m4a,mp4,wav,mp3,caf,aac"
    # Analysis trigger budget per user per hour (protects the LLM quota).
    ANALYSIS_RATE_LIMIT_PER_HOUR: int = 12

    # --- Sleep analysis worker -------------------------------------------
    # "inline": /analyze transcribes and returns the transcripts (legacy).
    # "worker": /analyze queues one fixed-shape, tool-less LLM analysis run.
    ANALYSIS_MODE: Literal["inline", "worker"] = "inline"
    ANALYSIS_BASE_URL: str = "https://ollama.com/v1"
    ANALYSIS_MODEL: str = "deepseek-v4.1-flash"
    # Leave empty to fall back to OLLAMA_API_KEY from the environment.
    ANALYSIS_API_KEY: str = ""
    ANALYSIS_TIMEOUT_SECONDS: float = 120.0
    # 1 = no retry. Retries only fire on invalid model output or transport errors.
    ANALYSIS_MAX_ATTEMPTS: int = 2
    ANALYSIS_CONCURRENCY: int = 1
    ANALYSIS_MAX_OUTPUT_TOKENS: int = 1200
    ANALYSIS_TEMPERATURE: float = 0.0
    # Untrusted-input budgets: anything past these is dropped before the model
    # sees it (injection surface + runaway whisper output on music/silence).
    ANALYSIS_MAX_INPUT_EVENTS: int = 60
    ANALYSIS_MAX_TRANSCRIPT_CHARS: int = 2000

    # CORS
    CORS_ORIGINS: str = "http://localhost:3000,http://localhost:8080"

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.CORS_ORIGINS.split(",") if o.strip()]

    @property
    def storage_path(self) -> Path:
        p = Path(self.STORAGE_DIR)
        p.mkdir(parents=True, exist_ok=True)
        return p

    @property
    def allowed_audio_extensions(self) -> set[str]:
        return {e.strip().lower().lstrip(".") for e in self.ALLOWED_AUDIO_EXTENSIONS.split(",") if e.strip()}

    @property
    def analysis_api_key(self) -> str:
        """Dedicated analysis key if set, else the shared OLLAMA_API_KEY."""
        return self.ANALYSIS_API_KEY or os.environ.get("OLLAMA_API_KEY", "")

    @property
    def analysis_enabled(self) -> bool:
        return self.ANALYSIS_MODE == "worker" and bool(self.analysis_api_key)


settings = Settings()
