"""Audio transcription service using faster-whisper (local, no API key).

Runs Whisper locally on the machine's CPU. The first call downloads the model
(~150MB for 'base'), subsequent calls reuse the cached model.
"""

import asyncio
from functools import lru_cache
from pathlib import Path

from app.core.config import settings


@lru_cache(maxsize=1)
def _get_model():
    """Lazy-load the Whisper model (cached after first use)."""
    from faster_whisper import WhisperModel

    return WhisperModel(
        settings.WHISPER_MODEL,
        device=settings.WHISPER_DEVICE,
        compute_type=settings.WHISPER_COMPUTE_TYPE,
    )


def _transcribe_sync(filepath: Path) -> str:
    """Synchronous transcription — called via thread pool."""
    model = _get_model()
    segments, _info = model.transcribe(
        str(filepath),
        language="en",
        beam_size=5,
        vad_filter=True,  # skip silence, faster
    )
    return " ".join(segment.text.strip() for segment in segments).strip()



async def transcribe_audio_file(filepath: Path) -> str:
    """Transcribe an audio file using local faster-whisper.

    Runs in a thread pool so the async event loop isn't blocked.
    """
    try:
        return await asyncio.to_thread(_transcribe_sync, filepath)
    except Exception as e:
        return f"[transcription error: {e}]"
