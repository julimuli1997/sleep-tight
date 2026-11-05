"""Audio transcription service using OpenAI Whisper API.

If no API key is configured, returns a placeholder so the app still works
in development without transcription.
"""

from pathlib import Path

from app.core.config import settings


async def transcribe_audio_file(filepath: Path) -> str:
    """Transcribe an audio file using OpenAI's Whisper API.

    Returns the transcribed text, or a placeholder if no API key is set.
    """
    if not settings.OPENAI_API_KEY:
        return "[transcription unavailable — no OPENAI_API_KEY configured]"

    from openai import AsyncOpenAI

    client = AsyncOpenAI(api_key=settings.OPENAI_API_KEY)

    with open(filepath, "rb") as f:
        response = await client.audio.transcriptions.create(
            model="whisper-1",
            file=f,
            language="en",
            response_format="text",
        )

    return response.strip() if isinstance(response, str) else str(response).strip()
