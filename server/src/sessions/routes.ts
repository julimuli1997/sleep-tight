import { Router } from 'express';
import type { Env } from '../config/env.js';
import type { AuthUser } from '../auth/types.js';
import { createAuthMiddleware } from '../auth/middleware.js';
import { AppError, HTTP_STATUS, NotFoundError, UnauthorizedError, isUniqueViolation, uniqueViolationConstraint } from '../lib/errors.js';
import { createLimiterFor, userOrIpKey, type RateLimitStore } from '../lib/rate-limit.js';
import { parseBody } from '../lib/validation.js';
import {
  createSessionBodySchema,
  listSessionsQuerySchema,
  sessionIdSchema,
  updateSessionBodySchema,
} from './schema.js';
import {
  toApiFull,
  toApiSummary,
  toApiSummaryFromFull,
  toWriteInput,
} from './mapper.js';
import type { SessionFullRecord, SessionRepository } from './repository.js';

export interface SessionsRouterDeps {
  repo: SessionRepository;
  env: Env;
  store: RateLimitStore;
}

function currentUser(user: AuthUser | undefined): AuthUser {
  if (user === undefined) throw new UnauthorizedError();
  return user;
}

function sessionNotFound(): NotFoundError {
  return new NotFoundError('Session not found', 'session_not_found');
}

function conflict(existing: SessionFullRecord, message: string): AppError {
  return new AppError(HTTP_STATUS.CONFLICT, 'session_conflict', message, {
    details: {
      serverUpdatedAt: existing.updatedAt.toISOString(),
      serverHash: existing.serverHash,
      server: toApiSummaryFromFull(existing),
    },
  });
}

function eventIdConflict(): AppError {
  return new AppError(
    HTTP_STATUS.CONFLICT,
    'event_id_conflict',
    'An event id is already used by another session',
  );
}

function parseSessionId(raw: unknown): string {
  const parsed = sessionIdSchema.safeParse(raw);
  if (!parsed.success) throw sessionNotFound();
  return parsed.data;
}

export function createSessionsRouter(deps: SessionsRouterDeps): Router {
  const router = Router();
  const requireAuth = createAuthMiddleware(deps.env);
  const generalLimiter = createLimiterFor('authenticatedGeneral', deps.store, userOrIpKey);
  const uploadLimiter = createLimiterFor('sessionUpload', deps.store, userOrIpKey);

  router.use(requireAuth);

  router.get('/', generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const query = parseBody(listSessionsQuerySchema, req.query);
    const result = await deps.repo.listSessions(user.id, {
      limit: query.limit,
      offset: query.offset,
      ...(query.since !== undefined ? { since: new Date(query.since) } : {}),
    });
    res.status(200).json({
      sessions: result.sessions.map(toApiSummary),
      total: result.total,
      limit: query.limit,
      offset: query.offset,
    });
  });

  router.post('/', uploadLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const body = parseBody(createSessionBodySchema, req.body);
    const write = toWriteInput(body, user.id);

    const existing = await deps.repo.findSessionById(body.id);
    if (existing !== null && existing.userId !== user.id) throw sessionNotFound();

    if (existing !== null) {
      const sameLocalHash =
        body.localHash !== undefined &&
        existing.localHash !== null &&
        body.localHash === existing.localHash;
      const sameContent = write.serverHash === existing.serverHash;
      if (sameLocalHash && sameContent) {
        res.status(200).json({ session: toApiFull(existing) });
        return;
      }
      throw conflict(existing, 'A session with this id already exists with different content');
    }

    try {
      const created = await deps.repo.createSession(write);
      res.status(201).json({ session: toApiFull(created) });
    } catch (error) {
      if (!isUniqueViolation(error)) throw error;
      if (uniqueViolationConstraint(error)?.includes('session_events') === true) {
        throw eventIdConflict();
      }
      const raced = await deps.repo.findSessionById(body.id);
      if (raced !== null && raced.userId === user.id) {
        throw conflict(raced, 'A session with this id already exists with different content');
      }
      throw sessionNotFound();
    }
  });

  router.get('/:id', generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const id = parseSessionId(req.params.id);
    const session = await deps.repo.getSession(id, user.id);
    if (session === null) throw sessionNotFound();
    res.status(200).json({ session: toApiFull(session) });
  });

  router.put('/:id', generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const id = parseSessionId(req.params.id);
    const body = parseBody(updateSessionBodySchema, req.body);
    if (body.id !== id) {
      throw new AppError(HTTP_STATUS.BAD_REQUEST, 'validation_error', 'Body id must match the path id', {
        details: { fields: [{ field: 'id', message: 'Body id must match the path id' }] },
      });
    }

    const existing = await deps.repo.findSessionById(id);
    if (existing === null || existing.userId !== user.id) throw sessionNotFound();

    if (Date.parse(body.baseUpdatedAt) !== existing.updatedAt.getTime()) {
      throw conflict(existing, 'Session was modified on the server');
    }

    const write = toWriteInput(body, user.id, existing.status);
    let updated: SessionFullRecord | null;
    try {
      updated = await deps.repo.updateSession({
        ...write,
        baseUpdatedAt: existing.updatedAt,
      });
    } catch (error) {
      if (isUniqueViolation(error) && uniqueViolationConstraint(error)?.includes('session_events') === true) {
        throw eventIdConflict();
      }
      throw error;
    }

    if (updated === null) {
      const current = await deps.repo.findSessionById(id);
      if (current === null || current.userId !== user.id) throw sessionNotFound();
      throw conflict(current, 'Session was modified on the server');
    }

    res.status(200).json({ session: toApiFull(updated) });
  });

  router.delete('/:id', generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const id = parseSessionId(req.params.id);
    const deleted = await deps.repo.deleteSession(id, user.id);
    if (!deleted) throw sessionNotFound();
    res.status(204).end();
  });

  return router;
}

/** GET /api/v1/sync/status — counts only. */
export function createSyncRouter(deps: SessionsRouterDeps): Router {
  const router = Router();
  const requireAuth = createAuthMiddleware(deps.env);
  const generalLimiter = createLimiterFor('authenticatedGeneral', deps.store, userOrIpKey);

  router.use(requireAuth);

  router.get('/status', generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const status = await deps.repo.getSyncStatus(user.id);
    res.status(200).json({
      sessions: status.sessions,
      clips: status.clips,
      analyses: status.analyses,
      lastSessionUpdatedAt:
        status.lastSessionUpdatedAt === null ? null : status.lastSessionUpdatedAt.toISOString(),
    });
  });

  return router;
}
