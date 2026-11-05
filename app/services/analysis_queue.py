"""In-process, DB-backed queue for sleep analysis runs.

The queue is intentionally boring: an asyncio.Queue plus worker tasks, with the
authoritative state kept in ``sleep_sessions.status`` /
``sleep_analyses.status`` so a restart can resume instead of losing work. No
Celery, no broker — there is exactly one producer (the API) and one consumer
class (the fixed-shape analysis worker).
"""

from __future__ import annotations

import asyncio
import logging

from sqlalchemy import select

from app.core.config import settings
from app.database import async_session
from app.models import SleepSession
from app.services.analysis_worker import AnalysisError, analyze_session

logger = logging.getLogger(__name__)

QUEUED = "analysis_queued"


class AnalysisQueue:
    def __init__(self) -> None:
        self._queue: asyncio.Queue[int] | None = None
        self._workers: list[asyncio.Task[None]] = []
        self._inflight: set[int] = set()

    @property
    def running(self) -> bool:
        return bool(self._workers) and not self._workers[0].done()

    async def start(self) -> None:
        """Start workers and re-enqueue anything left queued by a previous run."""
        if self.running:
            return
        self._queue = asyncio.Queue(maxsize=1000)
        concurrency = max(1, settings.ANALYSIS_CONCURRENCY)
        self._workers = [asyncio.create_task(self._worker(i), name=f"analysis-worker-{i}") for i in range(concurrency)]
        await self.resume_pending()

    async def stop(self) -> None:
        for task in self._workers:
            task.cancel()
        for task in self._workers:
            try:
                await task
            except (asyncio.CancelledError, Exception):  # noqa: BLE001 - shutdown must not raise
                pass
        self._workers = []
        self._queue = None
        self._inflight.clear()

    async def resume_pending(self) -> int:
        """Pick up sessions whose analysis was interrupted (process restart)."""
        async with async_session() as db:
            result = await db.execute(select(SleepSession.id).where(SleepSession.status == QUEUED))
            pending = [row[0] for row in result.all()]
        for session_id in pending:
            await self.submit(session_id, mark_queued=False)
        if pending:
            logger.info("resumed %d queued sleep analyses", len(pending))
        return len(pending)

    async def submit(self, session_id: int, mark_queued: bool = True) -> bool:
        """Queue a session id. Returns False when it is already in flight."""
        if session_id in self._inflight:
            return False
        if mark_queued:
            async with async_session() as db:
                session = await db.get(SleepSession, session_id)
                if session is None:
                    return False
                session.status = QUEUED
                await db.commit()
        if self._queue is None:
            # Queue was never started (inline mode or worker disabled).
            raise AnalysisError("analysis queue is not running")
        self._queue.put_nowait(session_id)
        return True

    async def drain(self, timeout: float = 30.0) -> None:
        """Wait until the queue is empty and no session is in flight. Test helper."""
        deadline = asyncio.get_running_loop().time() + timeout
        while True:
            empty = self._queue is None or self._queue.empty()
            if empty and not self._inflight:
                return
            if asyncio.get_running_loop().time() > deadline:
                raise TimeoutError("analysis queue did not drain")
            await asyncio.sleep(0.02)

    async def _worker(self, index: int) -> None:
        assert self._queue is not None
        while True:
            session_id = await self._queue.get()
            self._inflight.add(session_id)
            try:
                await analyze_session(session_id)
                logger.info("analysis worker %d finished session %d", index, session_id)
            except asyncio.CancelledError:
                raise
            except AnalysisError as exc:
                logger.warning("analysis worker %d: session %d failed: %s", index, session_id, exc)
            except Exception:  # noqa: BLE001 - a bad night must not kill the worker
                logger.exception("analysis worker %d: session %d crashed", index, session_id)
            finally:
                self._inflight.discard(session_id)
                self._queue.task_done()


analysis_queue = AnalysisQueue()
