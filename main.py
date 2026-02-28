from fastapi import FastAPI, Depends, HTTPException, status, APIRouter
from fastapi.security import OAuth2PasswordBearer, OAuth2PasswordRequestForm
from sqlalchemy.ext.asyncio import create_async_engine, AsyncSession
from databases import Database
from dotenv import load_dotenv
import os

# Load environment variables
load_dotenv()

SECRET_KEY = os.getenv("SECRET_KEY")
ALGORITHM = "HS256"
ACCESS_TOKEN_EXPIRE_MINUTES = 30

DATABASE_URL = f"sqlite+aiosqlite:///./sleep_tracker.db"

database = Database(DATABASE_URL)
engine = create_async_engine(
    DATABASE_URL, connect_args={"check_same_thread": False}
)

async def get_db():
    async with engine.begin() as conn:
        db = AsyncSession(bind=conn)
        try:
            yield db
        finally:
            await db.close()

# FastAPI application
app = FastAPI()

# Include routers
from routers import sleep_data, auth

app.include_router(auth.router, prefix="/api/auth")
app.include_router(sleep_data.router, prefix="/api/sleep")

@app.on_event("startup")
async def startup():
    await database.connect()
    await create_tables(database)

@app.on_event("shutdown")
async def shutdown():
    await database.disconnect()
