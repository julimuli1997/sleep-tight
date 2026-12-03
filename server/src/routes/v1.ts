import { Router } from 'express';
import type { Env } from '../config/env.js';
import type { AppleVerifier } from '../auth/apple.js';
import type { Mailer } from '../auth/mailer.js';
import type { AuthRepository } from '../auth/repository.js';
import { createAuthRouter } from '../auth/routes.js';
import type { RateLimitStore } from '../lib/rate-limit.js';
import type { SessionRepository } from '../sessions/repository.js';
import { createSessionsRouter, createSyncRouter } from '../sessions/routes.js';
import type { ClipRepository } from '../clips/repository.js';
import { createClipsRouter } from '../clips/routes.js';
import type { AnalysisRepository } from '../analysis/repository.js';
import type { AnalysisProvider } from '../analysis/provider.js';
import { createAnalysisRouter } from '../analysis/routes.js';
import type { ObjectStorage } from '../storage/object-storage.js';

export interface V1RouterDeps {
  repo: AuthRepository;
  env: Env;
  verifier: AppleVerifier;
  mailer: Mailer;
  store: RateLimitStore;
  sessionRepository: SessionRepository;
  clipRepository: ClipRepository;
  analysisRepository: AnalysisRepository;
  analysisProvider: AnalysisProvider;
  objectStorage: ObjectStorage | null;
}

/** Versioned API root. */
export function createV1Router(deps: V1RouterDeps): Router {
  const router = Router();
  const sessionDeps = {
    repo: deps.sessionRepository,
    env: deps.env,
    store: deps.store,
  };
  router.use('/auth', createAuthRouter(deps));
  router.use('/sessions', createSessionsRouter(sessionDeps));
  router.use('/sync', createSyncRouter(sessionDeps));
  router.use(
    '/',
    createClipsRouter({
      repo: deps.clipRepository,
      storage: deps.objectStorage,
      env: deps.env,
      store: deps.store,
    }),
  );
  router.use(
    '/',
    createAnalysisRouter({
      repo: deps.analysisRepository,
      sessionRepository: deps.sessionRepository,
      provider: deps.analysisProvider,
      env: deps.env,
      store: deps.store,
    }),
  );
  return router;
}
