import { createHash } from 'node:crypto';
import { createRemoteJWKSet, jwtVerify, type JWTPayload } from 'jose';
import type { Env } from '../config/env.js';
import { UnauthorizedError } from '../lib/errors.js';

export interface AppleClaims {
  sub: string;
  email?: string;
  emailVerified: boolean;
  isPrivateEmail: boolean;
  nonce: string;
}

export interface AppleVerifier {
  verify(identityToken: string, rawNonce: string): Promise<AppleClaims>;
}

function truthyClaim(value: unknown): boolean {
  return value === true || value === 'true';
}

/** Apple receives SHA-256(raw nonce) as `request.nonce`; the token carries that hex. */
export function appleNonceHash(rawNonce: string): string {
  return createHash('sha256').update(rawNonce, 'utf8').digest('hex');
}

/**
 * Claim checks independent of signature verification. `jwtVerify` already
 * enforces `exp` and `aud`, but validating here too keeps the rules testable
 * without Apple's network and makes the failure modes explicit.
 */
export function validateAppleClaims(
  payload: JWTPayload,
  options: { issuer: string; audience: string; rawNonce: string; now?: number },
): AppleClaims {
  const now = options.now ?? Math.floor(Date.now() / 1000);
  const invalid = (reason: string): never => {
    throw new UnauthorizedError(`Invalid Apple identity token: ${reason}`, 'invalid_apple_token');
  };

  if (payload.iss !== options.issuer) return invalid('wrong issuer');

  const audiences = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
  if (!audiences.includes(options.audience)) return invalid('wrong audience');

  if (typeof payload.exp !== 'number' || payload.exp <= now) return invalid('token expired');
  const sub = payload.sub;
  if (typeof sub !== 'string' || sub.length === 0) return invalid('missing subject');

  const expectedNonce = appleNonceHash(options.rawNonce);
  if (typeof payload.nonce !== 'string' || payload.nonce.length === 0) {
    return invalid('missing nonce');
  }
  if (payload.nonce !== expectedNonce) return invalid('nonce mismatch');

  const emailVerified = truthyClaim(payload.email_verified);
  const email = typeof payload.email === 'string' && payload.email.length > 0
    ? payload.email.toLowerCase()
    : undefined;

  return {
    sub,
    emailVerified,
    isPrivateEmail: truthyClaim(payload.is_private_email),
    nonce: payload.nonce,
    ...(email !== undefined ? { email } : {}),
  };
}

/**
 * Verifies Apple identity tokens against Apple's rotating JWKS. Keys are cached
 * for 6 h per plan §10; `jose` refreshes them when a kid is unknown.
 */
export function createAppleVerifier(config: Env): AppleVerifier {
  const jwks = createRemoteJWKSet(new URL(config.APPLE_JWKS_URL), {
    cacheMaxAge: 6 * 60 * 60 * 1000,
    cooldownDuration: 30_000,
  });

  return {
    async verify(identityToken: string, rawNonce: string): Promise<AppleClaims> {
      try {
        const { payload } = await jwtVerify(identityToken, jwks, {
          algorithms: ['RS256'],
          issuer: config.APPLE_ISSUER,
          audience: config.APPLE_BUNDLE_ID,
          maxTokenAge: '10m',
          clockTolerance: 30,
        });
        return validateAppleClaims(payload, {
          issuer: config.APPLE_ISSUER,
          audience: config.APPLE_BUNDLE_ID,
          rawNonce,
        });
      } catch (error) {
        if (error instanceof UnauthorizedError) throw error;
        throw new UnauthorizedError('Invalid Apple identity token', 'invalid_apple_token');
      }
    },
  };
}
