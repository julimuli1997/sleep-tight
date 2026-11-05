"""Test configuration: ensure a fresh database for each test."""

import os
from pathlib import Path

_DB_PATH = Path(__file__).parent / "test.db"
os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{_DB_PATH}"
os.environ["SECRET_KEY"] = "test-secret-key-for-testing-only"

import pytest
from app.database import engine
from app.models import Base


@pytest.fixture(autouse=True)
async def clean_db():
    """Drop and recreate all tables before each test."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.drop_all)
        await conn.run_sync(Base.metadata.create_all)
    yield
