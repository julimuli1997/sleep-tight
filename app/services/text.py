"""Untrusted-text hygiene for anything that reaches a model.

Kept in its own module so the payload builder and the worker can share it
without importing each other.
"""

from __future__ import annotations

import re

_CONTROL_CHARS = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")
_ANSI_ESCAPE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
_WHITESPACE = re.compile(r"[ \t\r\n\f\v]+")


def sanitize_text(value: str | None, limit: int) -> str:
    """Strip control/ANSI bytes and cap length before untrusted text reaches a model."""
    if not value:
        return ""
    cleaned = _ANSI_ESCAPE.sub("", value)
    cleaned = _CONTROL_CHARS.sub("", cleaned)
    cleaned = _WHITESPACE.sub(" ", cleaned).strip()
    return cleaned[:limit]
