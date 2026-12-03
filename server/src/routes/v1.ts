import { Router } from 'express';
import type { Env } from '../config/env.js';
import type { AppleVerifier } from '../auth/apple.js';
import type { Mailer } from '../auth/mailer.js';
import type { AuthRepository } from '../auth/repository.js';
import { createAuthRouter } from '../auth/routes.js';
import type { RateLimitStore } from '../lib/rate-limit.js';

export interface V1RouterDeps {
  repo: AuthRepository;
  env: Env;
  verifier: AppleVerifier;
  mailer: Mailer;
  store: RateLimitStore;
}

/** Versioned API root. Session, clip and sync routers land here in later phases. */
export function createV1Router(deps: V1RouterDeps): Router {
  const router = Router();
  router.use('/auth', createAuthRouter(deps));
  return router;
}
