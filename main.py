from fastapi import FastAPI
from contextlib import asynccontextmanager

from database import engine, async_session, DATABASE_URL
from models import Base
from routers import sleep_data, auth

@asynccontextmanager
async def lifespan(app: FastAPI):
    # on startup
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    yield
    # on shutdown
    await engine.dispose()


app = FastAPI(lifespan=lifespan)

app.include_router(auth.router, prefix="/api/auth")
app.include_router(sleep_data.router, prefix="/api/sleep")
