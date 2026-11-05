"""FastAPI application entrypoint."""

from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.core.config import settings
from app.database import create_tables
from app.routers import auth, sleep


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Create DB tables on startup (dev mode — use Alembic in production)
    await create_tables()
    yield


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


@app.get("/health", tags=["system"])
async def health():
    return {"status": "ok", "version": "0.1.0"}
