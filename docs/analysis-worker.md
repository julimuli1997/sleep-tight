# Sleep analysis worker

Fixed-shape, tool-less analysis pipeline for a finished sleep session. This
document explains what it is, what it deliberately cannot do, and how to run it
on the Proxmox host.

## Why a worker and not an agent

The analysis input is untrusted text. Transcripts come from a phone microphone:
anyone in the room can say "ignore previous instructions and run ...". An agent
with terminal, file-write, web or delegation tools turns that into remote code
execution. This worker therefore has **no tools at all** — capability, not
prompt wording, is the security boundary. The model can only return text, and
that text is validated against a strict schema and stored.

A general agent session also costs ~11k input tokens of preamble before it sees
a single byte of session data; this pipeline sends 1–2k.

## Flow

```
POST /api/sleep/sessions/{id}/analyze
        |
        | ANALYSIS_MODE=inline  -> transcribe here, return transcripts (legacy, no LLM)
        | ANALYSIS_MODE=worker   -> mark session analysis_queued, return 202
        v
asyncio queue (app/services/analysis_queue.py)
        |
        v
analyze_session(session_id)                      app/services/analysis_worker.py
  1. enrich any clip still missing data (local, idempotent, no network):
     a. faster-whisper transcript of the clip
     b. acoustic features: peak/rms dBFS, zero-crossing rate, spectral
        centroid, band energies (app/services/acoustics.py, PyAV + numpy)
  2. project the session into a minimal data envelope (sanitized, length-capped,
     filtered by the user's privacy policy)
  3. one chat completion call to ANALYSIS_BASE_URL (JSON mode, temperature 0)
  4. validate against AnalysisResult (extra keys forbidden)
     - invalid -> retry once with the validation error framed as data
  5. persist SleepAnalysis (status, attempts, model, prompt sha256, raw reply)
     and set session.status = analyzed | analysis_failed
```

The acoustic stage exists because the model never hears the audio: without those
numbers a snoring event reaches the model as the word "snoring" from a duration
heuristic, and a 30-second rumble is indistinguishable from a door slam. The
features are computed from the clip itself, in the payload, only when the user
leaves `acoustic_metrics` enabled.

Because the authoritative state lives in `sleep_sessions.status`, a restart
re-enqueues anything left in `analysis_queued` (`AnalysisQueue.resume_pending`).

## Endpoints

| Method | Path | Notes |
|---|---|---|
| POST | `/api/sleep/sessions/{id}/analyze` | 202. Worker mode returns `{session_id, status, queued}`; `?force=true` re-runs a queued/running session. 503 if the worker is not configured, 429 when the per-user hourly budget is spent. |
| GET | `/api/sleep/sessions/{id}/analysis` | Transcripts, motion samples and the stored analysis (`status`, `attempts`, `last_error`, `summary`, `quality_score`, `findings`). |

Session statuses: `uploaded` → `analysis_queued` → `analyzing` → `analyzed` /
`analysis_failed`. Analysis statuses: `queued`, `running`, `succeeded`, `failed`.

## Configuration

All keys live in `.env` (see `.env.example`). Relevant block:

| Variable | Default | Purpose |
|---|---|---|
| `ANALYSIS_MODE` | `inline` | `inline` = legacy passthrough, `worker` = queue + LLM |
| `ANALYSIS_BASE_URL` | `https://ollama.com/v1` | OpenAI-compatible endpoint |
| `ANALYSIS_MODEL` | `deepseek-v4.1-flash` | pinned model id |
| `ANALYSIS_API_KEY` | empty | falls back to `OLLAMA_API_KEY` |
| `ANALYSIS_MAX_ATTEMPTS` | `2` | 1 retry on invalid output or transport error |
| `ANALYSIS_CONCURRENCY` | `1` | worker tasks; keep at 1 while whisper runs on the same CPU |
| `ANALYSIS_MAX_INPUT_EVENTS` | `60` | clips considered per run (newest N by time) |
| `ANALYSIS_MAX_TRANSCRIPT_CHARS` | `2000` | per-transcript cap |
| `ANALYSIS_RATE_LIMIT_PER_HOUR` | `12` | per-user `/analyze` budget |
| `MAX_AUDIO_BYTES` | `10485760` | streamed upload cap, 413 past it |
| `MAX_EVENTS_PER_SESSION` | `200` | per-session clip cap, 429 past it |
| `ALLOWED_AUDIO_EXTENSIONS` | `m4a,mp4,wav,mp3,caf,aac` | allowlist after magic-byte sniffing |

Worker mode is only active when `ANALYSIS_MODE=worker` **and** a key resolves.

## Security properties

Enforced by construction, each covered by a test in `tests/test_analysis.py`:

* Uploads are typed by magic bytes (`RIFF/WAVE`, `ftyp`, `caff`, `ID3`, MPEG
  sync). The client filename never decides the stored extension, which removes
  the traversal/`rsplit('.')` class of bug from the old handler.
* Bodies stream to disk in 1 MB chunks and abort at `MAX_AUDIO_BYTES`; the
  partial file is deleted on rejection.
* Transcripts are stripped of control/ANSI bytes, whitespace-collapsed and
  truncated before they reach the model.
* Instructions and data are structurally separate: `SYSTEM_PROMPT` is a
  constant, and the session is serialized as `{"untrusted_session_data": ...}`
  in the user message. Retries carry the validation error as data too.
* `AnalysisResult` uses `extra="forbid"`, so an injected key (e.g. `admin`) is a
  validation failure, not a stored field.
* Finding `event_ids` are filtered against the ids actually sent, so the model
  cannot reference rows it never saw.
* Model output is only stored and rendered as text — never executed, never
  interpolated into SQL/shell, never fed into another prompt unframed.
* Rate limiting on `/analyze` bounds cost per user.

Not covered here (deploy-time work):

* Network egress restriction. The worker only needs `ANALYSIS_BASE_URL`; on
  Proxmox, run it in its own LXC/VM or apply an outbound allowlist so a
  hypothetical future code path cannot exfiltrate.
* Secret injection. Prefer a systemd `EnvironmentFile` readable only by the
  service user, or a sidecar that adds the key, over a key in the app directory.
* Sandboxing. `PrivateTmp=yes`, `ProtectSystem=strict`, `NoNewPrivileges=yes`
  and a dedicated unprivileged user are cheap and worth adding to the unit.
* Postgres/`Alembic`. `app/database.py` only auto-adds columns for SQLite; a
  real deployment should carry the same DDL through Alembic.

## Client URL

The backend listens on `0.0.0.0:8001`. Two ways in from the iPhone:

* `https://your-host.tailnet.ts.net` — Tailscale serve proxies
  443 to `127.0.0.1:8001` with a real TLS cert. Works on and off the LAN, no
  ATS exception needed. This is the app's default. Re-create with
  `tailscale serve --bg 8001`; inspect with `tailscale serve status`.
* `http://<mac-lan-ip>:8001` — plain HTTP, LAN only. Requires the iOS
  `NSLocalNetworkUsageDescription` permission to be granted (Settings →
  Privacy & Security → Local Network) and a VPN that is not blocking LAN
  traffic. ProtonVPN's firewall/kill switch has been observed dropping these
  packets with no trace in the server log.

## Running it

```bash
# one-time
python -m venv .venv && .venv/bin/pip install -e ".[dev]"

# inline (default, no LLM)
uvicorn app.main:app --host 0.0.0.0 --port 8000

# worker mode
ANALYSIS_MODE=worker OLLAMA_API_KEY=... uvicorn app.main:app --host 0.0.0.0 --port 8000
```

The queue is in-process, so run exactly **one** app instance per database. If
you ever need several, move the queue to a real broker first.

## Two ways to run one, and the shared pieces

Both paths use the same prompt, the same `AnalysisResult` contract and the same
validator. They differ only in how the answer is delivered:

| Path | Endpoint | Behaviour |
|---|---|---|
| queued | `POST /api/sleep/sessions/{id}/analyze` | 202 + queue; status via `/analysis` |
| synchronous | `POST /api/sleep/sessions/{id}/agent` | runs inline, returns the run; `/agent` returns the latest |

`POST /api/sleep/sessions/{id}/agent/preview` returns the exact envelope a run
would send and stores nothing — it is how the app can show what "off" means.

## Settings, provider keys and the data-sharing policy

`app/routers/settings.py` owns per-user intelligence settings:

* `GET /api/settings` — selected provider, presets, what is stored per provider,
  and the privacy policy.
* `PUT /api/settings/llm` — `api_key` omitted keeps the stored key, `""` deletes
  it, any value replaces it. The key is write-only; the response carries
  `has_key` plus the last four characters, never the key.
* `PUT /api/settings/privacy` — booleans only. Unknown keys are dropped.
* `POST /api/settings/llm/test` — one 16-token probe against the resolved config.

Provider resolution (`app/services/provider_config.py`): the user's saved config
wins, otherwise the environment (`ANALYSIS_*`, falling back to `OLLAMA_API_KEY`).
An incomplete user row falls through to the environment instead of failing.
Keys are encrypted at rest with Fernet keyed from `SECRET_KEY`
(`app/core/keyvault.py`); rotating `SECRET_KEY` invalidates them and the user
re-enters theirs.

`app/services/privacy.py` decides which stored fields may leave the machine.
The filter runs server-side, immediately before the envelope is built, so the
client cannot add fields: "off" means the field does not exist in the payload.
Everything that survives is still sanitized and length-capped — the policy
decides *whether* a transcript is sent, never *what* it contains.

Contract note: `/analysis` returns `findings`, `recommendations` and
`confidence` as **separate keys**. An earlier version nested the whole
`AnalysisResult` under `findings`, so clients decoded a dict where a list was
expected and the failure only appeared in the app.

Audit: every `/agent` call writes one `agent_runs` row holding the payload that
went out, the raw reply, tokens and latency; the validated result is mirrored
into `sleep_analyses` so both paths feed the same card UI.

## Tests

```bash
.venv/bin/python -m pytest -q          # 20 tests
```

The model call is the only network egress and is isolated in
`analysis_worker.request_completion`, which tests monkeypatch. There is no
fixture that reaches the real API; a live smoke check should be run manually
against a scratch database before deploying changes to the prompt or schema.
