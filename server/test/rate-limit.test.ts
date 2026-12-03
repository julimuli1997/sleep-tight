import { describe, expect, it } from 'vitest';
import { InMemoryRateLimitStore, RATE_LIMITS } from '../src/lib/rate-limit.js';

describe('rate limit configuration (plan §9)', () => {
  it('matches the documented values exactly', () => {
    expect(RATE_LIMITS.authRegister).toEqual({ limit: 5, windowMs: 60 * 60 * 1000 });
    expect(RATE_LIMITS.authLogin).toEqual({ limit: 10, windowMs: 15 * 60 * 1000 });
    expect(RATE_LIMITS.authForgotPassword).toEqual({ limit: 3, windowMs: 60 * 60 * 1000 });
    expect(RATE_LIMITS.authResetPassword).toEqual({ limit: 5, windowMs: 60 * 60 * 1000 });
    expect(RATE_LIMITS.authRefresh).toEqual({ limit: 30, windowMs: 15 * 60 * 1000 });
    expect(RATE_LIMITS.analysisRun).toEqual({ limit: 10, windowMs: 60 * 60 * 1000 });
    expect(RATE_LIMITS.authenticatedGeneral).toEqual({ limit: 100, windowMs: 60 * 1000 });
    expect(RATE_LIMITS.sessionUpload).toEqual({ limit: 30, windowMs: 60 * 1000 });
    expect(RATE_LIMITS.clipPresign).toEqual({ limit: 20, windowMs: 60 * 1000 });
  });
});

describe('InMemoryRateLimitStore', () => {
  it('counts within a window', async () => {
    const store = new InMemoryRateLimitStore();
    const now = 1_000_000;
    await expect(store.consume('ip:1', 60_000, now)).resolves.toEqual({
      count: 1,
      resetAt: now + 60_000,
    });
    await expect(store.consume('ip:1', 60_000, now + 1)).resolves.toMatchObject({ count: 2 });
  });

  it('keeps keys independent', async () => {
    const store = new InMemoryRateLimitStore();
    const now = 1_000_000;
    await store.consume('ip:1', 60_000, now);
    await store.consume('ip:1', 60_000, now);
    await expect(store.consume('ip:2', 60_000, now)).resolves.toMatchObject({ count: 1 });
  });

  it('starts a fresh window after reset', async () => {
    const store = new InMemoryRateLimitStore();
    const now = 1_000_000;
    await store.consume('ip:1', 60_000, now);
    await store.consume('ip:1', 60_000, now);
    await expect(store.consume('ip:1', 60_000, now + 60_000)).resolves.toEqual({
      count: 1,
      resetAt: now + 120_000,
    });
  });

  it('can be cleared', async () => {
    const store = new InMemoryRateLimitStore();
    await store.consume('ip:1', 60_000, 1_000_000);
    await store.reset();
    await expect(store.consume('ip:1', 60_000, 1_000_000)).resolves.toMatchObject({ count: 1 });
  });

  it('evicts the oldest buckets under a unique-key flood', async () => {
    const store = new InMemoryRateLimitStore(2);
    const now = 1_000_000;
    await store.consume('first', 60_000, now);
    await store.consume('second', 60_000, now);
    await store.consume('third', 60_000, now);

    // "first" was evicted rather than growing the map past two buckets.
    await expect(store.consume('first', 60_000, now)).resolves.toMatchObject({ count: 1 });
  });
});
