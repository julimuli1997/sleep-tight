import type { Request, RequestHandler } from 'express';
import { RateLimitError } from './errors.js';

export interface RateLimitResult {
  count: number;
  resetAt: number;
}

/**
 * Storage abstraction for rate limiting. The default is in-process memory
 * (fine for one instance and for development). A Redis-backed implementation
 * can be swapped in at `createApp({ rateLimitStore })` without touching the
 * middleware or the route configuration.
 */
export interface RateLimitStore {
  consume(key: string, windowMs: number, now?: number): Promise<RateLimitResult>;
  reset(): Promise<void>;
}

/** In-memory fixed-window counter. One process only. */
export class InMemoryRateLimitStore implements RateLimitStore {
  private readonly buckets = new Map<string, RateLimitResult>();
  private readonly maxBuckets: number;

  constructor(maxBuckets = 10_000) {
    this.maxBuckets = maxBuckets;
  }

  async consume(key: string, windowMs: number, now = Date.now()): Promise<RateLimitResult> {
    const existing = this.buckets.get(key);
    if (existing === undefined || existing.resetAt <= now) {
      const fresh = { count: 1, resetAt: now + windowMs };
      this.buckets.set(key, fresh);
      this.prune(now);
      return fresh;
    }
    existing.count += 1;
    return existing;
  }

  async reset(): Promise<void> {
    this.buckets.clear();
  }

  private prune(now: number): void {
    if (this.buckets.size <= this.maxBuckets) return;
    for (const [key, bucket] of this.buckets) {
      if (bucket.resetAt <= now) this.buckets.delete(key);
    }
    // Expired entries may not cover a unique-key flood: evict in insertion order
    // until bounded again. Map iteration preserves insertion, so this drops the
    // oldest buckets first.
    while (this.buckets.size > this.maxBuckets) {
      const oldest = this.buckets.keys().next();
      if (oldest.done === true) break;
      this.buckets.delete(oldest.value);
    }
  }
}

/**
 * The plan calls for Redis in production but never requires it to boot.
 * Returning memory here keeps local dev and CI dependency-free; a Redis
 * implementation only has to satisfy `RateLimitStore`.
 */
export function createRateLimitStore(): RateLimitStore {
  return new InMemoryRateLimitStore();
}

/** Limits from plan §9. Windows are milliseconds. */
export const RATE_LIMITS = {
  authRegister: { limit: 5, windowMs: 60 * 60 * 1000 },
  authLogin: { limit: 10, windowMs: 15 * 60 * 1000 },
  authForgotPassword: { limit: 3, windowMs: 60 * 60 * 1000 },
  authResetPassword: { limit: 5, windowMs: 60 * 60 * 1000 },
  authRefresh: { limit: 30, windowMs: 15 * 60 * 1000 },
  analysisRun: { limit: 10, windowMs: 60 * 60 * 1000 },
  authenticatedGeneral: { limit: 100, windowMs: 60 * 1000 },
  sessionUpload: { limit: 30, windowMs: 60 * 1000 },
  clipPresign: { limit: 20, windowMs: 60 * 1000 },
} as const;

export type RateLimitName = keyof typeof RATE_LIMITS;

export function clientIp(req: Request): string {
  return req.ip ?? req.socket.remoteAddress ?? 'unknown';
}

/** Per-IP for unauthenticated endpoints, per-user once a JWT is attached. */
export function userOrIpKey(req: Request): string {
  return req.user !== undefined ? `user:${req.user.id}` : `ip:${clientIp(req)}`;
}

export function ipKey(req: Request): string {
  return `ip:${clientIp(req)}`;
}

export interface RateLimiterOptions {
  store: RateLimitStore;
  limit: number;
  windowMs: number;
  keyGenerator: (req: Request) => string;
}

/**
 * Fixed-window limiter that emits the headers promised in plan §9 and answers
 * 429 with a Retry-After header.
 */
export function createRateLimiter(options: RateLimiterOptions): RequestHandler {
  const { store, limit, windowMs, keyGenerator } = options;

  return async (req, res, next) => {
    try {
      const now = Date.now();
      const result = await store.consume(keyGenerator(req), windowMs, now);
      const remaining = Math.max(0, limit - result.count);
      const resetSeconds = Math.ceil(result.resetAt / 1000);

      res.setHeader('X-RateLimit-Limit', String(limit));
      res.setHeader('X-RateLimit-Remaining', String(remaining));
      res.setHeader('X-RateLimit-Reset', String(resetSeconds));

      if (result.count > limit) {
        const retryAfter = Math.max(1, Math.ceil((result.resetAt - now) / 1000));
        res.setHeader('Retry-After', String(retryAfter));
        next(new RateLimitError());
        return;
      }
      next();
    } catch (error) {
      next(error);
    }
  };
}

export function createLimiterFor(
  name: RateLimitName,
  store: RateLimitStore,
  keyGenerator: (req: Request) => string = ipKey,
): RequestHandler {
  const config = RATE_LIMITS[name];
  // Namespace the key by limiter: a route can carry two limiters (general and a
  // narrower one) without both increments landing in the same bucket.
  return createRateLimiter({
    store,
    limit: config.limit,
    windowMs: config.windowMs,
    keyGenerator: (req) => `${name}:${keyGenerator(req)}`,
  });
}
