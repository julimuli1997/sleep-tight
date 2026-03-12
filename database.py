from sqlalchemy.ext.asyncio import create_async_engine, AsyncSession
from sqlalchemy.orm import sessionmaker

DATABASE_URL = "sqlite+aiosqlite:///./sleep_tracker.db"
engine = create_async_engine(DATABASE_URL, connect_args={"check_same_thread": False})
async_session = sessionmaker(engine, class_=AsyncSession)

async def get_db():
    async with engine.begin() as conn:
        db = AsyncSession(bind=conn)
        try:
            yield db
        finally:
            await db.close()
