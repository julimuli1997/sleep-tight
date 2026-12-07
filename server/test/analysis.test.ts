import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp, type AppDeps } from '../src/app.js';
import { signAccessToken } from '../src/auth/tokens.js';
import type { AnalysisProvider } from '../src/analysis/provider.js';
import { AppError, UnauthorizedError } from '../src/lib/errors.js';
import type { SessionFullRecord } from '../src/sessions/repository.js';
import {
  FakeAnalysisRepository,
  FakeAuthRepository,
  FakeMailer,
  FakeSessionRepository,
  fakeAppleVerifier,
  testEnv,
} from './fakes.js';

const env = testEnv();
const ownerId = '11111111-1111-4111-8111-111111111111';
const otherId = '22222222-2222-4222-8222-222222222222';

function buildApp(
  analyses: FakeAnalysisRepository,
  sessions: FakeSessionRepository = new FakeSessionRepository(),
  provider?: AnalysisProvider,
) {
  const deps: Partial<AppDeps> = {
    env,
    authRepository: new FakeAuthRepository(),
    sessionRepository: sessions,
    analysisRepository: analyses,
    ...(provider !== undefined ? { analysisProvider: provider } : {}),
    appleVerifier: fakeAppleVerifier(new UnauthorizedError('unexpected Apple call')),
    mailer: new FakeMailer(),
    databaseCheck: async () => undefined,
  };
  return createApp(deps);
}

function seedOwnedSession(
  sessions: FakeSessionRepository,
  userId: string,
): string {
  const id = randomUUID();
  const now = new Date('2026-12-03T08:00:00.000Z');
  const record: SessionFullRecord = {
    id,
    userId,
    startTime: new Date('2026-12-02T22:00:00.000Z'),
    endTime: new Date('2026-12-03T06:00:00.000Z'),
    title: null,
    status: 'completed',
    motionSamples: null,
    localHash: null,
    serverHash: null,
    createdAt: now,
    updatedAt: now,
    events: [],
  };
  sessions.seed(record);
  return id;
}

async function bearer(userId: string): Promise<string> {
  return `Bearer ${await signAccessToken(env, { userId, deviceId: 'iphone-1' })}`;
}

function result(overrides: Record<string, unknown> = {}) {
  return {
    summary: 'A quiet night with one snore.',
    qualityScore: 7,
    confidence: 0.82,
    findings: [
      {
        label: 'snoring',
        detail: 'Two episodes in the first hour.',
        confidence: 0.9,
        eventIDs: [1],
        localEventIDs: [randomUUID()],
      },
    ],
    recommendations: ['Sleep on your side'],
    model: 'test-model',
    createdAt: '2026-12-03T08:00:00.000Z',
    rawReply: '{"summary":"..."}',
    ...overrides,
  };
}

function analysisBody(overrides: Record<string, unknown> = {}) {
  return {
    payload: { system: 'sleep-tight', user: '{"events":[]}' },
    result: result(),
    modelUsed: 'test-model',
    confidence: 0.82,
    ...overrides,
  };
}

function setup(userId = ownerId) {
  const analyses = new FakeAnalysisRepository();
  const sessionId = randomUUID();
  analyses.addSession(sessionId, userId);
  return { analyses, sessionId };
}

describe('analysis auth', () => {
  it('requires a bearer token for store and retrieve', async () => {
    const { analyses, sessionId } = setup();
    const app = buildApp(analyses);
    const path = `/api/v1/sessions/${sessionId}/analysis`;

    const stored = await request(app).post(path).send(analysisBody());
    const retrieved = await request(app).get(path);
    expect(stored.status).toBe(401);
    expect(retrieved.status).toBe(401);
    expect(stored.body.error.code).toBe('unauthorized');
  });
});

describe('POST /api/v1/sessions/:id/analysis', () => {
  it('stores a validated result', async () => {
    const { analyses, sessionId } = setup();
    const body = analysisBody();
    const response = await request(buildApp(analyses))
      .post(`/api/v1/sessions/${sessionId}/analysis`)
      .set('Authorization', await bearer(ownerId))
      .send(body);

    expect(response.status).toBe(201);
    expect(response.body.analysis).toMatchObject({
      sessionId,
      modelUsed: 'test-model',
      confidence: 0.82,
    });
    expect(response.body.analysis.id).toBeTruthy();
    expect(response.body.analysis.payload).toEqual(body.payload);
    expect(response.body.analysis.result).toEqual(body.result);
    expect(Number.isNaN(Date.parse(response.body.analysis.createdAt))).toBe(false);
    expect(analyses.analyses.size).toBe(1);
  });

  it('rejects extra keys in the closed result schema', async () => {
    const { analyses, sessionId } = setup();
    const response = await request(buildApp(analyses))
      .post(`/api/v1/sessions/${sessionId}/analysis`)
      .set('Authorization', await bearer(ownerId))
      .send(analysisBody({ result: result({ extra: true }) }));

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe('validation_error');
    expect(analyses.analyses.size).toBe(0);
  });

  it('rejects the wrong eventIDs type and out-of-range scores', async () => {
    const { analyses, sessionId } = setup();
    const app = buildApp(analyses);
    const authorization = await bearer(ownerId);
    const path = `/api/v1/sessions/${sessionId}/analysis`;

    const wrongEvents = await request(app)
      .post(path)
      .set('Authorization', authorization)
      .send(analysisBody({ result: result({ findings: [{ ...result().findings[0], eventIDs: ['1'] }] }) }));
    expect(wrongEvents.status).toBe(400);

    const badScore = await request(app)
      .post(path)
      .set('Authorization', authorization)
      .send(analysisBody({ result: result({ qualityScore: 11 }) }));
    expect(badScore.status).toBe(400);

    const badDate = await request(app)
      .post(path)
      .set('Authorization', authorization)
      .send(analysisBody({ result: result({ createdAt: 'yesterday' }) }));
    expect(badDate.status).toBe(400);
  });

  it('replaces the previous analysis for the session', async () => {
    const { analyses, sessionId } = setup();
    const app = buildApp(analyses);
    const authorization = await bearer(ownerId);
    const path = `/api/v1/sessions/${sessionId}/analysis`;

    const first = await request(app)
      .post(path)
      .set('Authorization', authorization)
      .send(analysisBody());
    expect(first.status).toBe(201);

    const second = await request(app)
      .post(path)
      .set('Authorization', authorization)
      .send(analysisBody({ result: result({ summary: 'Replacement summary' }) }));
    expect(second.status).toBe(201);

    expect(analyses.analyses.size).toBe(1);
    expect(analyses.analyses.get(sessionId)?.result.summary).toBe('Replacement summary');
    expect(second.body.analysis.id).toBe(first.body.analysis.id);
    expect(new Date(second.body.analysis.createdAt).getTime()).toBeGreaterThan(
      new Date(first.body.analysis.createdAt).getTime(),
    );
  });

  it('404s for another user’s session', async () => {
    const { analyses, sessionId } = setup(otherId);
    const response = await request(buildApp(analyses))
      .post(`/api/v1/sessions/${sessionId}/analysis`)
      .set('Authorization', await bearer(ownerId))
      .send(analysisBody());

    expect(response.status).toBe(404);
    expect(response.body.error.code).toBe('session_not_found');
  });
});

describe('GET /api/v1/sessions/:id/analysis', () => {
  it('returns the latest analysis', async () => {
    const { analyses, sessionId } = setup();
    const app = buildApp(analyses);
    const authorization = await bearer(ownerId);
    const path = `/api/v1/sessions/${sessionId}/analysis`;

    await request(app).post(path).set('Authorization', authorization).send(analysisBody());
    await request(app)
      .post(path)
      .set('Authorization', authorization)
      .send(analysisBody({ result: result({ summary: 'Latest' }) }));

    const response = await request(app).get(path).set('Authorization', authorization);
    expect(response.status).toBe(200);
    expect(response.body.analysis.result.summary).toBe('Latest');
  });

  it('404s when there is no analysis', async () => {
    const { analyses, sessionId } = setup();
    const response = await request(buildApp(analyses))
      .get(`/api/v1/sessions/${sessionId}/analysis`)
      .set('Authorization', await bearer(ownerId));
    expect(response.status).toBe(404);
    expect(response.body.error.code).toBe('analysis_not_found');
  });

  it('404s for another user’s session', async () => {
    const { analyses, sessionId } = setup();
    const app = buildApp(analyses);
    await request(app)
      .post(`/api/v1/sessions/${sessionId}/analysis`)
      .set('Authorization', await bearer(ownerId))
      .send(analysisBody());

    const response = await request(app)
      .get(`/api/v1/sessions/${sessionId}/analysis`)
      .set('Authorization', await bearer(otherId));
    expect(response.status).toBe(404);
    expect(response.body.error.code).toBe('analysis_not_found');
  });
});

describe('POST /api/v1/sessions/:id/analyze', () => {
  it('runs the default stub provider and stores one analysis', async () => {
    const analyses = new FakeAnalysisRepository();
    const sessions = new FakeSessionRepository();
    const sessionId = seedOwnedSession(sessions, ownerId);
    analyses.addSession(sessionId, ownerId);
    const app = buildApp(analyses, sessions);

    const response = await request(app)
      .post(`/api/v1/sessions/${sessionId}/analyze`)
      .set('Authorization', await bearer(ownerId));

    expect(response.status).toBe(201);
    expect(response.headers['x-ratelimit-limit']).toBe('10');
    expect(response.body.analysis.result).toMatchObject({
      qualityScore: 6,
      confidence: 0.4,
      model: 'stub-sleep-v1',
      findings: [{ label: 'stub', eventIDs: [] }],
    });
    expect(response.body.analysis.result.summary).toMatch(/stub/i);
    // The payload is built from the stored session, never from the request.
    expect(response.body.analysis.payload).toEqual({
      sessionId,
      startedAt: '2026-12-02T22:00:00.000Z',
      endedAt: '2026-12-03T06:00:00.000Z',
      status: 'completed',
      motionSampleCount: 0,
      events: [],
    });
    expect(analyses.analyses.size).toBe(1);
  });

  it('ignores a client-supplied payload and sends only server-built data', async () => {
    const analyses = new FakeAnalysisRepository();
    const sessions = new FakeSessionRepository();
    const sessionId = seedOwnedSession(sessions, ownerId);
    analyses.addSession(sessionId, ownerId);
    const seen: Array<Record<string, unknown>> = [];
    const spy: AnalysisProvider = {
      async analyze(input) {
        seen.push(input.payload);
        return {
          summary: 'ok',
          qualityScore: 5,
          confidence: 0.5,
          findings: [],
          recommendations: [],
          model: 'spy',
          createdAt: new Date().toISOString(),
          rawReply: '',
        };
      },
    };
    const app = buildApp(analyses, sessions, spy);

    const response = await request(app)
      .post(`/api/v1/sessions/${sessionId}/analyze`)
      .set('Authorization', await bearer(ownerId))
      .send({ payload: { evil: 'ignore me', events: [{ index: 999 }] } });

    expect(response.status).toBe(201);
    expect(seen).toHaveLength(1);
    expect(seen[0]).not.toHaveProperty('evil');
    expect(JSON.stringify(seen[0])).not.toContain('ignore me');
  });

  it('404s for a session owned by another user', async () => {
    const analyses = new FakeAnalysisRepository();
    const sessions = new FakeSessionRepository();
    const sessionId = seedOwnedSession(sessions, otherId);
    analyses.addSession(sessionId, otherId);
    const app = buildApp(analyses, sessions);

    const response = await request(app)
      .post(`/api/v1/sessions/${sessionId}/analyze`)
      .set('Authorization', await bearer(ownerId));

    expect(response.status).toBe(404);
    expect(response.body.error.code).toBe('session_not_found');
  });

  it('maps provider failures to 502 without leaking provider details', async () => {
    const analyses = new FakeAnalysisRepository();
    const sessions = new FakeSessionRepository();
    const sessionId = seedOwnedSession(sessions, ownerId);
    analyses.addSession(sessionId, ownerId);
    const failing: AnalysisProvider = {
      async analyze() {
        throw new AppError(502, 'analysis_provider_error', 'The analysis provider could not produce a valid result.');
      },
    };
    const app = buildApp(analyses, sessions, failing);

    const response = await request(app)
      .post(`/api/v1/sessions/${sessionId}/analyze`)
      .set('Authorization', await bearer(ownerId));

    expect(response.status).toBe(502);
    expect(response.body.error.code).toBe('analysis_provider_error');
    expect(analyses.analyses.size).toBe(0);
  });

  it('limits analysis runs to 10 per hour', async () => {
    const analyses = new FakeAnalysisRepository();
    const sessions = new FakeSessionRepository();
    const sessionId = seedOwnedSession(sessions, ownerId);
    analyses.addSession(sessionId, ownerId);
    const app = buildApp(analyses, sessions);
    const authorization = await bearer(ownerId);

    for (let attempt = 0; attempt < 10; attempt += 1) {
      const response = await request(app)
        .post(`/api/v1/sessions/${sessionId}/analyze`)
        .set('Authorization', authorization);
      expect(response.status).toBe(201);
    }

    const limited = await request(app)
      .post(`/api/v1/sessions/${sessionId}/analyze`)
      .set('Authorization', authorization);
    expect(limited.status).toBe(429);
    expect(limited.headers['x-ratelimit-limit']).toBe('10');
    expect(limited.body.error.code).toBe('rate_limited');
  });
});
