import { Router } from 'express';
import type { Env } from '../config/env.js';
import type { AuthUser } from '../auth/types.js';
import { createAuthMiddleware } from '../auth/middleware.js';
import { AppError, HTTP_STATUS, NotFoundError, UnauthorizedError, isUniqueViolation } from '../lib/errors.js';
import { logger } from '../lib/logger.js';
import { createLimiterFor, userOrIpKey, type RateLimitStore } from '../lib/rate-limit.js';
import { parseBody } from '../lib/validation.js';
import {
  CLIP_CONTENT_TYPE,
  CLIP_GET_EXPIRES_SECONDS,
  CLIP_PUT_EXPIRES_SECONDS,
  type ObjectStorage,
} from '../storage/object-storage.js';
import { clipIdSchema, presignClipBodySchema } from './schema.js';
import type { ClipRecord, ClipRepository } from './repository.js';

export interface ClipsRouterDeps {
  repo: ClipRepository;
  storage: ObjectStorage | null;
  env: Env;
  store: RateLimitStore;
}

function currentUser(user: AuthUser | undefined): AuthUser {
  if (user === undefined) throw new UnauthorizedError();
  return user;
}

function sessionNotFound(): NotFoundError {
  return new NotFoundError('Session or event not found', 'session_not_found');
}

function clipNotFound(): NotFoundError {
  return new NotFoundError('Clip not found', 'clip_not_found');
}

function parseUuid(raw: unknown): string | null {
  const parsed = clipIdSchema.safeParse(raw);
  return parsed.success ? parsed.data : null;
}

function apiClip(clip: ClipRecord) {
  return {
    id: clip.id,
    sessionId: clip.sessionId,
    eventId: clip.eventId,
    storageKey: clip.storageKey,
    fileSize: clip.fileSize,
    duration: clip.duration,
    fileHash: clip.fileHash,
  };
}

function requireStorage(storage: ObjectStorage | null): ObjectStorage {
  if (storage === null) {
    throw new AppError(
      HTTP_STATUS.SERVICE_UNAVAILABLE,
      'storage_not_configured',
      'Clip storage is not configured',
    );
  }
  return storage;
}

export function createClipsRouter(deps: ClipsRouterDeps): Router {
  const router = Router();
  const requireAuth = createAuthMiddleware(deps.env);
  const presignLimiter = createLimiterFor('clipPresign', deps.store, userOrIpKey);
  const generalLimiter = createLimiterFor('authenticatedGeneral', deps.store, userOrIpKey);

  router.post('/sessions/:id/clips/presign', requireAuth, presignLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const sessionId = parseUuid(req.params.id);
    if (sessionId === null) throw sessionNotFound();
    const body = parseBody(presignClipBodySchema, req.body);

    const ownsEvent = await deps.repo.sessionOwnsEvent(sessionId, user.id, body.eventId);
    if (!ownsEvent) throw sessionNotFound();

    const storage = requireStorage(deps.storage);
    const fileHash = body.fileHash.toLowerCase();

    let clip = await deps.repo.findClipByDedup(sessionId, body.eventId, fileHash);
    let duplicate = clip !== null;
    let uploadUrl: string;

    if (clip !== null) {
      uploadUrl = await storage.presignPut(
        clip.storageKey,
        CLIP_CONTENT_TYPE,
        CLIP_PUT_EXPIRES_SECONDS,
      );
    } else {
      const storageKey = `users/${user.id}/sessions/${sessionId}/clips/${body.eventId}-${fileHash}.m4a`;
      // Presign before the insert: a signing failure must not leave a row that
      // points at an object the client could never upload.
      const freshUploadUrl = await storage.presignPut(
        storageKey,
        CLIP_CONTENT_TYPE,
        CLIP_PUT_EXPIRES_SECONDS,
      );
      try {
        clip = await deps.repo.createClip({
          sessionId,
          eventId: body.eventId,
          storageKey,
          fileSize: body.fileSize,
          duration: body.duration ?? null,
          fileHash,
        });
        uploadUrl = freshUploadUrl;
      } catch (error) {
        if (!isUniqueViolation(error)) throw error;
        // A concurrent identical presign won the unique index. Reuse its row.
        const raced = await deps.repo.findClipByDedup(sessionId, body.eventId, fileHash);
        if (raced === null) throw error;
        clip = raced;
        duplicate = true;
        uploadUrl =
          raced.storageKey === storageKey
            ? freshUploadUrl
            : await storage.presignPut(
                raced.storageKey,
                CLIP_CONTENT_TYPE,
                CLIP_PUT_EXPIRES_SECONDS,
              );
      }
    }

    res.status(duplicate ? 200 : 201).json({
      clip: apiClip(clip),
      uploadUrl,
      expiresAt: new Date(Date.now() + CLIP_PUT_EXPIRES_SECONDS * 1000).toISOString(),
      headers: { 'Content-Type': CLIP_CONTENT_TYPE },
    });
  });

  router.get('/clips/:id', requireAuth, generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const id = parseUuid(req.params.id);
    if (id === null) throw clipNotFound();
    const clip = await deps.repo.findClipById(id, user.id);
    if (clip === null) throw clipNotFound();

    const storage = requireStorage(deps.storage);
    const downloadUrl = await storage.presignGet(
      clip.storageKey,
      CLIP_GET_EXPIRES_SECONDS,
    );
    res.status(200).json({
      clip: apiClip(clip),
      downloadUrl,
      expiresAt: new Date(Date.now() + CLIP_GET_EXPIRES_SECONDS * 1000).toISOString(),
    });
  });

  router.delete('/clips/:id', requireAuth, generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const id = parseUuid(req.params.id);
    if (id === null) throw clipNotFound();
    const clip = await deps.repo.findClipById(id, user.id);
    if (clip === null) throw clipNotFound();

    const storage = requireStorage(deps.storage);

    // Row first, object second: a failed object delete then leaves an
    // invisible orphan the bucket lifecycle reclaims, while the reverse
    // order would leave a row whose presigned download 404s.
    const deleted = await deps.repo.deleteClip(clip.id, user.id);
    if (!deleted) throw clipNotFound();

    try {
      await storage.delete(clip.storageKey);
    } catch (error) {
      logger.warn({ err: error, clipId: clip.id }, 'clip row deleted but object removal failed');
    }

    res.status(204).end();
  });

  return router;
}
