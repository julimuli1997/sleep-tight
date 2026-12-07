import { Router } from 'express';
import type { Env } from '../config/env.js';
import type { AuthUser } from '../auth/types.js';
import { createAuthMiddleware } from '../auth/middleware.js';
import { NotFoundError, UnauthorizedError } from '../lib/errors.js';
import { createLimiterFor, userOrIpKey, type RateLimitStore } from '../lib/rate-limit.js';
import { parseBody } from '../lib/validation.js';
import type { SessionFullRecord, SessionRepository } from '../sessions/repository.js';
import type { AnalysisProvider } from './provider.js';
import { analysisSessionIdSchema, storeAnalysisBodySchema } from './schema.js';
import type { AnalysisRecord, AnalysisRepository } from './repository.js';

export interface AnalysisRouterDeps {
  repo: AnalysisRepository;
  sessionRepository: SessionRepository;
  provider: AnalysisProvider;
  env: Env;
  store: RateLimitStore;
}

function currentUser(user: AuthUser | undefined): AuthUser {
  if (user === undefined) throw new UnauthorizedError();
  return user;
}

function parseSessionId(raw: unknown): string {
  const parsed = analysisSessionIdSchema.safeParse(raw);
  if (!parsed.success) {
    throw new NotFoundError('Session not found', 'session_not_found');
  }
  return parsed.data;
}

/**
 * The provider payload is built from the stored session, never from the
 * request: a client must not be able to feed arbitrary content to the
 * provider under the server's API key. Motion samples stay out (up to 50k
 * rows: cost without signal for a text model); their count is included.
 */
function providerPayload(session: SessionFullRecord): Record<string, unknown> {
  return {
    sessionId: session.id,
    startedAt: session.startTime.toISOString(),
    endedAt: session.endTime.toISOString(),
    status: session.status,
    ...(session.title !== null ? { title: session.title } : {}),
    motionSampleCount: session.motionSamples?.length ?? 0,
    events: session.events.map((event) => ({
      index: event.eventIndex,
      startOffset: event.startOffset,
      endOffset: event.endOffset,
      eventType: event.eventType,
      ...(event.transcript !== null ? { transcript: event.transcript } : {}),
      ...(event.acousticMetrics !== null ? { acousticMetrics: event.acousticMetrics } : {}),
    })),
  };
}

function apiAnalysis(analysis: AnalysisRecord) {
  return {
    id: analysis.id,
    sessionId: analysis.sessionId,
    payload: analysis.payload,
    result: analysis.result,
    modelUsed: analysis.modelUsed,
    confidence: analysis.confidence,
    createdAt: analysis.createdAt.toISOString(),
  };
}

export function createAnalysisRouter(deps: AnalysisRouterDeps): Router {
  const router = Router();
  const requireAuth = createAuthMiddleware(deps.env);
  const generalLimiter = createLimiterFor('authenticatedGeneral', deps.store, userOrIpKey);
  const analysisRunLimiter = createLimiterFor('analysisRun', deps.store, userOrIpKey);

  router.post('/sessions/:id/analyze', requireAuth, generalLimiter, analysisRunLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const sessionId = parseSessionId(req.params.id);

    const session = await deps.sessionRepository.getSession(sessionId, user.id);
    if (session === null) {
      throw new NotFoundError('Session not found', 'session_not_found');
    }

    const payload = providerPayload(session);
    const result = await deps.provider.analyze({
      payload,
      sessionId,
    });
    const analysis = await deps.repo.replaceAnalysis(sessionId, user.id, {
      payload,
      result,
      modelUsed: result.model,
      confidence: result.confidence,
    });
    if (analysis === null) {
      throw new NotFoundError('Session not found', 'session_not_found');
    }

    res.status(201).json({ analysis: apiAnalysis(analysis) });
  });

  router.post('/sessions/:id/analysis', requireAuth, generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const sessionId = parseSessionId(req.params.id);
    const body = parseBody(storeAnalysisBodySchema, req.body);

    const analysis = await deps.repo.replaceAnalysis(sessionId, user.id, {
      payload: body.payload,
      result: body.result,
      modelUsed: body.modelUsed ?? null,
      confidence: body.confidence ?? null,
    });
    if (analysis === null) {
      throw new NotFoundError('Session not found', 'session_not_found');
    }

    res.status(201).json({ analysis: apiAnalysis(analysis) });
  });

  router.get('/sessions/:id/analysis', requireAuth, generalLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const sessionId = parseSessionId(req.params.id);

    const analysis = await deps.repo.findLatestAnalysis(sessionId, user.id);
    if (analysis === null) {
      throw new NotFoundError('Analysis not found', 'analysis_not_found');
    }

    res.status(200).json({ analysis: apiAnalysis(analysis) });
  });

  return router;
}
