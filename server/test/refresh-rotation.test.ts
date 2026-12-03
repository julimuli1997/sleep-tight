import { randomUUID } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { hashOpaqueToken, generateRefreshToken } from '../src/auth/tokens.js';
import { logout, refreshSession } from '../src/auth/service.js';
import type { RefreshTokenRecord } from '../src/auth/repository.js';
import { FakeAuthRepository, makeUser, testEnv } from './fakes.js';

const env = testEnv();
const now = new Date('2026-12-03T10:00:00.000Z');

function seedSession(repo: FakeAuthRepository, userId: string, expiresAt: Date) {
  const token = generateRefreshToken();
  const record: RefreshTokenRecord = {
    id: randomUUID(),
    userId,
    tokenHash: token.hash,
    deviceId: 'iphone-1',
    expiresAt,
    revokedAt: null,
    createdAt: now,
  };
  repo.seedRefreshToken(record);
  return { token: token.token, record };
}

describe('refresh rotation', () => {
  it('rotates on every use: old token revoked, new token issued', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser());
    const first = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));

    const result = await refreshSession(repo, env, { refreshToken: first.token }, now);

    expect(result.tokens.refreshToken).not.toBe(first.token);
    expect(repo.refreshTokens.get(first.record.id)?.revokedAt).toEqual(now);
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(1);

    const newHash = hashOpaqueToken(result.tokens.refreshToken);
    expect(await repo.findRefreshTokenByHash(newHash)).not.toBeNull();
    expect(result.tokens.accessToken.split('.')).toHaveLength(3);
    expect(result.user.id).toBe(user.id);
  });

  it('rejects an unknown token without touching other sessions', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser());
    seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));

    await expect(
      refreshSession(repo, env, { refreshToken: 'unknown-token-value-1234' }, now),
    ).rejects.toMatchObject({ status: 401, code: 'invalid_refresh_token' });
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(1);
  });

  it('treats replay of a revoked token as compromise and revokes every active token', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser());
    const used = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));
    seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));

    await refreshSession(repo, env, { refreshToken: used.token }, now);
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(2);
    expect(repo.activeRefreshTokensFor(user.id).every((token) => token.revokedAt === null)).toBe(true);

    await expect(
      refreshSession(repo, env, { refreshToken: used.token }, now),
    ).rejects.toMatchObject({ status: 401, code: 'refresh_token_reused' });

    expect(repo.revokeAllCalls).toHaveLength(1);
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(0);
  });

  it('revokes an expired token and rejects it', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser());
    const expired = seedSession(repo, user.id, new Date(now.getTime() - 1_000));

    await expect(
      refreshSession(repo, env, { refreshToken: expired.token }, now),
    ).rejects.toMatchObject({ status: 401, code: 'refresh_token_expired' });
    expect(repo.refreshTokens.get(expired.record.id)?.revokedAt).toEqual(now);
  });

  it('treats a token deleted by logout as invalid and leaves other devices signed in', async () => {
    // Fake-only: proves the caller's re-read branch, not real Postgres locking.
    class LoggedOutRepository extends FakeAuthRepository {
      override async rotateRefreshToken(): Promise<boolean> {
        return false;
      }
    }
    const repo = new LoggedOutRepository();
    const user = repo.seedUser(makeUser());
    const session = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));
    const other = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));
    repo.refreshTokens.delete(session.record.id);

    await expect(
      refreshSession(repo, env, { refreshToken: session.token }, now),
    ).rejects.toMatchObject({ status: 401, code: 'invalid_refresh_token' });

    expect(repo.revokeAllCalls).toHaveLength(0);
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(1);
    expect(repo.refreshTokens.get(other.record.id)?.revokedAt).toBeNull();
  });

  it('revokes the family when a concurrent rotation already revoked the token', async () => {
    // Fake-only: proves the caller's re-read branch, not real Postgres locking.
    class ConcurrentRotationRepository extends FakeAuthRepository {
      override async rotateRefreshToken(oldTokenId: string): Promise<boolean> {
        const existing = this.refreshTokens.get(oldTokenId);
        if (existing !== undefined) {
          this.refreshTokens.set(oldTokenId, { ...existing, revokedAt: now });
        }
        return false;
      }
    }
    const repo = new ConcurrentRotationRepository();
    const user = repo.seedUser(makeUser());
    const session = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));
    seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));

    await expect(
      refreshSession(repo, env, { refreshToken: session.token }, now),
    ).rejects.toMatchObject({ status: 401, code: 'refresh_token_reused' });
    expect(repo.revokeAllCalls).toHaveLength(1);
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(0);
  });

  it('rejects refresh for a disabled account', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser({ isActive: false }));
    const session = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));

    await expect(
      refreshSession(repo, env, { refreshToken: session.token }, now),
    ).rejects.toMatchObject({ status: 403, code: 'account_disabled' });
  });
});

describe('logout', () => {
  it('deletes the presented token for its owner', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser());
    const session = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));

    await logout(repo, user.id, session.token);
    expect(repo.refreshTokens.has(session.record.id)).toBe(false);
    expect(await repo.findRefreshTokenByHash(session.record.tokenHash)).toBeNull();
  });

  it('leaves the other devices signed in', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser());
    const phone = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));
    const tablet = seedSession(repo, user.id, new Date(now.getTime() + 86_400_000));

    await logout(repo, user.id, phone.token);

    expect(repo.refreshTokens.has(phone.record.id)).toBe(false);
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(1);
    expect(repo.refreshTokens.get(tablet.record.id)?.revokedAt).toBeNull();
    expect(repo.revokeAllCalls).toHaveLength(0);
  });

  it('does not delete another user’s token', async () => {
    const repo = new FakeAuthRepository();
    const owner = repo.seedUser(makeUser({ email: 'owner@example.com' }));
    const attacker = repo.seedUser(makeUser({ email: 'attacker@example.com' }));
    const session = seedSession(repo, owner.id, new Date(now.getTime() + 86_400_000));

    await logout(repo, attacker.id, session.token);
    expect(repo.refreshTokens.has(session.record.id)).toBe(true);
    expect(repo.refreshTokens.get(session.record.id)?.revokedAt).toBeNull();
  });
});
