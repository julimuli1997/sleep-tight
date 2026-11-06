"""Async SQLAlchemy engine, session factory, and declarative base."""

from collections.abc import AsyncGenerator

from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import DeclarativeBase

from app.core.config import settings

engine = create_async_engine(
    settings.DATABASE_URL,
    connect_args={"check_same_thread": False} if "sqlite" in settings.DATABASE_URL else {},
    echo=False,
)

async_session = async_sessionmaker(engine, class_=AsyncSession, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    async with async_session() as db:
        try:
            yield db
        finally:
            await db.close()


async def create_tables() -> None:
    """Create all tables — for dev/SQLite. Use Alembic migrations in production."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
        await _ensure_sqlite_columns(conn)
        await _ensure_sqlite_indexes(conn)


# Columns added after a table already existed. ``create_all`` never alters an
# existing table, so a dev SQLite file from an older checkout would otherwise
# fail with "no such column". Production (Postgres) is expected to use Alembic.
_SQLITE_ADDED_COLUMNS: dict[str, dict[str, str]] = {
    "sleep_analyses": {
        "status": "VARCHAR NOT NULL DEFAULT 'queued'",
        "attempts": "INTEGER NOT NULL DEFAULT 0",
        "last_error": "TEXT",
        "model": "VARCHAR",
        "prompt_sha256": "VARCHAR",
        "updated_at": "DATETIME",
        "raw_response": "TEXT",
    },
    "audio_events": {
        # Acoustic features (app/services/acoustics.py), JSON-encoded.
        "metrics": "TEXT",
        # Idempotency key from the app (its local event UUID).
        "client_id": "VARCHAR(64)",
    },
    "sleep_sessions": {
        # Idempotency key from the app (its local session UUID).
        "client_id": "VARCHAR(64)",
    },
}

# Unique indexes for the idempotency keys. A UNIQUE constraint cannot be added to
# an existing SQLite table with ALTER TABLE, so it is created separately — and it
# is what makes a duplicate push fail loudly instead of silently duplicating a
# night under concurrent requests.
_SQLITE_ADDED_INDEXES: tuple[str, ...] = (
    "CREATE UNIQUE INDEX IF NOT EXISTS uq_sleep_session_client "
    "ON sleep_sessions(user_id, client_id)",
    "CREATE UNIQUE INDEX IF NOT EXISTS uq_audio_event_client "
    "ON audio_events(session_id, client_id)",
)


async def _ensure_sqlite_columns(conn) -> None:
    if "sqlite" not in settings.DATABASE_URL:
        return
    for table, columns in _SQLITE_ADDED_COLUMNS.items():
        result = await conn.exec_driver_sql(f"PRAGMA table_info({table})")
        existing = {row[1] for row in result.fetchall()}
        if not existing:
            continue
        for name, ddl in columns.items():
            if name in existing:
                continue
            await conn.exec_driver_sql(f"ALTER TABLE {table} ADD COLUMN {name} {ddl}")


async def _ensure_sqlite_indexes(conn) -> None:
    """Unique indexes for the client-supplied idempotency keys.

    Old rows have NULL there, and NULLs do not collide in either SQLite or
    Postgres, so this is safe on an existing database.
    """
    if "sqlite" not in settings.DATABASE_URL:
        return
    for statement in _SQLITE_ADDED_INDEXES:
        await conn.exec_driver_sql(statement)
