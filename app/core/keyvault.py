"""Secret handling for provider API keys.

AES-128-CBC + HMAC-SHA256 (Fernet) with a key derived from ``SECRET_KEY``. This
is at-rest encryption only: it stops a copied ``sleep_tracker.db`` from handing
out usable provider keys.

Rotation caveat: changing ``SECRET_KEY`` makes every stored key undecryptable.
That is acceptable by design — the app shows "no key stored" and the user
re-enters theirs in Settings. Never log a decrypted key.
"""

from __future__ import annotations

import base64
import hashlib

from cryptography.fernet import Fernet, InvalidToken

from app.core.config import settings


def _fernet() -> Fernet:
    material = hashlib.sha256(settings.SECRET_KEY.encode("utf-8")).digest()
    return Fernet(base64.urlsafe_b64encode(material))


def encrypt(secret: str) -> str:
    return _fernet().encrypt(secret.encode("utf-8")).decode("ascii")


def decrypt(token: str | None) -> str | None:
    """Return the plaintext, or None when the token is absent or unreadable."""
    if not token:
        return None
    try:
        return _fernet().decrypt(token.encode("ascii")).decode("utf-8")
    except (InvalidToken, ValueError):
        return None


def hint(secret: str) -> str:
    """Last four characters, so the UI can show which key is stored without it."""
    cleaned = secret.strip()
    return f"…{cleaned[-4:]}" if len(cleaned) >= 8 else "…"
