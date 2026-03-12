import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from models import Base
from main import app
from database import get_db

SQLALCHEMY_DATABASE_URL = "sqlite:///./test.db"

engine = create_engine(
    SQLALCHEMY_DATABASE_URL, connect_args={"check_same_thread": False}
)
TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


Base.metadata.create_all(bind=engine)


def override_get_db():
    try:
        db = TestingSessionLocal()
        yield db
    finally:
        db.close()


app.dependency_overrides[get_db] = override_get_db


client = TestClient(app)


def test_create_user_and_get_sleep_data():
    # Create user
    user_data = {"username": "testuser", "password": "testpassword"}
    response = client.post("/api/auth/token", data=user_data)
    assert response.status_code == 200
    token = response.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}

    # Create sleep data
    sleep_data = {"duration": "8h", "quality": "good", "date": "2024-01-01", "id": 1, "user_id": 1}
    response = client.post("/api/sleep/", json=sleep_data, headers=headers)
    assert response.status_code == 200

    # Get sleep data
    response = client.get("/api/sleep/", headers=headers)
    assert response.status_code == 200
    assert len(response.json()) == 1
    assert response.json()[0]["duration"] == "8h"
