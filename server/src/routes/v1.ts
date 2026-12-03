import { Router } from 'express';
import type { Env } from '../config/env.js';
import type { AppleVerifier } from '../auth/apple.js';
import type { Mailer } from '../auth/mailer.js';
import type { AuthRepository } from '../auth/repository.js';
import { createAuthRouter } from '../auth/routes.js';
import type { RateLimitStore } from '../lib/rate-limit.js';
import type { SessionRepository } from '../sessions/repository.js';
import { createSessionsRouter, createSyncRouter } from '../sessions/routes.js';

export interface V1RouterDeps {
  repo: AuthRepository;
  env: Env;
  verifier: AppleVerifier;
  mailer: Mailer;
  store: RateLimitStore;
  sessionRepository: SessionRepository;
}

/** Versioned API root. Clip routers land here in later phases. */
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
  return router;
}
