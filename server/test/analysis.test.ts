import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp, type AppDeps } from '../src/app.js';
import { signAccessToken } from '../src/auth/tokens.js';
import { UnauthorizedError } from '../src/lib/errors.js';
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

function buildApp(analyses: FakeAnalysisRepository) {
  const deps: Partial<AppDeps> = {
    env,
    authRepository: new FakeAuthRepository(),
    sessionRepository: new FakeSessionRepository(),
    analysisRepository: analyses,
    appleVerifier: fakeAppleVerifier(new UnauthorizedError('unexpected Apple call')),
    mailer: new FakeMailer(),
    databaseCheck: async () => undefined,
  };
  return createApp(deps);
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
