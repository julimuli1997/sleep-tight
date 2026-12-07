# Sleep Tight server

TypeScript + Express backend for Sleep Tight. Phase 1 (scaffolding) and Phase 2
(auth) are implemented. Session, clip, analysis and sync routes land in later
phases; the database schema and rate-limit configuration already reserve space
for them.

## Requirements

- Node.js 22+
- PostgreSQL 16 (Docker Compose provides one)
- npm 10+

## Setup

```sh
cd server
npm ci
cp .env.example .env
# Edit .env: at minimum set DATABASE_URL and a JWT_SECRET of 32+ characters.
npm run db:migrate
npm run dev
```

The API listens on `http://localhost:3000`. Every JSON route is under
`/api/v1`; `GET /health` sits at the root.

## Local test setup

```sh
./scripts/dev-backend.sh
```

The script requires `server/.env` and starts Postgres, applies migrations, then
runs the dev server. Set `JWT_SECRET` and `POSTGRES_PASSWORD` once in that file.
Analysis defaults to `ANALYSIS_PROVIDER=stub`: free, deterministic, no network
call and no API key.

For a real OpenAI-compatible provider, edit `server/.env`:

```sh
ANALYSIS_PROVIDER=openai
ANALYSIS_BASE_URL=http://127.0.0.1:11434/v1
ANALYSIS_MODEL=llama3.1
ANALYSIS_API_KEY=        # optional for local Ollama
```

The iOS app's model-provider key is separate: it lives in the app's Keychain,
not in `server/.env`.

| Script | Purpose |
|---|---|
| `npm run dev` | Start with `tsx watch` (reload on change) |
| `npm run build` | Compile `src/` to `dist/` |
| `npm start` | Run the compiled server |
| `npm run typecheck` | `tsc --noEmit`, including tests |
| `npm run lint` | ESLint flat config |
| `npm test` | Vitest; no live Postgres, Apple or S3 needed |
| `npm run db:generate` | Generate SQL from `src/db/schema.ts` (offline) |
| `npm run db:migrate` | Apply `db/migrations/` |
| `npm run db:migrate:prod` | Apply migrations from compiled `dist/` |
| `npm run db:studio` | Open Drizzle Studio |

## Environment

`src/config/env.ts` validates every variable with zod and fails fast with a
field-by-field message. `.env.example` lists all of them.

Required: `DATABASE_URL`, `JWT_SECRET` (32+ chars), `APPLE_BUNDLE_ID`.
`JWT_SECRET` must not be a template placeholder: values containing `dev-only`,
`change-me`, `replace-me` or `secret` are rejected outside `test`, so the
example file fails fast until replaced. `APP_BASE_URL` (the password-reset
link base) may stay blank in development but **must be an explicit `https://`
URL in production**; the development default is refused there.

Optional groups are all-or-nothing:

- S3: `AWS_REGION`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`,
  `AWS_BUCKET_NAME`. Without them, `/health` reports `s3: "not_configured"` and
  still returns 200. `AWS_ENDPOINT_URL_S3` and `AWS_S3_FORCE_PATH_STYLE` support
  R2, Spaces and MinIO.
- SMTP: `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM`,
  `SMTP_SECURE`. Without it, development logs the password-reset link; in
  production the mailer logs that no mail was sent and never logs the token.
- Database TLS: `DATABASE_SSL=true` verifies the server certificate
  (`rejectUnauthorized: true`). If the provider CA is not system-trusted, set
  `DATABASE_SSL_CA` to the PEM contents. There is no "skip verification" switch.

`SENTRY_DSN` is accepted for deployment wiring; the SDK is not installed yet.

Backend analysis (optional): `ANALYSIS_PROVIDER` defaults to `stub`, which is
deterministic and makes **no network calls**. Set `ANALYSIS_PROVIDER=openai` to
use an OpenAI-compatible endpoint: `ANALYSIS_BASE_URL` is then required,
`ANALYSIS_MODEL` selects the model, `ANALYSIS_API_KEY` is optional (local Ollama
needs none), `ANALYSIS_TIMEOUT_MS` defaults to 60000, and
`ANALYSIS_JSON_MODE` defaults to true. Set `ANALYSIS_JSON_MODE=false` for a
server that rejects `response_format: {"type":"json_object"}`.

```sh
# Local Ollama, no key, no cloud cost:
ANALYSIS_PROVIDER=openai
ANALYSIS_BASE_URL=http://127.0.0.1:11434/v1
ANALYSIS_MODEL=llama3.2
```

Provider keys live only in the server environment; the iOS provider key is
never sent to the server and the backend key is never returned to a client.

CORS: `CORS_ORIGINS` is a comma-separated allowlist. An empty value means
permissive in development and **no cross-origin browser access in production**
(the middleware sends no CORS headers); native clients are unaffected. `*` is
an explicit opt-in in any environment.

Blank optional values (`AWS_REGION=`, `SMTP_HOST=`, `DATABASE_SSL_CA=`, …) are
treated as unset, so copying the template does not break validation.

> Apple JWKS verification, S3 health/bucket access and SMTP delivery have **not**
> been exercised against real services in this repo. They need real credentials
> and network access before they can be considered verified.

## Database

Schema: `src/db/schema.ts`. Migrations: `db/migrations/` (generated with
`drizzle-kit generate`, applied with `drizzle-orm`'s migrator).

Tables: `users`, `sessions`, `session_events`, `session_clips`, `analyses`,
`refresh_tokens`, `password_reset_tokens`. UUID primary keys, `ON DELETE
CASCADE` from users to sessions and from sessions to events/clips/analyses.

Indexes match plan §3:

- `sessions(user_id, updated_at DESC)`
- `session_events(session_id, event_index)`
- `session_clips(session_id)`
- `refresh_tokens(user_id, expires_at)`
- `refresh_tokens(token_hash)` — covered by the `UNIQUE` constraint rather than
  a duplicate index.
- `password_reset_tokens(token_hash)` — likewise `UNIQUE`.

`users.email` and `users.apple_id` are unique. Emails are normalized to
lowercase before insert and lookup.

### Additions for the real iOS model

Plan §3 does not mention two fields that the shipped `SleepSession` has:

- `sessions.status TEXT NOT NULL DEFAULT 'completed'` — mirrors
  `SleepSession.status` (`"recording"`, `"completed"`, …).
- `sessions.motion_samples JSONB NULL` — mirrors
  `SleepSession.motionSamples` (`[{id, timestamp, accX, accY, accZ}]`, camelCase
  on the wire). Nullable because most nights have none.

`AudioEvent` → `session_events` mapping (the table keeps plan §3's column names;
the sync router converts):

| iOS `AudioEvent` | `session_events` |
|---|---|
| `id` (UUID) | `id` |
| index after sorting by `occurredAt` | `event_index` (0-based) |
| `occurredAt - SleepSession.startedAt` | `start_offset` (seconds) |
| `start_offset + durationSeconds` | `end_offset` (seconds) |
| `eventType` | `event_type` |
| `transcript` | `transcript` |
| `features` (`AudioFeatures`, snake_case `CodingKeys`) | `acoustic_metrics` JSONB |

`AudioEvent.clipURL` is device-local and is not stored; clip bytes belong in
`session_clips` (`event_id` is the event UUID as text, `storage_key` the S3 key).

`SleepSession.endedAt` is optional on device but `sessions.end_time` is NOT
NULL, so only completed nights can be uploaded; `status` records the client
state. `analyses.result` stores the client's `SessionAnalysis` JSON
(`summary`, `qualityScore`, `confidence`, `findings` with `label`/`detail`/
`confidence`/`eventIDs`/`localEventIDs`, `recommendations`, `model`,
`createdAt`, `rawReply`); `analyses.payload` stores the payload sent to the
provider.

## API

Base path: `/api/v1`. JSON only. Bearer access tokens in
`Authorization: Bearer <jwt>`.

Auth endpoints (all implemented):

| Method | Path | Notes |
|---|---|---|
| POST | `/auth/apple` | `identityToken` + `nonce`; create only when the email is new. Never links by email alone |
| POST | `/auth/email/register` | Email + strong password, bcrypt cost 12 |
| POST | `/auth/email/login` | Generic invalid-credentials error |
| POST | `/auth/refresh` | Rotating opaque refresh token; replay revokes the family |
| POST | `/auth/logout` | Bearer + refresh token body, 204; deletes just that token |
| POST | `/auth/forgot-password` | Always 202 generic; 15-minute single-use token, older links invalidated |
| POST | `/auth/reset-password` | Consumes token, updates hash and revokes refresh tokens in one transaction |
| GET | `/auth/me` | Bearer; profile without hashes |
| DELETE | `/auth/me` | Bearer; deletes the account and cascades user data; 204 |
| PUT | `/auth/link-apple` | Bearer; `identityToken` + `nonce`; rejects an Apple ID owned by another user |

Apple requests carry two fields: `identityToken` and `nonce` (16–200 chars).
The client sets `ASAuthorizationAppleIDRequest.nonce` to the SHA-256 hex of the
raw nonce and sends the raw value. The server recomputes
`sha256(rawNonce)` hex and requires it to equal the identity token's `nonce`
claim; a missing or mismatched claim is `401 invalid_apple_token`.

`DELETE /auth/me` deletes the `users` row. Postgres cascades sessions, events,
clips, analyses, refresh tokens and password-reset tokens. **Apple token
revocation is not implemented server-side**: deleting the account does not
revoke the Apple credential at Apple.

Apple email linking is deliberately not implicit: if `/auth/apple` finds an
email/password account with the same verified email but no Apple ID, it returns
`409` code `link_required` instead of attaching the Apple ID. The client must
sign in with email and password and then call `PUT /auth/link-apple`. Only an
account that already carries the same Apple `sub` signs in through Apple.

Access tokens are HS256 JWTs valid for 15 minutes with `{sub, deviceId, iat,
exp}`. Refresh tokens are 32 random bytes, stored only as SHA-256 hex, valid for
30 days, and rotated on every use. Reuse of a rotated/revoked token revokes every
active refresh token for that user. Logout is different: it deletes the
presented row, so replay is an unknown token and other devices stay signed in.

Error shape:

```json
{ "error": { "code": "validation_error", "message": "Invalid request body",
  "details": { "fields": [{ "field": "email", "message": "..." }] } },
  "requestId": "..." }
```

Stacks, causes and secrets are never serialized. Data routes enforce
`user_id = req.user.id`; auth middleware is mandatory on protected routes.

### Session sync endpoints

All require `Authorization: Bearer <access token>` and are scoped to the caller.
A session owned by someone else returns `404` (`session_not_found`), never a
different error.

| Method | Path | Notes |
|---|---|---|
| GET | `/sessions?since=&limit=&offset=` | `updatedAt DESC`; limit 1–100 (default 50), offset ≥ 0 |
| POST | `/sessions` | Create + events in one transaction; `201` |
| GET | `/sessions/:id` | Full shape with events |
| PUT | `/sessions/:id` | Requires `baseUpdatedAt`; replaces all events |
| DELETE | `/sessions/:id` | Cascades events/clips/analyses; `204` |
| GET | `/sync/status` | `{sessions, clips, analyses, lastSessionUpdatedAt}` counts |

List response:

```json
{ "sessions": [{ "id": "...", "startedAt": "...", "endedAt": "...",
  "status": "completed", "title": null, "localHash": "...", "serverHash": "...",
  "updatedAt": "...", "eventCount": 3 }],
  "total": 10, "limit": 50, "offset": 0 }
```

Create/update request (camelCase on the wire; ISO-8601 with offset):

```json
{ "id": "<uuid>", "startedAt": "...", "endedAt": "...", "status": "completed",
  "title": "...", "localHash": "...",
  "motionSamples": [{ "id": "<uuid>", "timestamp": "...", "accX": 0, "accY": 0, "accZ": 1 }],
  "events": [{ "id": "<uuid>", "occurredAt": "...", "durationSeconds": 30,
    "eventType": "snore", "transcript": "...", "features": { "duration_seconds": 30,
    "sample_rate": 16000, "peak_dbfs": -3.2, "rms_dbfs": -29.9,
    "zcr_per_second": 2187, "spectral_centroid_hz": 1619,
    "band_energy_db": { "low_60_300": -20 } } }] }
```

`features` keeps the device's snake_case `AudioFeatures` keys and is validated
strictly. Event offsets are derived, not accepted: `occurredAt` must fall inside
`[startedAt, endedAt]`, events must be sorted by `occurredAt`, durations are
0–3600 s, ids are unique, and at most 50,000 motion samples are accepted.
`serverHash` is SHA-256 over the normalized session/events/motion. `POST` with an
existing id returns `200` with the stored session when `localHash` matches on
both sides, otherwise `409 session_conflict` with
`details: { serverUpdatedAt, serverHash, server }`. `PUT` compares
`baseUpdatedAt`, replaces events atomically, and preserves the stored `status`
when the body omits it. `GET /sessions/:id` returns:
`{session: {id, startedAt, endedAt, status, title, localHash, serverHash,
createdAt, updatedAt, motionSamples, events: [{id, occurredAt, durationSeconds,
eventType, transcript, features}]}}`.

### Clip endpoints

Bearer-authenticated and scoped through the owning session.

| Method | Path | Notes |
|---|---|---|
| POST | `/sessions/:id/clips/presign` | Create/reuse a clip row, return presigned PUT (15 min) |
| GET | `/clips/:id` | Presigned download (5 min; re-request for a fresh URL) |
| DELETE | `/clips/:id` | Delete row, then S3 object; `204` |

Presign body: `{eventId, fileSize (1..512000), duration? (0..3600),
fileHash (64 hex)}`. The event must belong to the owned session, otherwise
`404 session_not_found`. Without S3 the routes return
`503 storage_not_configured`. Dedup is `(sessionId, eventId, fileHash)`: an
existing row is reused with the same `storageKey` and `200`; a new row is `201`.
Key format:
`users/{userId}/sessions/{sessionId}/clips/{eventId}-{fileHash}.m4a`.
The response contains `clip`, `uploadUrl`, `expiresAt`, and
`headers: {"Content-Type": "audio/mp4"}`. `DELETE` removes the row first and
then the object: if the object delete fails the row is already gone (no
dangling download URLs), the failure is logged, and the orphan object is left
to the bucket lifecycle.

Size and type are validated from the declared values only: the presigned PUT
fixes `Content-Type: audio/mp4`, but the server never inspects the uploaded
bytes. Enforce the real byte limit at the bucket (policy/object metadata) and
set the 90-day clip lifecycle on the bucket; no cron job is needed here.

### Analysis endpoints

The storage endpoints store a result the client computed. `POST
/sessions/:id/analyze` is the optional server-side run; it is disabled from the
client's point of view when the account is not signed in, and defaults to the
free deterministic stub.

| Method | Path | Notes |
|---|---|---|
| POST | `/sessions/:id/analysis` | Replace the session's analysis in one transaction; `201` |
| GET | `/sessions/:id/analysis` | Latest analysis, or `404 analysis_not_found` |
| POST | `/sessions/:id/analyze` | Run the configured backend provider; `201`; no request body |

`POST /sessions/:id/analyze` takes **no body**: the provider payload is built
from the stored session (times, status, event indices, transcripts, acoustic
metrics, motion-sample count), so a client cannot feed arbitrary content to
the provider under the server's API key.

POST `/sessions/:id/analysis` body: `{payload: object, result, modelUsed? (max 200), confidence? (0..1)}`.
`result` is a **closed** camelCase object (extra keys are rejected):
`{summary (max 20k), qualityScore (int 0..10), confidence (0..1),
findings: [{label, detail, confidence, eventIDs: int[], localEventIDs?: uuid[]}],
recommendations: string[], model (max 200), createdAt (ISO-8601),
rawReply (max 4000)}`. Storing a second analysis for the same session updates
the single row in place (`analyses.session_id` is unique).

### Rate limits

Values from plan §9, implemented with an in-memory fixed-window store:

| Scope | Limit | Window |
|---|---|---|
| `/auth/email/register` | 5 | 1 hour |
| `/auth/email/login`, `/auth/apple` | 10 | 15 min |
| `/auth/forgot-password` | 3 | 1 hour |
| `/auth/reset-password` | 5 | 1 hour |
| `/auth/refresh` | 30 | 15 min |
| `/sessions/:id/analyze` | 10 | 1 hour |
| Authenticated endpoints | 100 | 1 min |
| `POST /sessions` | 30 | 1 min |
| Clip presign | 20 | 1 min |

Responses carry `X-RateLimit-Limit`, `X-RateLimit-Remaining`,
`X-RateLimit-Reset`; 429s add `Retry-After`.

## Deviations from the plan

- **`bcryptjs` instead of native `bcrypt`.** Same algorithm and `$2b$` hash
  format, cost factor 12, no native build step in CI or Alpine Docker. Hashing
  and comparison helpers are in `src/auth/password.ts`.
- **`sessions.status` and `sessions.motion_samples`** — see above.
- **Apple login rate limit.** Plan §9 lists no limit for `/auth/apple`. It reuses
  the login limit (10 / 15 min per IP) because it is an unauthenticated
  credential exchange. `/auth/refresh` has its own 30 / 15 min limit.
- **Apple does not auto-link by email.** A verified Apple email matching an
  existing password account returns `409 link_required`; explicit
  `PUT /auth/link-apple` after a password login is required.
- **CORS defaults to deny in production.** With `CORS_ORIGINS` empty, production
  sends no CORS headers; development remains permissive for local tooling.
- **Database TLS is verified.** `DATABASE_SSL_CA` is the only escape hatch for a
  provider CA; certificate verification is never disabled.
- **Redis-ready, not Redis-required.** `RateLimitStore` in
  `src/lib/rate-limit.ts` is the seam; `InMemoryRateLimitStore` is the default.
  A Redis implementation can be injected through `createApp({ rateLimitStore })`
  without changing routes. No Redis dependency is installed.
- **S3 `not_configured` is healthy.** `/health` returns 200 when S3 is absent and
  503 only when a configured bucket is unreachable. Database failure is always
  503.
- **Upload-queue timing is not implemented yet.** Clip presign/download/delete
  and analysis storage/retrieval are implemented; a dedicated sync queue
  endpoint is not. Their tables, indexes and limiter configs exist.

## Testing

```sh
npm test
```

Vitest covers env validation, password policy and bcrypt, JWT sign/verify,
opaque-token hashing, refresh rotation and replay revocation (fake repository),
Apple claim validation and account linking, rate-limit values/store, and
supertest flows for `/health`, 404, validation errors, auth, logout,
session CRUD/sync, clip presign/dedup/delete and analysis storage/retrieval,
plus rate-limit headers. No live Postgres is required.

## Docker

The API image compiles TypeScript, prunes dev dependencies, and runs migrations
before starting:

```sh
cd server
cp .env.example .env
# Required by compose, no fallback: JWT_SECRET (generate, do not keep the
# template value) and POSTGRES_PASSWORD (local database password).
docker compose up --build
```

Compose starts Postgres 16 and the API, overrides `DATABASE_URL` to the `db`
service, and waits for `pg_isready`. Migrations also run automatically in the
container command. To run them manually:

```sh
docker compose run --rm api node dist/db/migrate.js
```
