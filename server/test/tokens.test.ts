import { describe, expect, it } from 'vitest';
import {
  generatePasswordResetToken,
  generateRefreshToken,
  hashOpaqueToken,
  passwordResetTokenExpiry,
  refreshTokenExpiry,
  signAccessToken,
  verifyAccessToken,
} from '../src/auth/tokens.js';
import { UnauthorizedError } from '../src/lib/errors.js';
import { testEnv } from './fakes.js';

const env = testEnv();

describe('access tokens', () => {
  it('signs an HS256 token with sub, deviceId, iat and exp', async () => {
    const now = new Date('2026-12-03T12:00:00.000Z');
    const token = await signAccessToken(env, { userId: 'user-1', deviceId: 'iphone-1', now });

    const [header, payload] = token.split('.');
    const decodedHeader = JSON.parse(Buffer.from(header as string, 'base64url').toString()) as {
      alg: string;
    };
    const decoded = JSON.parse(Buffer.from(payload as string, 'base64url').toString()) as {
      sub: string;
      deviceId: string | null;
      iat: number;
      exp: number;
    };

    expect(decodedHeader.alg).toBe('HS256');
    expect(decoded.sub).toBe('user-1');
    expect(decoded.deviceId).toBe('iphone-1');
    expect(decoded.exp - decoded.iat).toBe(env.ACCESS_TOKEN_TTL_SECONDS);
    expect(decoded.exp - decoded.iat).toBe(15 * 60);
  });

  it('verifies its own token', async () => {
    const token = await signAccessToken(env, { userId: 'user-1', deviceId: null });
    await expect(verifyAccessToken(env, token)).resolves.toEqual({
      userId: 'user-1',
      deviceId: null,
    });
  });

  it('rejects a token signed with another secret', async () => {
    const token = await signAccessToken(env, { userId: 'user-1', deviceId: null });
    const otherEnv = testEnv({ JWT_SECRET: 'other-secret-0123456789abcdef012345678' });
    await expect(verifyAccessToken(otherEnv, token)).rejects.toBeInstanceOf(UnauthorizedError);
  });

  it('rejects an expired token', async () => {
    const past = new Date(Date.now() - 60 * 60 * 1000);
    const token = await signAccessToken(env, { userId: 'user-1', deviceId: null, now: past });
    await expect(verifyAccessToken(env, token)).rejects.toMatchObject({
      status: 401,
      code: 'invalid_access_token',
    });
  });

  it('rejects a malformed token', async () => {
    await expect(verifyAccessToken(env, 'not.a.jwt')).rejects.toBeInstanceOf(UnauthorizedError);
  });
});

describe('opaque tokens', () => {
  it('hashes tokens with SHA-256 hex', () => {
    expect(hashOpaqueToken('abc')).toBe(
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  it('generates unique refresh tokens and stores only their hash', () => {
    const first = generateRefreshToken();
    const second = generateRefreshToken();
    expect(first.token).not.toBe(second.token);
    expect(first.hash).toHaveLength(64);
    expect(first.hash).toBe(hashOpaqueToken(first.token));
    expect(first.hash).not.toContain(first.token);
  });

  it('generates independent password-reset tokens', () => {
    const refresh = generateRefreshToken();
    const reset = generatePasswordResetToken();
    expect(reset.token).not.toBe(refresh.token);
    expect(reset.hash).toBe(hashOpaqueToken(reset.token));
  });

  it('sets 30-day refresh and 15-minute reset expiry', () => {
    const now = new Date('2026-12-03T00:00:00.000Z');
    expect(refreshTokenExpiry(env, now).toISOString()).toBe('2027-01-02T00:00:00.000Z');
    expect(passwordResetTokenExpiry(env, now).toISOString()).toBe('2026-12-03T00:15:00.000Z');
  });
});
