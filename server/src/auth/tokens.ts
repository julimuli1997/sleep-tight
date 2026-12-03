import { createHash, randomBytes } from 'node:crypto';
import { jwtVerify, SignJWT } from 'jose';
import type { Env } from '../config/env.js';
import { UnauthorizedError } from '../lib/errors.js';

export interface AccessTokenClaims {
  userId: string;
  deviceId: string | null;
}

export function hashOpaqueToken(token: string): string {
  return createHash('sha256').update(token).digest('hex');
}

export interface OpaqueToken {
  token: string;
  hash: string;
}

export function generateOpaqueToken(bytes = 32): OpaqueToken {
  const token = randomBytes(bytes).toString('base64url');
  return { token, hash: hashOpaqueToken(token) };
}

export const generateRefreshToken = (): OpaqueToken => generateOpaqueToken(32);
export const generatePasswordResetToken = (): OpaqueToken => generateOpaqueToken(32);

function signingKey(env: Env): Uint8Array {
  return new TextEncoder().encode(env.JWT_SECRET);
}

/** Access token per plan §4: HMAC-SHA256, 15 min, `{sub, deviceId, iat, exp}`. */
export async function signAccessToken(
  env: Env,
  input: { userId: string; deviceId: string | null; now?: Date },
): Promise<string> {
  const nowSeconds = Math.floor((input.now ?? new Date()).getTime() / 1000);
  return new SignJWT({ deviceId: input.deviceId })
    .setProtectedHeader({ alg: 'HS256', typ: 'JWT' })
    .setSubject(input.userId)
    .setIssuedAt(nowSeconds)
    .setExpirationTime(nowSeconds + env.ACCESS_TOKEN_TTL_SECONDS)
    .setIssuer(env.JWT_ISSUER)
    .setAudience(env.JWT_AUDIENCE)
    .sign(signingKey(env));
}

export async function verifyAccessToken(env: Env, token: string): Promise<AccessTokenClaims> {
  try {
    const { payload } = await jwtVerify(token, signingKey(env), {
      algorithms: ['HS256'],
      issuer: env.JWT_ISSUER,
      audience: env.JWT_AUDIENCE,
    });
    if (typeof payload.sub !== 'string' || payload.sub.length === 0) {
      throw new UnauthorizedError('Invalid access token', 'invalid_access_token');
    }
    const deviceId = typeof payload.deviceId === 'string' ? payload.deviceId : null;
    return { userId: payload.sub, deviceId };
  } catch (error) {
    if (error instanceof UnauthorizedError) throw error;
    throw new UnauthorizedError('Invalid or expired access token', 'invalid_access_token');
  }
}

export function refreshTokenExpiry(env: Env, now: Date = new Date()): Date {
  return new Date(now.getTime() + env.REFRESH_TOKEN_TTL_DAYS * 24 * 60 * 60 * 1000);
}

export function passwordResetTokenExpiry(env: Env, now: Date = new Date()): Date {
  return new Date(now.getTime() + env.PASSWORD_RESET_TTL_MINUTES * 60 * 1000);
}
