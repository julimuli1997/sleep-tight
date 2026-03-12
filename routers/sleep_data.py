from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel

from schemas import SleepData
from security import get_current_active_user
from database import get_db
from models import SleepData as SleepDataModel, User
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select

router = APIRouter()

@router.get("/", response_model=list[SleepData])
async def read_sleep_data(user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    query = await db.execute(select(SleepDataModel).where(SleepDataModel.user_id == user.id))
    results = query.scalars().all()
    return results

@router.post("/", response_model=SleepData)
async def create_sleep_data(sleep_data: SleepData, user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    db_sleep_data = SleepDataModel(**sleep_data.dict(), user_id=user.id)
    db.add(db_sleep_data)
    await db.commit()
    await db.refresh(db_sleep_data)
    return db_sleep_data

@router.put("/{sleep_id}", response_model=SleepData)
async def update_sleep_data(sleep_id: int, sleep_data: SleepData, user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    query = await db.execute(select(SleepDataModel).where(SleepDataModel.id == sleep_id, SleepDataModel.user_id == user.id))
    db_sleep_data = query.scalars().first()
    if not db_sleep_data:
        raise HTTPException(status_code=404, detail="Sleep data not found")
    
    for key, value in sleep_data.dict().items():
        setattr(db_sleep_data, key, value)

    await db.commit()
    await db.refresh(db_sleep_data)
    return db_sleep_data

@router.delete("/{sleep_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_sleep_data(sleep_id: int, user: User = Depends(get_current_active_user), db: AsyncSession = Depends(get_db)):
    query = await db.execute(select(SleepDataModel).where(SleepDataModel.id == sleep_id, SleepDataModel.user_id == user.id))
    db_sleep_data = query.scalars().first()
    if not db_sleep_data:
        raise HTTPException(status_code=404, detail="Sleep data not found")
    
    await db.delete(db_sleep_data)
    await db.commit()
