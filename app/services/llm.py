"""Provider adapters for the analysis completion.

Two wire formats cover every provider worth supporting here:

    openai      POST {base}/chat/completions      Bearer auth
                (also Ollama, OpenRouter, Together, Groq, vLLM, LM Studio, ollama.com)
    anthropic   POST {base}/messages              x-api-key

Async httpx, because the whole analysis path is async. This module is the only
place that knows about provider wire formats; the worker just asks for text.
"""

from __future__ import annotations

import time
from dataclasses import dataclass
from typing import Any

import httpx

DEFAULT_TIMEOUT = 120.0

# Wire format per provider, plus the defaults the app shows in its picker.
PROVIDERS: dict[str, dict[str, Any]] = {
    "openai": {
        "label": "OpenAI",
        "kind": "openai",
        "base_url": "https://api.openai.com/v1",
        "model": "gpt-4o-mini",
        "needs_key": True,
    },
    "anthropic": {
        "label": "Anthropic",
        "kind": "anthropic",
        "base_url": "https://api.anthropic.com/v1",
        "model": "claude-3-5-haiku-latest",
        "needs_key": True,
    },
    "ollama": {
        "label": "Ollama (local)",
        "kind": "openai",
        "base_url": "http://localhost:11434/v1",
        "model": "llama3.1",
        "needs_key": False,
    },
    "custom": {
        "label": "Other (OpenAI-compatible)",
        "kind": "openai",
        "base_url": "",
        "model": "",
        "needs_key": True,
    },
}


class LLMError(Exception):
    """Carries a message safe to show in the app."""


@dataclass
class LLMResult:
    text: str
    latency_ms: int
    prompt_tokens: int | None = None
    completion_tokens: int | None = None


def provider_info(name: str) -> dict[str, Any]:
    return PROVIDERS.get(name, PROVIDERS["custom"])


def effective(name: str, base_url: str | None, model: str | None) -> tuple[str, str]:
    """Fill base URL and model from the preset when the user left them empty."""
    info = provider_info(name)
    return (base_url or info["base_url"]).rstrip("/"), (model or info["model"])


async def chat(
    *,
    provider: str,
    api_key: str | None,
    base_url: str,
    model: str,
    system_prompt: str,
    user_prompt: str,
    messages: list[dict[str, str]] | None = None,
    max_tokens: int = 1200,
    temperature: float = 0.0,
    json_mode: bool = False,
    timeout: float = DEFAULT_TIMEOUT,
) -> LLMResult:
    """One completion. ``messages`` overrides system/user prompts when given."""
    info = provider_info(provider)
    kind = info["kind"]
    base, model = effective(provider, base_url, model)
    if not base:
        raise LLMError("no base URL configured for this provider")
    if not model:
        raise LLMError("no model configured")
    if info["needs_key"] and not api_key:
        raise LLMError("no API key configured")

    convo = messages or [
        {"role": "system", "content": system_prompt},
        {"role": "user", "content": user_prompt},
    ]
    started = time.monotonic()

    async with httpx.AsyncClient(timeout=timeout) as client:
        if kind == "anthropic":
            body: dict[str, Any] = {
                "model": model,
                "max_tokens": max_tokens,
                "messages": [m for m in convo if m["role"] != "system"],
            }
            # Anthropic takes the system prompt as a top-level field.
            system = "\n\n".join(m["content"] for m in convo if m["role"] == "system")
            if system:
                body["system"] = system
            response = await client.post(
                f"{base}/messages",
                json=body,
                headers={
                    "x-api-key": api_key or "",
                    "anthropic-version": "2023-06-01",
                },
            )
            _raise_for_provider(response)
            data = response.json()
            blocks = data.get("content") or []
            text = "".join(b.get("text", "") for b in blocks if b.get("type") == "text").strip()
            usage = data.get("usage") or {}
            return LLMResult(
                text=text,
                latency_ms=int((time.monotonic() - started) * 1000),
                prompt_tokens=usage.get("input_tokens"),
                completion_tokens=usage.get("output_tokens"),
            )

        body = {
            "model": model,
            "max_tokens": max_tokens,
            "temperature": temperature,
            "messages": convo,
            "stream": False,
        }
        if json_mode:
            body["response_format"] = {"type": "json_object"}
        headers = {"Authorization": f"Bearer {api_key}"} if api_key else {}
        response = await client.post(f"{base}/chat/completions", json=body, headers=headers)
        if response.status_code == 400 and "response_format" in response.text and json_mode:
            # Server has no JSON mode: fall back to prompt-only JSON enforcement.
            body.pop("response_format", None)
            response = await client.post(f"{base}/chat/completions", json=body, headers=headers)
        _raise_for_provider(response)
        data = response.json()

    choices = data.get("choices") or []
    if not choices:
        raise LLMError("provider returned no choices")
    message = choices[0].get("message") or {}
    usage = data.get("usage") or {}
    return LLMResult(
        text=(message.get("content") or "").strip(),
        latency_ms=int((time.monotonic() - started) * 1000),
        prompt_tokens=usage.get("prompt_tokens"),
        completion_tokens=usage.get("completion_tokens"),
    )


def _raise_for_provider(response: httpx.Response) -> None:
    if response.status_code < 400:
        return
    detail = response.text[:600]
    message = detail
    try:
        parsed = response.json()
        if isinstance(parsed, dict):
            error = parsed.get("error")
            if isinstance(error, dict) and error.get("message"):
                message = str(error["message"])
            elif parsed.get("message"):
                message = str(parsed["message"])
    except ValueError:
        pass
    raise LLMError(f"{response.status_code} from provider: {message}")
