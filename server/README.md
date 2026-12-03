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
example file fails fast until replaced.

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
  `SleepSession.motionSamples` (`[{id, timestamp, acc_x, acc_y, acc_z}]`).
  Nullable because most nights have none.

`AudioEvent` → `session_events` mapping (the table keeps plan §3's column names;
the future sync route converts):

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
(`summary`, `quality_score`, `confidence`, `findings` with `label`/`detail`/
`confidence`/`event_ids`/`local_event_ids`, `recommendations`, `model`,
`created_at`, `raw_reply`); `analyses.payload` stores the payload sent to the
provider.

## API

Base path: `/api/v1`. JSON only. Bearer access tokens in
`Authorization: Bearer <jwt>`.

Auth endpoints (all implemented):

| Method | Path | Notes |
|---|---|---|
| POST | `/auth/apple` | Verify Apple token; create only when the email is new. Never links by email alone |
| POST | `/auth/email/register` | Email + strong password, bcrypt cost 12 |
| POST | `/auth/email/login` | Generic invalid-credentials error |
| POST | `/auth/refresh` | Rotating opaque refresh token; replay revokes the family |
| POST | `/auth/logout` | Bearer + refresh token body, 204; deletes just that token |
| POST | `/auth/forgot-password` | Always 202 generic; 15-minute single-use token, older links invalidated |
| POST | `/auth/reset-password` | Consumes token, updates hash and revokes refresh tokens in one transaction |
| GET | `/auth/me` | Bearer; profile without hashes |
| PUT | `/auth/link-apple` | Bearer; rejects an Apple ID owned by another user |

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

### Rate limits

Values from plan §9, implemented with an in-memory fixed-window store:

| Scope | Limit | Window |
|---|---|---|
| `/auth/email/register` | 5 | 1 hour |
| `/auth/email/login`, `/auth/apple` | 10 | 15 min |
| `/auth/forgot-password` | 3 | 1 hour |
| `/auth/reset-password` | 5 | 1 hour |
| `/auth/refresh` | 30 | 15 min |
| Authenticated endpoints | 100 | 1 min |
| `POST /sessions` (phase 4) | 30 | 1 min |
| Clip presign (phase 5) | 20 | 1 min |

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
- **Session/clip/analysis/sync endpoints are not implemented yet** (phases 4–6).
  Their tables, indexes and limiter configs exist.

## Testing

```sh
npm test
```

Vitest covers env validation, password policy and bcrypt, JWT sign/verify,
opaque-token hashing, refresh rotation and replay revocation (fake repository),
Apple claim validation and account linking, rate-limit values/store, and
supertest flows for `/health`, 404, validation errors, auth, logout and
rate-limit headers. No live Postgres is required.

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
