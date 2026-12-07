import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp, type AppDeps } from '../src/app.js';
import { signAccessToken } from '../src/auth/tokens.js';
import { UnauthorizedError } from '../src/lib/errors.js';
import type { ClipRecord, NewClipRecord } from '../src/clips/repository.js';
import {
  FakeAuthRepository,
  FakeClipRepository,
  FakeMailer,
  FakeObjectStorage,
  FakeSessionRepository,
  fakeAppleVerifier,
  testEnv,
} from './fakes.js';

const env = testEnv();
const ownerId = '11111111-1111-4111-8111-111111111111';
const otherId = '22222222-2222-4222-8222-222222222222';

function buildApp(clips: FakeClipRepository, storage: FakeObjectStorage | null) {
  const deps: Partial<AppDeps> = {
    env,
    authRepository: new FakeAuthRepository(),
    sessionRepository: new FakeSessionRepository(),
    clipRepository: clips,
    objectStorage: storage,
    appleVerifier: fakeAppleVerifier(new UnauthorizedError('unexpected Apple call')),
    mailer: new FakeMailer(),
    databaseCheck: async () => undefined,
  };
  return createApp(deps);
}

async function bearer(userId: string): Promise<string> {
  return `Bearer ${await signAccessToken(env, { userId, deviceId: 'iphone-1' })}`;
}

function clipBody(eventId: string, overrides: Record<string, unknown> = {}) {
  return {
    eventId,
    fileSize: 1_000,
    duration: 30,
    fileHash: 'a'.repeat(64),
    ...overrides,
  };
}

function setup() {
  const clips = new FakeClipRepository();
  const storage = new FakeObjectStorage();
  const sessionId = randomUUID();
  const eventId = randomUUID();
  clips.addSession(sessionId, ownerId, [eventId]);
  return { clips, storage, sessionId, eventId };
}

describe('clip auth', () => {
  it('requires a bearer token on presign, download and delete', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const clipId = randomUUID();
    const requests = [
      request(app).post(`/api/v1/sessions/${sessionId}/clips/presign`).send(clipBody(eventId)),
      request(app).get(`/api/v1/clips/${clipId}`),
      request(app).delete(`/api/v1/clips/${clipId}`),
    ];
    for (const response of await Promise.all(requests)) {
      expect(response.status).toBe(401);
      expect(response.body.error.code).toBe('unauthorized');
    }
  });
});

describe('POST /api/v1/sessions/:id/clips/presign', () => {
  it('creates the row and returns a presigned PUT', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const response = await request(buildApp(clips, storage))
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(eventId));

    const expectedKey = `users/${ownerId}/sessions/${sessionId}/clips/${eventId}-${'a'.repeat(64)}.m4a`;
    expect(response.status).toBe(201);
    expect(response.body.clip).toMatchObject({
      sessionId,
      eventId,
      storageKey: expectedKey,
      fileSize: 1_000,
      duration: 30,
      fileHash: 'a'.repeat(64),
    });
    expect(response.body.uploadUrl).toContain(expectedKey);
    expect(response.body.uploadUrl).toContain('put=900');
    expect(response.body.headers).toEqual({ 'Content-Type': 'audio/mp4' });
    expect(Number.isNaN(Date.parse(response.body.expiresAt))).toBe(false);
    expect(clips.clips.size).toBe(1);
  });

  it('deduplicates on session + event + fileHash and returns 200', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const authorization = await bearer(ownerId);
    const url = `/api/v1/sessions/${sessionId}/clips/presign`;

    const first = await request(app).post(url).set('Authorization', authorization).send(clipBody(eventId));
    const second = await request(app).post(url).set('Authorization', authorization).send(clipBody(eventId));

    expect(first.status).toBe(201);
    expect(second.status).toBe(200);
    expect(second.body.clip.id).toBe(first.body.clip.id);
    expect(second.body.clip.storageKey).toBe(first.body.clip.storageKey);
    expect(clips.clips.size).toBe(1);
  });

  it('re-reads the row when createClip loses a unique race', async () => {
    class RaceOnceRepository extends FakeClipRepository {
      private raced = false;

      override async createClip(input: NewClipRecord): Promise<ClipRecord> {
        const clip = await super.createClip(input);
        if (!this.raced) {
          this.raced = true;
          throw Object.assign(new Error('duplicate key value violates unique constraint'), {
            code: '23505',
            constraint: 'session_clips_session_event_hash_uq',
          });
        }
        return clip;
      }
    }
    const clips = new RaceOnceRepository();
    const storage = new FakeObjectStorage();
    const sessionId = randomUUID();
    const eventId = randomUUID();
    clips.addSession(sessionId, ownerId, [eventId]);

    const response = await request(buildApp(clips, storage))
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(eventId));

    expect(response.status).toBe(200);
    expect(clips.clips.size).toBe(1);
    expect(response.body.uploadUrl).toContain(response.body.clip.storageKey);
  });

  it('ends concurrent identical presigns with one row and two URLs', async () => {
    class AtomicRaceRepository extends FakeClipRepository {
      private createCalls = 0;

      override async createClip(input: NewClipRecord): Promise<ClipRecord> {
        const existing = await this.findClipByDedup(
          input.sessionId,
          input.eventId,
          input.fileHash,
        );
        if (existing !== null) return existing;
        const clip = await super.createClip(input);
        this.createCalls += 1;
        if (this.createCalls === 1) {
          throw Object.assign(new Error('duplicate key value violates unique constraint'), {
            code: '23505',
            constraint: 'session_clips_session_event_hash_uq',
          });
        }
        return clip;
      }
    }
    const clips = new AtomicRaceRepository();
    const storage = new FakeObjectStorage();
    const sessionId = randomUUID();
    const eventId = randomUUID();
    clips.addSession(sessionId, ownerId, [eventId]);
    const app = buildApp(clips, storage);
    const authorization = await bearer(ownerId);
    const url = `/api/v1/sessions/${sessionId}/clips/presign`;

    const responses = await Promise.all([
      request(app).post(url).set('Authorization', authorization).send(clipBody(eventId)),
      request(app).post(url).set('Authorization', authorization).send(clipBody(eventId)),
    ]);

    for (const response of responses) {
      expect([200, 201]).toContain(response.status);
    }
    expect(clips.clips.size).toBe(1);
    expect(responses.every((response) => typeof response.body.uploadUrl === 'string')).toBe(true);
  });

  it.each([
    ['size above 512000', { fileSize: 512_001 }],
    ['zero size', { fileSize: 0 }],
    ['bad hash', { fileHash: 'not-a-sha256' }],
    ['duration above 3600', { duration: 3_601 }],
    ['non-uuid event', { eventId: 'nope' }],
  ])('rejects %s with 400', async (_label, override) => {
    const { clips, storage, sessionId, eventId } = setup();
    const response = await request(buildApp(clips, storage))
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(eventId, override));
    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe('validation_error');
    expect(clips.clips.size).toBe(0);
  });

  it('404s for another user’s session or an event outside the session', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const url = `/api/v1/sessions/${sessionId}/clips/presign`;

    const foreign = await request(app)
      .post(url)
      .set('Authorization', await bearer(otherId))
      .send(clipBody(eventId));
    expect(foreign.status).toBe(404);
    expect(foreign.body.error.code).toBe('session_not_found');

    const wrongEvent = await request(app)
      .post(url)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(randomUUID()));
    expect(wrongEvent.status).toBe(404);
  });

  it('returns 503 when storage is not configured', async () => {
    const { clips, sessionId, eventId } = setup();
    const response = await request(buildApp(clips, null))
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(eventId));

    expect(response.status).toBe(503);
    expect(response.body.error.code).toBe('storage_not_configured');
    expect(clips.clips.size).toBe(0);
  });
});

describe('GET /api/v1/clips/:id', () => {
  it('returns a 5-minute presigned download for the owner', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const authorization = await bearer(ownerId);
    const created = await request(app)
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', authorization)
      .send(clipBody(eventId));
    const clipId = created.body.clip.id as string;

    const response = await request(app)
      .get(`/api/v1/clips/${clipId}`)
      .set('Authorization', authorization);
    expect(response.status).toBe(200);
    expect(response.body.clip.id).toBe(clipId);
    expect(response.body.downloadUrl).toContain('get=300');
    expect(Number.isNaN(Date.parse(response.body.expiresAt))).toBe(false);
  });

  it('hides clips from other users and unknown ids', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const created = await request(app)
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(eventId));
    const clipId = created.body.clip.id as string;

    const foreign = await request(app)
      .get(`/api/v1/clips/${clipId}`)
      .set('Authorization', await bearer(otherId));
    expect(foreign.status).toBe(404);
    expect(foreign.body.error.code).toBe('clip_not_found');

    const missing = await request(app)
      .get(`/api/v1/clips/${randomUUID()}`)
      .set('Authorization', await bearer(ownerId));
    expect(missing.status).toBe(404);
  });

  it('returns 503 when storage is not configured', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const created = await request(app)
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(eventId));
    const clipId = created.body.clip.id as string;

    const response = await request(buildApp(clips, null))
      .get(`/api/v1/clips/${clipId}`)
      .set('Authorization', await bearer(ownerId));
    expect(response.status).toBe(503);
  });
});

describe('DELETE /api/v1/clips/:id', () => {
  it('deletes the object and the row for the owner', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const authorization = await bearer(ownerId);
    const created = await request(app)
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', authorization)
      .send(clipBody(eventId));
    const clip = created.body.clip as { id: string; storageKey: string };

    const response = await request(app)
      .delete(`/api/v1/clips/${clip.id}`)
      .set('Authorization', authorization);
    expect(response.status).toBe(204);
    expect(storage.deletedKeys).toEqual([clip.storageKey]);
    expect(clips.clips.size).toBe(0);

    const again = await request(app)
      .delete(`/api/v1/clips/${clip.id}`)
      .set('Authorization', authorization);
    expect(again.status).toBe(404);
  });

  it('returns 404 and leaves the object when the row vanished concurrently', async () => {
    class VanishingRepository extends FakeClipRepository {
      override async deleteClip(): Promise<boolean> {
        return false;
      }
    }
    const clips = new VanishingRepository();
    const storage = new FakeObjectStorage();
    const sessionId = randomUUID();
    const eventId = randomUUID();
    clips.addSession(sessionId, ownerId, [eventId]);
    const app = buildApp(clips, storage);
    const authorization = await bearer(ownerId);
    const created = await request(app)
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', authorization)
      .send(clipBody(eventId));
    const clipId = created.body.clip.id as string;

    const response = await request(app)
      .delete(`/api/v1/clips/${clipId}`)
      .set('Authorization', authorization);
    expect(response.status).toBe(404);
    expect(response.body.error.code).toBe('clip_not_found');
    // Row-first delete: a lost delete race must not touch the object.
    expect(storage.deletedKeys).toHaveLength(0);
  });

  it('does not delete another user’s clip', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const created = await request(app)
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', await bearer(ownerId))
      .send(clipBody(eventId));
    const clipId = created.body.clip.id as string;

    const response = await request(app)
      .delete(`/api/v1/clips/${clipId}`)
      .set('Authorization', await bearer(otherId));
    expect(response.status).toBe(404);
    expect(storage.deletedKeys).toHaveLength(0);
    expect(clips.clips.size).toBe(1);
  });

  it('deletes the row and answers 204 when object deletion fails', async () => {
    const { clips, storage, sessionId, eventId } = setup();
    const app = buildApp(clips, storage);
    const authorization = await bearer(ownerId);
    const created = await request(app)
      .post(`/api/v1/sessions/${sessionId}/clips/presign`)
      .set('Authorization', authorization)
      .send(clipBody(eventId));
    const clipId = created.body.clip.id as string;
    storage.failDelete = true;

    const response = await request(app)
      .delete(`/api/v1/clips/${clipId}`)
      .set('Authorization', authorization);
    // Row-first delete: the client sees the clip gone; the orphan object is
    // logged and left to the bucket lifecycle, never a dangling row.
    expect(response.status).toBe(204);
    expect(clips.clips.size).toBe(0);
  });
});
