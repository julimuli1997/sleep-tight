"""Test configuration: ensure a fresh database for each test."""

import os
import shutil
from pathlib import Path

_DB_PATH = Path(__file__).parent / "test.db"
_STORAGE = Path(__file__).parent / "storage_test"
os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{_DB_PATH}"
os.environ["SECRET_KEY"] = "test-secret-key-for-testing-only"
os.environ["STORAGE_DIR"] = str(_STORAGE)
# A local .env may configure a hosted instance (worker mode, real API key).
# Tests must not inherit that: pin the LLM out of the default path.
os.environ["ANALYSIS_MODE"] = "inline"
os.environ["ANALYSIS_API_KEY"] = ""
os.environ.pop("OLLAMA_API_KEY", None)

import pytest
from app.database import engine
from app.models import Base


@pytest.fixture(autouse=True)
async def clean_db():
    """Drop and recreate all tables before each test, and clear stored clips."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.drop_all)
        await conn.run_sync(Base.metadata.create_all)
    shutil.rmtree(_STORAGE, ignore_errors=True)
    _STORAGE.mkdir(parents=True, exist_ok=True)
    yield
