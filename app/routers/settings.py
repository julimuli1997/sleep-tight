"""Intelligence settings: provider selection, write-only API keys, privacy policy.

The client cannot set its own defaults by omission: a missing field means "leave
the stored value alone", so a half-filled form never silently wipes a key.
"""

from __future__ import annotations

import json
import shutil

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core import keyvault
from app.core.config import settings
from app.core.security import get_current_active_user
from app.database import get_db
from app.models import ProviderSetting, User
from app.schemas import (
    LLMConfigOut,
    LLMTestOut,
    LLMUpdate,
    PrivacyPolicy,
    ProviderPresetOut,
    SavedProviderOut,
    SettingsOut,
    StorageUsageOut,
)
from app.services import llm, privacy, provider_config

router = APIRouter(prefix="/settings", tags=["settings"])


def _presets() -> list[ProviderPresetOut]:
    return [
        ProviderPresetOut(
            id=name,
            label=info["label"],
            kind=info["kind"],
            base_url=info["base_url"],
            model=info["model"],
            needs_key=bool(info["needs_key"]),
        )
        for name, info in llm.PROVIDERS.items()
    ]


def _config_out(config: provider_config.ProviderConfig, stored: ProviderSetting | None) -> LLMConfigOut:
    """Report the effective config; has_key reflects what is actually stored."""
    return LLMConfigOut(
        provider=config.provider,
        model=config.model,
        base_url=config.base_url,
        has_key=bool(stored and stored.api_key_enc),
        key_hint=stored.key_hint if stored else None,
    )


@router.get("", response_model=SettingsOut)
async def read_settings(
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    stored = await provider_config.saved_for(db, current_user.id)
    config = await provider_config.resolve(db, current_user.id)
    policy = await provider_config.policy_for(db, current_user.id)
    return SettingsOut(
        llm=_config_out(config, stored.get(config.provider)),
        privacy=PrivacyPolicy(**policy),
        providers=_presets(),
        saved={
            name: SavedProviderOut(
                model=row.model,
                base_url=row.base_url,
                has_key=bool(row.api_key_enc),
                key_hint=row.key_hint,
            )
            for name, row in stored.items()
        },
    )


@router.put("/llm", response_model=LLMConfigOut)
async def update_llm(
    payload: LLMUpdate,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    if payload.provider not in llm.PROVIDERS:
        raise HTTPException(
            status_code=422,
            detail=f"unknown provider {payload.provider!r}",
        )

    settings_row = await provider_config.settings_row(db, current_user.id)
    result = await db.execute(
        select(ProviderSetting).where(
            ProviderSetting.user_id == current_user.id,
            ProviderSetting.provider == payload.provider,
        )
    )
    row = result.scalar_one_or_none()
    if row is None:
        row = ProviderSetting(user_id=current_user.id, provider=payload.provider)
        db.add(row)

    row.model = payload.model.strip()
    row.base_url = payload.base_url.strip()

    if payload.api_key is not None:
        if payload.api_key.strip() == "":
            row.api_key_enc = None
            row.key_hint = None
        else:
            secret = payload.api_key.strip()
            row.api_key_enc = keyvault.encrypt(secret)
            row.key_hint = keyvault.hint(secret)

    settings_row.provider = payload.provider
    await db.commit()
    await db.refresh(row)

    config = await provider_config.resolve(db, current_user.id)
    return _config_out(config, row)


@router.put("/privacy", response_model=PrivacyPolicy)
async def update_privacy(
    payload: PrivacyPolicy,
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    policy = await provider_config.set_policy(db, current_user.id, payload.model_dump())
    return PrivacyPolicy(**policy)


@router.get("/storage", response_model=StorageUsageOut)
async def storage_usage(current_user: User = Depends(get_current_active_user)):
    """How much the recordings cost.

    The one operational number this deployment has to watch: clips accumulate
    (~5 MB per night) and nobody sees the disk filling until an upload fails.
    `free_ratio` is what a cron job or a monitor should alert on.
    """
    root = settings.storage_path
    clips = 0
    clip_bytes = 0
    if root.exists():
        for path in root.glob("*"):
            if path.is_file() and not path.name.startswith("."):
                clips += 1
                clip_bytes += path.stat().st_size

    try:
        usage = shutil.disk_usage(root if root.exists() else root.parent)
        total, free = usage.total, usage.free
    except OSError:
        total, free = 0, 0

    return StorageUsageOut(
        clips=clips,
        clip_bytes=clip_bytes,
        disk_total_bytes=total,
        disk_free_bytes=free,
        free_ratio=round(free / total, 3) if total else 0.0,
    )


@router.post("/llm/test", response_model=LLMTestOut)
async def test_llm(
    current_user: User = Depends(get_current_active_user),
    db: AsyncSession = Depends(get_db),
):
    config = await provider_config.resolve(db, current_user.id)
    try:
        result = await llm.chat(
            provider=config.provider,
            api_key=config.api_key,
            base_url=config.base_url,
            model=config.model,
            system_prompt="You are a connectivity probe. Reply with the single word: ok",
            user_prompt="ping",
            max_tokens=16,
            timeout=30.0,
        )
    except llm.LLMError as exc:
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=str(exc)) from exc

    return LLMTestOut(
        ok=True,
        provider=config.provider,
        model=config.model,
        latency_ms=result.latency_ms,
        reply=llm_text_or_placeholder(result.text),
    )


def llm_text_or_placeholder(text: str) -> str:
    return text or "(empty reply)"
