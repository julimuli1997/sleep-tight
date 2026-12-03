import { HTTP_STATUS, AppError, ConflictError, ForbiddenError, UnauthorizedError, isUniqueViolation } from '../lib/errors.js';
import type { Env } from '../config/env.js';
import type { AppleVerifier } from './apple.js';
import { hashPassword, verifyAgainstDummyHash, verifyPassword } from './password.js';
import type { Mailer } from './mailer.js';
import type { AuthRepository, UserRecord } from './repository.js';
import type { PublicUser } from './types.js';
import {
  generatePasswordResetToken,
  generateRefreshToken,
  hashOpaqueToken,
  passwordResetTokenExpiry,
  refreshTokenExpiry,
  signAccessToken,
} from './tokens.js';

export interface TokenPair {
  accessToken: string;
  refreshToken: string;
  tokenType: 'Bearer';
  expiresIn: number;
  refreshExpiresAt: string;
}

export interface AuthResult {
  user: PublicUser;
  tokens: TokenPair;
}

export function toPublicUser(user: UserRecord): PublicUser {
  return {
    id: user.id,
    email: user.email,
    hasPassword: user.passwordHash !== null,
    appleLinked: user.appleId !== null,
    createdAt: user.createdAt.toISOString(),
    lastLoginAt: user.lastLoginAt === null ? null : user.lastLoginAt.toISOString(),
  };
}

function normalizeEmail(email: string): string {
  return email.trim().toLowerCase();
}

async function issueTokenPair(
  repo: AuthRepository,
  env: Env,
  user: UserRecord,
  deviceId: string | null,
  now: Date,
): Promise<TokenPair> {
  const accessToken = await signAccessToken(env, { userId: user.id, deviceId, now });
  const refresh = generateRefreshToken();
  const expiresAt = refreshTokenExpiry(env, now);

  await repo.createRefreshToken({
    userId: user.id,
    tokenHash: refresh.hash,
    deviceId,
    expiresAt,
  });

  return {
    accessToken,
    refreshToken: refresh.token,
    tokenType: 'Bearer',
    expiresIn: env.ACCESS_TOKEN_TTL_SECONDS,
    refreshExpiresAt: expiresAt.toISOString(),
  };
}

function accountDisabled(): ForbiddenError {
  return new ForbiddenError('This account is disabled', 'account_disabled');
}

export async function registerWithEmail(
  repo: AuthRepository,
  env: Env,
  input: { email: string; password: string; deviceId: string | null },
  now: Date = new Date(),
): Promise<AuthResult> {
  const email = normalizeEmail(input.email);
  const existing = await repo.findUserByEmail(email);
  if (existing !== null) {
    throw new ConflictError('An account with this email already exists', 'email_taken');
  }

  const passwordHash = await hashPassword(input.password);
  let user: UserRecord;
  try {
    user = await repo.createUser({ email, passwordHash, lastLoginAt: now });
  } catch (error) {
    if (isUniqueViolation(error)) {
      throw new ConflictError('An account with this email already exists', 'email_taken');
    }
    throw error;
  }

  const tokens = await issueTokenPair(repo, env, user, input.deviceId, now);
  return { user: toPublicUser(user), tokens };
}

export async function loginWithEmail(
  repo: AuthRepository,
  env: Env,
  input: { email: string; password: string; deviceId: string | null },
  now: Date = new Date(),
): Promise<AuthResult> {
  const user = await repo.findUserByEmail(normalizeEmail(input.email));

  if (user === null || user.passwordHash === null) {
    await verifyAgainstDummyHash(input.password);
    throw new UnauthorizedError('Invalid email or password', 'invalid_credentials');
  }

  const passwordOk = await verifyPassword(input.password, user.passwordHash);
  if (!passwordOk) {
    throw new UnauthorizedError('Invalid email or password', 'invalid_credentials');
  }
  if (!user.isActive) throw accountDisabled();

  const updated = await repo.updateUser(user.id, { lastLoginAt: now });
  const tokens = await issueTokenPair(repo, env, updated, input.deviceId, now);
  return { user: toPublicUser(updated), tokens };
}

export async function loginWithApple(
  repo: AuthRepository,
  env: Env,
  verifier: AppleVerifier,
  input: { identityToken: string; deviceId: string | null },
  now: Date = new Date(),
): Promise<AuthResult> {
  const claims = await verifier.verify(input.identityToken);

  const linked = await repo.findUserByAppleId(claims.sub);
  if (linked !== null) {
    if (!linked.isActive) throw accountDisabled();
    const updated = await repo.updateUser(linked.id, { lastLoginAt: now });
    const tokens = await issueTokenPair(repo, env, updated, input.deviceId, now);
    return { user: toPublicUser(updated), tokens };
  }

  if (!claims.emailVerified || claims.email === undefined) {
    throw new AppError(
      HTTP_STATUS.BAD_REQUEST,
      'apple_email_required',
      'Apple did not provide a verified email. Sign in with Apple again or use email and password.',
    );
  }

  const email = normalizeEmail(claims.email);
  const existingByEmail = await repo.findUserByEmail(email);

  let user: UserRecord;
  if (existingByEmail !== null) {
    if (existingByEmail.appleId !== null && existingByEmail.appleId !== claims.sub) {
      throw new ConflictError('This Apple ID is linked to another account', 'apple_already_linked');
    }
    if (!existingByEmail.isActive) throw accountDisabled();
    user = await repo.updateUser(existingByEmail.id, {
      appleId: claims.sub,
      lastLoginAt: now,
    });
  } else {
    try {
      user = await repo.createUser({
        email,
        appleId: claims.sub,
        passwordHash: null,
        lastLoginAt: now,
      });
    } catch (error) {
      if (isUniqueViolation(error)) {
        throw new ConflictError('This account already exists', 'account_conflict');
      }
      throw error;
    }
  }

  const tokens = await issueTokenPair(repo, env, user, input.deviceId, now);
  return { user: toPublicUser(user), tokens };
}

export async function refreshSession(
  repo: AuthRepository,
  env: Env,
  input: { refreshToken: string; deviceId?: string | null },
  now: Date = new Date(),
): Promise<AuthResult> {
  const tokenHash = hashOpaqueToken(input.refreshToken);
  const record = await repo.findRefreshTokenByHash(tokenHash);
  if (record === null) {
    throw new UnauthorizedError('Invalid refresh token', 'invalid_refresh_token');
  }

  // Replay of a rotated token means the token family is compromised: revoke
  // every active token for the user before rejecting.
  if (record.revokedAt !== null) {
    await repo.revokeAllRefreshTokensForUser(record.userId, now);
    throw new UnauthorizedError('Refresh token was already used', 'refresh_token_reused');
  }

  if (record.expiresAt.getTime() <= now.getTime()) {
    await repo.revokeRefreshToken(record.id, now);
    throw new UnauthorizedError('Refresh token expired', 'refresh_token_expired');
  }

  const user = await repo.findUserById(record.userId);
  if (user === null) {
    throw new UnauthorizedError('Invalid refresh token', 'invalid_refresh_token');
  }
  if (!user.isActive) throw accountDisabled();

  const deviceId = input.deviceId ?? record.deviceId;
  const next = generateRefreshToken();
  const expiresAt = refreshTokenExpiry(env, now);
  const rotated = await repo.rotateRefreshToken(record.id, now, {
    userId: record.userId,
    tokenHash: next.hash,
    deviceId,
    expiresAt,
  });
  if (!rotated) {
    await repo.revokeAllRefreshTokensForUser(record.userId, now);
    throw new UnauthorizedError('Refresh token was already used', 'refresh_token_reused');
  }

  const accessToken = await signAccessToken(env, { userId: user.id, deviceId, now });
  return {
    user: toPublicUser(user),
    tokens: {
      accessToken,
      refreshToken: next.token,
      tokenType: 'Bearer',
      expiresIn: env.ACCESS_TOKEN_TTL_SECONDS,
      refreshExpiresAt: expiresAt.toISOString(),
    },
  };
}

export async function logout(
  repo: AuthRepository,
  userId: string,
  refreshToken: string,
  now: Date = new Date(),
): Promise<void> {
  const record = await repo.findRefreshTokenByHash(hashOpaqueToken(refreshToken));
  // A token that belongs to someone else is left untouched, and the response is
  // the same either way: logout never confirms whether a token exists.
  if (record !== null && record.userId === userId) {
    await repo.revokeRefreshToken(record.id, now);
  }
}

export async function requestPasswordReset(
  repo: AuthRepository,
  env: Env,
  mailer: Mailer,
  emailInput: string,
  now: Date = new Date(),
): Promise<void> {
  const email = normalizeEmail(emailInput);
  const user = await repo.findUserByEmail(email);
  if (user === null || !user.isActive) return;

  const reset = generatePasswordResetToken();
  const expiresAt = passwordResetTokenExpiry(env, now);
  await repo.createPasswordResetToken({
    userId: user.id,
    tokenHash: reset.hash,
    expiresAt,
  });

  const resetUrl = new URL('/reset-password', env.APP_BASE_URL);
  resetUrl.searchParams.set('token', reset.token);

  try {
    await mailer.sendPasswordReset({ to: user.email, resetUrl: resetUrl.toString(), expiresAt });
  } catch {
    // The response stays generic. Delivery errors are logged inside the mailer.
  }
}

export async function resetPassword(
  repo: AuthRepository,
  input: { token: string; password: string },
  now: Date = new Date(),
): Promise<void> {
  const record = await repo.findPasswordResetTokenByHash(hashOpaqueToken(input.token));
  if (
    record === null ||
    record.usedAt !== null ||
    record.expiresAt.getTime() <= now.getTime()
  ) {
    throw new AppError(
      HTTP_STATUS.BAD_REQUEST,
      'invalid_reset_token',
      'Invalid or expired password reset token',
    );
  }

  const passwordHash = await hashPassword(input.password);
  await repo.updatePasswordHash(record.userId, passwordHash);
  await repo.markPasswordResetTokenUsed(record.id, now);
  await repo.revokeAllRefreshTokensForUser(record.userId, now);
}

export async function linkAppleAccount(
  repo: AuthRepository,
  verifier: AppleVerifier,
  userId: string,
  identityToken: string,
  now: Date = new Date(),
): Promise<PublicUser> {
  const claims = await verifier.verify(identityToken);

  const owner = await repo.findUserByAppleId(claims.sub);
  if (owner !== null && owner.id !== userId) {
    throw new ConflictError('This Apple ID is linked to another account', 'apple_already_linked');
  }

  const user = await repo.findUserById(userId);
  if (user === null) throw new UnauthorizedError('User no longer exists', 'invalid_token_subject');
  if (!user.isActive) throw accountDisabled();
  if (user.appleId !== null && user.appleId !== claims.sub) {
    throw new ConflictError('Your account is already linked to a different Apple ID', 'apple_already_linked');
  }

  try {
    const updated = await repo.updateUser(userId, { appleId: claims.sub, lastLoginAt: now });
    return toPublicUser(updated);
  } catch (error) {
    if (isUniqueViolation(error)) {
      throw new ConflictError('This Apple ID is linked to another account', 'apple_already_linked');
    }
    throw error;
  }
}
