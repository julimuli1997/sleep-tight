"""Tiny in-process sliding-window rate limiter.

Deliberately not Redis: one process, one box, and the resource being protected
is the LLM quota behind /analyze. If the API is ever scaled to several workers
this needs to become a shared store, which is why the interface is small.
"""

from __future__ import annotations

import time
from collections import defaultdict, deque


class SlidingWindowLimiter:
    def __init__(self, max_events: int, window_seconds: float = 3600.0) -> None:
        self.max_events = max(1, max_events)
        self.window_seconds = window_seconds
        self._hits: dict[str, deque[float]] = defaultdict(deque)

    def allow(self, key: str) -> bool:
        now = time.monotonic()
        cutoff = now - self.window_seconds
        hits = self._hits[key]
        while hits and hits[0] < cutoff:
            hits.popleft()
        if len(hits) >= self.max_events:
            return False
        hits.append(now)
        return True

    def retry_after(self, key: str) -> int:
        hits = self._hits.get(key)
        if not hits:
            return 0
        return max(0, int(self.window_seconds - (time.monotonic() - hits[0])))

    def reset(self) -> None:
        self._hits.clear()
