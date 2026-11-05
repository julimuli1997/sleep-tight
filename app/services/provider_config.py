"""Resolves which provider a request should use.

Order: the user's own saved configuration, then the environment (``.env``).
A user row that is incomplete — no model, no base URL, key required but absent —
falls through to the environment instead of failing the analysis, so a fresh
install works out of the box with the shared key.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core import keyvault
from app.core.config import settings
from app.models import ProviderSetting, UserSettings
from app.services import llm, privacy


@dataclass
class ProviderConfig:
    provider: str
    model: str
    base_url: str
    api_key: str | None
    needs_key: bool
    source: str  # "user" | "env"

    @property
    def ready(self) -> bool:
        return bool(self.base_url and self.model and (self.api_key or not self.needs_key))


def env_config() -> ProviderConfig:
    base, model = llm.effective("custom", settings.ANALYSIS_BASE_URL, settings.ANALYSIS_MODEL)
    return ProviderConfig("custom", model, base, settings.analysis_api_key or None, True, "env")


async def settings_row(db: AsyncSession, user_id: int) -> UserSettings:
    """Fetch the settings row, creating it on first touch."""
    row = await db.get(UserSettings, user_id)
    if row is None:
        row = UserSettings(user_id=user_id, provider="openai", privacy="{}")
        db.add(row)
        await db.commit()
        await db.refresh(row)
    return row


async def policy_for(db: AsyncSession, user_id: int) -> dict[str, bool]:
    row = await settings_row(db, user_id)
    return privacy.normalize(row.privacy)


async def set_policy(db: AsyncSession, user_id: int, raw: Any) -> dict[str, bool]:
    row = await settings_row(db, user_id)
    policy = privacy.normalize(raw)
    row.privacy = json.dumps(policy)
    await db.commit()
    return policy


async def saved_for(db: AsyncSession, user_id: int) -> dict[str, ProviderSetting]:
    result = await db.execute(select(ProviderSetting).where(ProviderSetting.user_id == user_id))
    return {row.provider: row for row in result.scalars()}


async def selected_provider(db: AsyncSession, user_id: int) -> str:
    row = await settings_row(db, user_id)
    return row.provider if row.provider in llm.PROVIDERS else "custom"


async def resolve(db: AsyncSession, user_id: int) -> ProviderConfig:
    """The provider to use for this user right now."""
    provider = await selected_provider(db, user_id)
    result = await db.execute(
        select(ProviderSetting).where(
            ProviderSetting.user_id == user_id, ProviderSetting.provider == provider
        )
    )
    stored = result.scalar_one_or_none()
    info = llm.provider_info(provider)
    base, model = llm.effective(provider, stored.base_url if stored else "", stored.model if stored else "")
    api_key = keyvault.decrypt(stored.api_key_enc) if stored else None
    config = ProviderConfig(provider, model, base, api_key, bool(info["needs_key"]), "user")
    if config.ready:
        return config
    return env_config()
