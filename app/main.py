"""FastAPI application entrypoint."""

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.core.config import settings
from app.database import create_tables
from app.routers import auth, settings as settings_router, sleep
from app.services.analysis_queue import analysis_queue

logger = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Create DB tables on startup (dev mode — use Alembic in production)
    await create_tables()
    # The fixed-shape analysis worker runs in-process: one queue, no broker.
    # Only started when ANALYSIS_MODE=worker and a key is configured.
    if settings.analysis_enabled:
        await analysis_queue.start()
        logger.info("analysis worker started (model=%s)", settings.ANALYSIS_MODEL)
    yield
    if settings.analysis_enabled:
        await analysis_queue.stop()
        logger.info("analysis worker stopped")


app = FastAPI(
    title="Sleep Tracker API",
    version="0.1.0",
    description="Sleep tracking backend with audio event detection and AI analysis",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Routers
app.include_router(auth.router, prefix="/api/auth", tags=["auth"])
app.include_router(sleep.router, prefix="/api/sleep", tags=["sleep"])
app.include_router(settings_router.router, prefix="/api", tags=["settings"])


@app.get("/health", tags=["system"])
async def health():
    return {"status": "ok", "version": "0.1.0"}
