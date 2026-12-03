import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp, type AppDeps } from '../src/app.js';
import { signAccessToken } from '../src/auth/tokens.js';
import { UnauthorizedError } from '../src/lib/errors.js';
import type { SessionEventRecord, SessionFullRecord } from '../src/sessions/repository.js';
import { createSessionBodySchema } from '../src/sessions/schema.js';
import {
  FakeAuthRepository,
  FakeMailer,
  FakeSessionRepository,
  fakeAppleVerifier,
  testEnv,
} from './fakes.js';

const env = testEnv();
const ownerId = '11111111-1111-4111-8111-111111111111';
const otherId = '22222222-2222-4222-8222-222222222222';

function buildApp(sessions: FakeSessionRepository) {
  const deps: Partial<AppDeps> = {
    env,
    authRepository: new FakeAuthRepository(),
    sessionRepository: sessions,
    appleVerifier: fakeAppleVerifier(new UnauthorizedError('unexpected Apple call')),
    mailer: new FakeMailer(),
    databaseCheck: async () => undefined,
  };
  return createApp(deps);
}

async function bearer(userId: string): Promise<string> {
  return `Bearer ${await signAccessToken(env, { userId, deviceId: 'iphone-1' })}`;
}

function features(): Record<string, unknown> {
  return {
    duration_seconds: 30,
    sample_rate: 16_000,
    peak_dbfs: -3.2,
    rms_dbfs: -29.9,
    zcr_per_second: 2187,
    spectral_centroid_hz: 1619,
    band_energy_db: { low_60_300: -20, speech_300_3400: -30 },
  };
}

const startedAt = '2026-12-02T22:00:00.000Z';
const endedAt = '2026-12-03T06:00:00.000Z';

function sessionBody(overrides: Record<string, unknown> = {}) {
  return {
    id: randomUUID(),
    startedAt,
    endedAt,
    status: 'completed',
    title: 'Night',
    localHash: 'local-hash-1',
    motionSamples: [
      { id: randomUUID(), timestamp: startedAt, accX: 0.1, accY: 0.2, accZ: 0.9 },
    ],
    events: [
      {
        id: randomUUID(),
        occurredAt: '2026-12-02T23:00:00.000Z',
        durationSeconds: 30,
        eventType: 'snore',
        transcript: 'zzz',
        features: features(),
      },
      {
        id: randomUUID(),
        occurredAt: '2026-12-03T05:00:00.000Z',
        durationSeconds: 15,
        eventType: 'speech',
      },
    ],
    ...overrides,
  };
}

function eventRecord(overrides: Partial<SessionEventRecord> = {}): SessionEventRecord {
  return {
    id: randomUUID(),
    eventIndex: 0,
    startOffset: 3600,
    endOffset: 3630,
    eventType: 'snore',
    transcript: null,
    acousticMetrics: null,
    ...overrides,
  };
}

function seedSession(
  repo: FakeSessionRepository,
  overrides: Partial<SessionFullRecord> = {},
): SessionFullRecord {
  const updatedAt = overrides.updatedAt ?? new Date('2026-12-03T07:00:00.000Z');
  return repo.seed({
    id: overrides.id ?? randomUUID(),
    userId: overrides.userId ?? ownerId,
    startTime: overrides.startTime ?? new Date(startedAt),
    endTime: overrides.endTime ?? new Date(endedAt),
    title: overrides.title ?? null,
    status: overrides.status ?? 'completed',
    motionSamples: overrides.motionSamples ?? null,
    localHash: overrides.localHash ?? null,
    serverHash: overrides.serverHash ?? 'a'.repeat(64),
    createdAt: overrides.createdAt ?? updatedAt,
    updatedAt,
    events: overrides.events ?? [],
  });
}

describe('session auth', () => {
  it('rejects every session and sync route without a bearer token', async () => {
    const app = buildApp(new FakeSessionRepository());
    const id = randomUUID();
    const requests: Array<[string, 'get' | 'post' | 'put' | 'delete']> = [
      ['/api/v1/sessions', 'get'],
      ['/api/v1/sessions', 'post'],
      [`/api/v1/sessions/${id}`, 'get'],
      [`/api/v1/sessions/${id}`, 'put'],
      [`/api/v1/sessions/${id}`, 'delete'],
      ['/api/v1/sync/status', 'get'],
    ];
    for (const [path, method] of requests) {
      const response = await request(app)[method](path).send(sessionBody({ id }));
      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe('unauthorized');
    }
  });
});

describe('GET /api/v1/sessions', () => {
  it('lists by updatedAt desc with pagination, since and event counts', async () => {
    const repo = new FakeSessionRepository();
    const oldest = seedSession(repo, {
      updatedAt: new Date('2026-12-01T00:00:00.000Z'),
    });
    const middle = seedSession(repo, {
      updatedAt: new Date('2026-12-01T02:00:00.000Z'),
      events: [eventRecord(), eventRecord({ eventIndex: 1 })],
    });
    const newest = seedSession(repo, {
      updatedAt: new Date('2026-12-01T04:00:00.000Z'),
      events: [eventRecord()],
      motionSamples: [{ id: randomUUID(), timestamp: startedAt, accX: 0, accY: 0, accZ: 1 }],
    });
    seedSession(repo, {
      userId: otherId,
      updatedAt: new Date('2026-12-01T06:00:00.000Z'),
    });

    const app = buildApp(repo);
    const authorization = await bearer(ownerId);

    const firstPage = await request(app)
      .get('/api/v1/sessions?limit=2')
      .set('Authorization', authorization);
    expect(firstPage.status).toBe(200);
    expect(firstPage.headers['x-ratelimit-limit']).toBe('100');
    expect(firstPage.body.total).toBe(3);
    expect(firstPage.body.limit).toBe(2);
    expect(firstPage.body.offset).toBe(0);
    expect(firstPage.body.sessions.map((session: { id: string }) => session.id)).toEqual([
      newest.id,
      middle.id,
    ]);
    expect(firstPage.body.sessions[0].eventCount).toBe(1);
    expect(firstPage.body.sessions[1].eventCount).toBe(2);
    expect(firstPage.body.sessions[0]).not.toHaveProperty('motionSamples');

    const secondPage = await request(app)
      .get('/api/v1/sessions?limit=2&offset=2')
      .set('Authorization', authorization);
    expect(secondPage.body.sessions.map((session: { id: string }) => session.id)).toEqual([
      oldest.id,
    ]);

    const since = await request(app)
      .get('/api/v1/sessions?since=2026-12-01T02:00:00.000Z')
      .set('Authorization', authorization);
    expect(since.status).toBe(200);
    expect(since.body.total).toBe(2);
  });

  it('rejects invalid pagination and since values', async () => {
    const app = buildApp(new FakeSessionRepository());
    const authorization = await bearer(ownerId);
    for (const query of ['limit=0', 'limit=101', 'offset=-1', 'since=nope']) {
      const response = await request(app)
        .get(`/api/v1/sessions?${query}`)
        .set('Authorization', authorization);
      expect(response.status).toBe(400);
      expect(response.body.error.code).toBe('validation_error');
    }
  });
});

describe('POST /api/v1/sessions', () => {
  it('creates a session, maps event offsets and stores the features verbatim', async () => {
    const repo = new FakeSessionRepository();
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);
    const body = sessionBody();

    const response = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', authorization)
      .send(body);

    expect(response.status).toBe(201);
    expect(response.headers['x-ratelimit-limit']).toBe('30');
    expect(response.body.session.id).toBe(body.id);
    expect(response.body.session.status).toBe('completed');
    expect(response.body.session.motionSamples).toHaveLength(1);
    expect(response.body.session.motionSamples[0].accZ).toBe(0.9);
    expect(response.body.session.events).toHaveLength(2);
    expect(response.body.session.events[0].occurredAt).toBe('2026-12-02T23:00:00.000Z');
    expect(response.body.session.events[0].durationSeconds).toBe(30);
    expect(response.body.session.events[0].features).toEqual(features());
    expect(response.body.session.serverHash).toMatch(/^[0-9a-f]{64}$/);

    const stored = await repo.getSession(body.id, ownerId);
    expect(stored?.events[0]).toMatchObject({
      eventIndex: 0,
      startOffset: 3600,
      endOffset: 3630,
      eventType: 'snore',
      transcript: 'zzz',
    });
    expect(stored?.events[1]).toMatchObject({
      eventIndex: 1,
      startOffset: 25_200,
      endOffset: 25_215,
    });
  });

  it('accepts a clip window that runs past endedAt', async () => {
    const repo = new FakeSessionRepository();
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);
    const body = sessionBody({
      events: [
        {
          id: randomUUID(),
          occurredAt: '2026-12-03T05:59:00.000Z',
          durationSeconds: 120,
          eventType: 'last-window',
        },
      ],
    });

    const response = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', authorization)
      .send(body);

    expect(response.status).toBe(201);
    const stored = await repo.getSession(body.id as string, ownerId);
    expect(stored?.events[0]).toMatchObject({
      startOffset: 28_740,
      endOffset: 28_860,
    });
  });

  it('is idempotent when the same localHash is uploaded again', async () => {
    const repo = new FakeSessionRepository();
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);
    const body = sessionBody();

    const first = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', authorization)
      .send(body);
    const second = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', authorization)
      .send(body);

    expect(first.status).toBe(201);
    expect(second.status).toBe(200);
    expect(second.body.session.id).toBe(body.id);
    expect(repo.sessions.size).toBe(1);
  });

  it('rejects the same localHash when the content differs', async () => {
    const repo = new FakeSessionRepository();
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);
    const body = sessionBody();

    const first = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', authorization)
      .send(body);
    expect(first.status).toBe(201);

    const changed = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', authorization)
      .send(sessionBody({ id: body.id, localHash: body.localHash, title: 'Changed' }));

    expect(changed.status).toBe(409);
    expect(changed.body.error.code).toBe('session_conflict');
    expect(repo.sessions.size).toBe(1);
  });

  it('maps an event-id collision during create to 409, not 500', async () => {
    class CollidingRepository extends FakeSessionRepository {
      override async createSession(): Promise<never> {
        throw Object.assign(new Error('duplicate key value violates unique constraint'), {
          code: '23505',
          constraint: 'session_events_pkey',
        });
      }
    }
    const response = await request(buildApp(new CollidingRepository()))
      .post('/api/v1/sessions')
      .set('Authorization', await bearer(ownerId))
      .send(sessionBody());

    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('event_id_conflict');
  });

  it('returns 409 session_conflict with the server summary for different content', async () => {
    const repo = new FakeSessionRepository();
    const existing = seedSession(repo, {
      id: randomUUID(),
      localHash: 'old-local',
      updatedAt: new Date('2026-12-03T08:00:00.000Z'),
    });
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);

    const response = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', authorization)
      .send(sessionBody({ id: existing.id, localHash: 'new-local' }));

    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('session_conflict');
    expect(response.body.error.details.serverUpdatedAt).toBe('2026-12-03T08:00:00.000Z');
    expect(response.body.error.details.serverHash).toBe(existing.serverHash);
    expect(response.body.error.details.server.id).toBe(existing.id);
    expect(response.body.error.details.server.eventCount).toBe(0);
  });

  it('hides a session owned by another user behind a 404', async () => {
    const repo = new FakeSessionRepository();
    const foreign = seedSession(repo, { userId: otherId });
    const app = buildApp(repo);

    const response = await request(app)
      .post('/api/v1/sessions')
      .set('Authorization', await bearer(ownerId))
      .send(sessionBody({ id: foreign.id, localHash: 'different' }));

    expect(response.status).toBe(404);
    expect(response.body.error.code).toBe('session_not_found');
  });
});

describe('session validation', () => {
  it.each([
    ['endedAt before startedAt', { endedAt: '2026-12-02T21:00:00.000Z' }],
    [
      'unsorted events',
      {
        events: [
          {
            id: randomUUID(),
            occurredAt: '2026-12-03T05:00:00.000Z',
            durationSeconds: 30,
            eventType: 'b',
          },
          {
            id: randomUUID(),
            occurredAt: '2026-12-02T23:00:00.000Z',
            durationSeconds: 30,
            eventType: 'a',
          },
        ],
      },
    ],
    [
      'event outside the session',
      {
        events: [
          {
            id: randomUUID(),
            occurredAt: '2026-12-03T23:00:00.000Z',
            durationSeconds: 30,
            eventType: 'a',
          },
        ],
      },
    ],
    [
      'duplicate event ids',
      (() => {
        const id = randomUUID();
        return {
          events: [
            { id, occurredAt: '2026-12-02T23:00:00.000Z', durationSeconds: 30, eventType: 'a' },
            { id, occurredAt: '2026-12-03T01:00:00.000Z', durationSeconds: 30, eventType: 'b' },
          ],
        };
      })(),
    ],
    [
      'duration over one hour',
      {
        events: [
          {
            id: randomUUID(),
            occurredAt: '2026-12-02T23:00:00.000Z',
            durationSeconds: 3601,
            eventType: 'a',
          },
        ],
      },
    ],
    [
      'unknown feature keys',
      {
        events: [
          {
            id: randomUUID(),
            occurredAt: '2026-12-02T23:00:00.000Z',
            durationSeconds: 30,
            eventType: 'a',
            features: { ...features(), extra: 1 },
          },
        ],
      },
    ],
    ['localHash too long', { localHash: 'x'.repeat(129) }],
    ['empty localHash', { localHash: '' }],
  ])('rejects %s', async (_label, override) => {
    const repo = new FakeSessionRepository();
    const response = await request(createApp({ env, sessionRepository: repo }))
      .post('/api/v1/sessions')
      .set('Authorization', await bearer(ownerId))
      .send(sessionBody(override as Record<string, unknown>));

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe('validation_error');
    expect(repo.sessions.size).toBe(0);
  });

  it('rejects more than 50,000 motion samples', () => {
    // The 1 MB body limit already blocks this over HTTP; assert the schema cap.
    const samples = Array.from({ length: 50_001 }, () => ({
      id: randomUUID(),
      timestamp: startedAt,
      accX: 0,
      accY: 0,
      accZ: 1,
    }));
    const result = createSessionBodySchema.safeParse(sessionBody({ motionSamples: samples }));
    expect(result.success).toBe(false);
  });
});

describe('GET /api/v1/sessions/:id', () => {
  it('returns the full shape for the owner and 404 for everyone else', async () => {
    const repo = new FakeSessionRepository();
    const session = seedSession(repo, {
      events: [eventRecord({ transcript: 'hello', acousticMetrics: features() as never })],
    });
    const app = buildApp(repo);

    const own = await request(app)
      .get(`/api/v1/sessions/${session.id}`)
      .set('Authorization', await bearer(ownerId));
    expect(own.status).toBe(200);
    expect(own.body.session.id).toBe(session.id);
    expect(own.body.session.events[0].transcript).toBe('hello');
    expect(own.body.session.events[0].features).toEqual(features());

    const foreign = await request(app)
      .get(`/api/v1/sessions/${session.id}`)
      .set('Authorization', await bearer(otherId));
    expect(foreign.status).toBe(404);
    expect(foreign.body.error.code).toBe('session_not_found');

    const malformed = await request(app)
      .get('/api/v1/sessions/not-a-uuid')
      .set('Authorization', await bearer(ownerId));
    expect(malformed.status).toBe(404);
  });
});

describe('PUT /api/v1/sessions/:id', () => {
  it('replaces events and preserves the stored status when omitted', async () => {
    const repo = new FakeSessionRepository();
    const baseUpdatedAt = new Date('2026-12-03T08:00:00.000Z');
    const session = seedSession(repo, { status: 'recording', updatedAt: baseUpdatedAt });
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);
    const replacementId = randomUUID();
    const body = sessionBody({
      id: session.id,
      status: undefined,
      localHash: 'updated-local',
      events: [
        {
          id: replacementId,
          occurredAt: '2026-12-03T01:00:00.000Z',
          durationSeconds: 20,
          eventType: 'cough',
        },
      ],
      baseUpdatedAt: baseUpdatedAt.toISOString(),
    });

    const response = await request(app)
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', authorization)
      .send(body);

    expect(response.status).toBe(200);
    expect(response.body.session.events).toHaveLength(1);
    expect(response.body.session.events[0].id).toBe(replacementId);
    expect(response.body.session.status).toBe('recording');
    expect(response.body.session.localHash).toBe('updated-local');
    expect(new Date(response.body.session.updatedAt).getTime()).toBeGreaterThan(
      baseUpdatedAt.getTime(),
    );

    const stored = await repo.getSession(session.id, ownerId);
    expect(stored?.events.map((event) => event.id)).toEqual([replacementId]);
  });

  it('rejects a stale baseUpdatedAt with 409', async () => {
    const repo = new FakeSessionRepository();
    const session = seedSession(repo, { updatedAt: new Date('2026-12-03T08:00:00.000Z') });
    const response = await request(createApp({ env, sessionRepository: repo }))
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', await bearer(ownerId))
      .send(sessionBody({ id: session.id, baseUpdatedAt: '2026-12-03T07:00:00.000Z' }));

    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('session_conflict');
    expect(response.body.error.details.serverUpdatedAt).toBe('2026-12-03T08:00:00.000Z');
  });

  it('rejects a second PUT that reuses the same baseUpdatedAt', async () => {
    const repo = new FakeSessionRepository();
    const base = new Date('2026-12-03T08:00:00.000Z');
    const session = seedSession(repo, { updatedAt: base });
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);
    const body = sessionBody({ id: session.id, baseUpdatedAt: base.toISOString() });

    const first = await request(app)
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', authorization)
      .send(body);
    expect(first.status).toBe(200);

    const advanced = repo.sessions.get(session.id)?.updatedAt;
    expect(advanced).toBeDefined();
    expect((advanced as Date).getTime()).toBeGreaterThan(base.getTime());

    const second = await request(app)
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', authorization)
      .send(body);
    expect(second.status).toBe(409);
    expect(second.body.error.code).toBe('session_conflict');
  });

  it('requires baseUpdatedAt and a matching body id', async () => {
    const repo = new FakeSessionRepository();
    const session = seedSession(repo);
    const app = createApp({ env, sessionRepository: repo });
    const authorization = await bearer(ownerId);

    const missingBase = await request(app)
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', authorization)
      .send(sessionBody({ id: session.id }));
    expect(missingBase.status).toBe(400);

    const mismatched = await request(app)
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', authorization)
      .send(sessionBody({ id: randomUUID(), baseUpdatedAt: session.updatedAt.toISOString() }));
    expect(mismatched.status).toBe(400);
  });

  it('maps an event-id collision during update to 409, not 500', async () => {
    class CollidingRepository extends FakeSessionRepository {
      override async updateSession(): Promise<never> {
        throw Object.assign(new Error('duplicate key value violates unique constraint'), {
          code: '23505',
          constraint: 'session_events_pkey',
        });
      }
    }
    const repo = new CollidingRepository();
    const session = seedSession(repo);
    const response = await request(createApp({ env, sessionRepository: repo }))
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', await bearer(ownerId))
      .send(sessionBody({ id: session.id, baseUpdatedAt: session.updatedAt.toISOString() }));

    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('event_id_conflict');
  });

  it('returns 404 for a session owned by another user', async () => {
    const repo = new FakeSessionRepository();
    const session = seedSession(repo, { userId: otherId });
    const response = await request(createApp({ env, sessionRepository: repo }))
      .put(`/api/v1/sessions/${session.id}`)
      .set('Authorization', await bearer(ownerId))
      .send(sessionBody({ id: session.id, baseUpdatedAt: session.updatedAt.toISOString() }));

    expect(response.status).toBe(404);
  });
});

describe('DELETE /api/v1/sessions/:id', () => {
  it('deletes an owned session and 404s afterwards', async () => {
    const repo = new FakeSessionRepository();
    const session = seedSession(repo);
    const app = buildApp(repo);
    const authorization = await bearer(ownerId);

    const deleted = await request(app)
      .delete(`/api/v1/sessions/${session.id}`)
      .set('Authorization', authorization);
    expect(deleted.status).toBe(204);
    expect(repo.sessions.size).toBe(0);

    const again = await request(app)
      .delete(`/api/v1/sessions/${session.id}`)
      .set('Authorization', authorization);
    expect(again.status).toBe(404);
  });

  it('does not delete another user’s session', async () => {
    const repo = new FakeSessionRepository();
    const session = seedSession(repo, { userId: otherId });
    const response = await request(createApp({ env, sessionRepository: repo }))
      .delete(`/api/v1/sessions/${session.id}`)
      .set('Authorization', await bearer(ownerId));

    expect(response.status).toBe(404);
    expect(repo.sessions.size).toBe(1);
  });
});

describe('GET /api/v1/sync/status', () => {
  it('returns counts and the latest updatedAt for the current user only', async () => {
    const repo = new FakeSessionRepository();
    seedSession(repo, { updatedAt: new Date('2026-12-01T00:00:00.000Z') });
    seedSession(repo, { updatedAt: new Date('2026-12-03T00:00:00.000Z') });
    seedSession(repo, { userId: otherId, updatedAt: new Date('2026-12-04T00:00:00.000Z') });
    repo.setSyncExtras(ownerId, { clips: 3, analyses: 2 });

    const response = await request(createApp({ env, sessionRepository: repo }))
      .get('/api/v1/sync/status')
      .set('Authorization', await bearer(ownerId));

    expect(response.status).toBe(200);
    expect(response.body).toEqual({
      sessions: 2,
      clips: 3,
      analyses: 2,
      lastSessionUpdatedAt: '2026-12-03T00:00:00.000Z',
    });
  });
});
