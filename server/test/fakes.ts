import { randomUUID } from 'node:crypto';
import type { AppleClaims, AppleVerifier } from '../src/auth/apple.js';
import type { Mailer, PasswordResetEmail } from '../src/auth/mailer.js';
import type {
  AuthRepository,
  NewPasswordResetTokenRecord,
  NewRefreshTokenRecord,
  NewUserRecord,
  PasswordResetTokenRecord,
  RefreshTokenRecord,
  UserPatch,
  UserRecord,
} from '../src/auth/repository.js';
import { parseEnv, type Env } from '../src/config/env.js';

export function testEnv(overrides: NodeJS.ProcessEnv = {}): Env {
  return parseEnv({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgres://sleep:sleep@127.0.0.1:5432/sleep_tight_test',
    JWT_SECRET: 'test-secret-0123456789abcdef0123456789abcdef',
    APPLE_BUNDLE_ID: 'com.julimuli1997.SleepTracker',
    LOG_LEVEL: 'error',
    ...overrides,
  });
}

export function makeUser(overrides: Partial<UserRecord> = {}): UserRecord {
  const now = new Date('2026-12-03T00:00:00.000Z');
  return {
    id: randomUUID(),
    email: 'user@example.com',
    passwordHash: null,
    appleId: null,
    createdAt: now,
    updatedAt: now,
    lastLoginAt: null,
    isActive: true,
    ...overrides,
  };
}

function uniqueViolation(): Error {
  return Object.assign(new Error('duplicate key value violates unique constraint'), { code: '23505' });
}

/** In-memory `AuthRepository`. Every method mirrors the Drizzle implementation. */
export class FakeAuthRepository implements AuthRepository {
  readonly users = new Map<string, UserRecord>();
  readonly refreshTokens = new Map<string, RefreshTokenRecord>();
  readonly resetTokens = new Map<string, PasswordResetTokenRecord>();
  readonly revokeAllCalls: Array<{ userId: string; at: Date }> = [];

  seedUser(user: UserRecord): UserRecord {
    if (this.findByEmailSync(user.email) !== null) throw uniqueViolation();
    if (user.appleId !== null && this.findByAppleIdSync(user.appleId) !== null) throw uniqueViolation();
    this.users.set(user.id, { ...user });
    return this.users.get(user.id) as UserRecord;
  }

  seedRefreshToken(record: RefreshTokenRecord): RefreshTokenRecord {
    this.refreshTokens.set(record.id, { ...record });
    return this.refreshTokens.get(record.id) as RefreshTokenRecord;
  }

  activeRefreshTokensFor(userId: string): RefreshTokenRecord[] {
    return [...this.refreshTokens.values()].filter(
      (token) => token.userId === userId && token.revokedAt === null,
    );
  }

  async findUserById(id: string): Promise<UserRecord | null> {
    return this.users.get(id) ?? null;
  }

  async findUserByEmail(email: string): Promise<UserRecord | null> {
    return this.findByEmailSync(email);
  }

  async findUserByAppleId(appleId: string): Promise<UserRecord | null> {
    return this.findByAppleIdSync(appleId);
  }

  async createUser(input: NewUserRecord): Promise<UserRecord> {
    if (this.findByEmailSync(input.email) !== null) throw uniqueViolation();
    if (input.appleId !== undefined && input.appleId !== null && this.findByAppleIdSync(input.appleId) !== null) throw uniqueViolation();

    const now = new Date();
    const user: UserRecord = {
      id: randomUUID(),
      email: input.email,
      passwordHash: input.passwordHash ?? null,
      appleId: input.appleId ?? null,
      createdAt: now,
      updatedAt: now,
      lastLoginAt: input.lastLoginAt ?? null,
      isActive: true,
    };
    this.users.set(user.id, user);
    return user;
  }

  async updateUser(id: string, patch: UserPatch): Promise<UserRecord> {
    const existing = this.users.get(id);
    if (existing === undefined) throw new Error(`user ${id} not found`);
    if (patch.appleId !== undefined && patch.appleId !== null) {
      const owner = this.findByAppleIdSync(patch.appleId);
      if (owner !== null && owner.id !== id) throw uniqueViolation();
    }
    const updated: UserRecord = {
      ...existing,
      ...patch,
      updatedAt: new Date(),
    };
    this.users.set(id, updated);
    return updated;
  }

  async createRefreshToken(input: NewRefreshTokenRecord): Promise<void> {
    const record: RefreshTokenRecord = {
      id: randomUUID(),
      userId: input.userId,
      tokenHash: input.tokenHash,
      deviceId: input.deviceId,
      expiresAt: input.expiresAt,
      revokedAt: null,
      createdAt: new Date(),
    };
    this.refreshTokens.set(record.id, record);
  }

  async findRefreshTokenByHash(tokenHash: string): Promise<RefreshTokenRecord | null> {
    return (
      [...this.refreshTokens.values()].find((token) => token.tokenHash === tokenHash) ?? null
    );
  }

  async revokeRefreshToken(id: string, at: Date): Promise<void> {
    const existing = this.refreshTokens.get(id);
    if (existing !== undefined && existing.revokedAt === null) {
      this.refreshTokens.set(id, { ...existing, revokedAt: at });
    }
  }

  async revokeAllRefreshTokensForUser(userId: string, at: Date): Promise<void> {
    this.revokeAllCalls.push({ userId, at });
    for (const [id, record] of this.refreshTokens) {
      if (record.userId === userId && record.revokedAt === null) {
        this.refreshTokens.set(id, { ...record, revokedAt: at });
      }
    }
  }

  async rotateRefreshToken(
    oldTokenId: string,
    at: Date,
    next: NewRefreshTokenRecord,
  ): Promise<boolean> {
    const existing = this.refreshTokens.get(oldTokenId);
    if (existing === undefined || existing.revokedAt !== null) return false;
    this.refreshTokens.set(oldTokenId, { ...existing, revokedAt: at });
    await this.createRefreshToken(next);
    return true;
  }

  async createPasswordResetToken(input: NewPasswordResetTokenRecord): Promise<void> {
    const record: PasswordResetTokenRecord = {
      id: randomUUID(),
      userId: input.userId,
      tokenHash: input.tokenHash,
      expiresAt: input.expiresAt,
      usedAt: null,
      createdAt: new Date(),
    };
    this.resetTokens.set(record.id, record);
  }

  async findPasswordResetTokenByHash(tokenHash: string): Promise<PasswordResetTokenRecord | null> {
    return [...this.resetTokens.values()].find((token) => token.tokenHash === tokenHash) ?? null;
  }

  async markPasswordResetTokenUsed(id: string, at: Date): Promise<void> {
    const existing = this.resetTokens.get(id);
    if (existing !== undefined) this.resetTokens.set(id, { ...existing, usedAt: at });
  }

  async updatePasswordHash(userId: string, passwordHash: string): Promise<void> {
    const existing = this.users.get(userId);
    if (existing === undefined) throw new Error(`user ${userId} not found`);
    this.users.set(userId, { ...existing, passwordHash, updatedAt: new Date() });
  }

  private findByEmailSync(email: string): UserRecord | null {
    return [...this.users.values()].find((user) => user.email === email) ?? null;
  }

  private findByAppleIdSync(appleId: string): UserRecord | null {
    return [...this.users.values()].find((user) => user.appleId === appleId) ?? null;
  }
}

export function fakeAppleVerifier(claims: AppleClaims | Error): AppleVerifier {
  return {
    async verify() {
      if (claims instanceof Error) throw claims;
      return claims;
    },
  };
}

export class FakeMailer implements Mailer {
  readonly sent: PasswordResetEmail[] = [];

  async sendPasswordReset(email: PasswordResetEmail): Promise<void> {
    this.sent.push(email);
  }
}
