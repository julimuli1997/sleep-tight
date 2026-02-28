from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel

from schemas import SleepData
from security import get_current_active_user, get_db
from database import get_db
from models import SleepData as SleepDataModel

router = APIRouter()

@router.get("/", response_model=list[SleepData])
async def read_sleep_data(user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    query = db.execute("SELECT * FROM sleep_data WHERE user_id = :user_id", {"user_id": user.id})
    results = query.fetchall()
    return [SleepData(**result) for result in results]

@router.post("/", response_model=SleepData)
async def create_sleep_data(sleep_data: SleepData, user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    query = db.execute(
        "INSERT INTO sleep_data (user_id, duration, quality, date) VALUES (:user_id, :duration, :quality, :date)",
        {"user_id": user.id, "duration": sleep_data.duration, "quality": sleep_data.quality, "date": sleep_data.date},
    )
    await db.commit()
    query = db.execute("SELECT * FROM sleep_data WHERE id = :id", {"id": query.lastrowid})
    result = query.fetchone()
    return SleepData(**result)

@router.put("/{sleep_id}", response_model=SleepData)
async def update_sleep_data(sleep_id: int, sleep_data: SleepData, user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    query = db.execute(
        "SELECT * FROM sleep_data WHERE id = :id AND user_id = :user_id",
        {"id": sleep_id, "user_id": user.id},
    )
    result = query.fetchone()
    if not result:
        raise HTTPException(status_code=404, detail="Sleep data not found")
    
    query = db.execute(
        "UPDATE sleep_data SET duration = :duration, quality = :quality, date = :date WHERE id = :id",
        {"id": sleep_id, "duration": sleep_data.duration, "quality": sleep_data.quality, "date": sleep_data.date},
    )
    await db.commit()
    query = db.execute("SELECT * FROM sleep_data WHERE id = :id", {"id": sleep_id})
    result = query.fetchone()
    return SleepData(**result)

@router.delete("/{sleep_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_sleep_data(sleep_id: int, user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    query = db.execute(
        "SELECT * FROM sleep_data WHERE id = :id AND user_id = :user_id",
        {"id": sleep_id, "user_id": user.id},
    )
    result = query.fetchone()
    if not result:
        raise HTTPException(status_code=404, detail="Sleep data not found")
    
    query = db.execute("DELETE FROM sleep_data WHERE id = :id", {"id": sleep_id})
    await db.commit()
