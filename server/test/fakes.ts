import { randomUUID } from 'node:crypto';
import type { AppleClaims, AppleVerifier } from '../src/auth/apple.js';
import type { Mailer, PasswordResetEmail } from '../src/auth/mailer.js';
import type { MotionSample } from '../src/db/schema.js';
import type { ClipRecord, ClipRepository, NewClipRecord } from '../src/clips/repository.js';
import type {
  AnalysisRecord,
  AnalysisRepository,
  NewAnalysisRecord,
} from '../src/analysis/repository.js';
import type { ObjectStorage } from '../src/storage/object-storage.js';
import type {
  SessionFullRecord,
  SessionListOptions,
  SessionListResult,
  SessionRepository,
  SessionSummaryRecord,
  SessionUpdateInput,
  SessionWriteInput,
  SyncStatus,
} from '../src/sessions/repository.js';
import type {
  AuthRepository,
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
  /// Test hook that simulates the FK cascade into other repositories.
  onDeleteUser: ((id: string) => void) | undefined;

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

  async deleteUser(id: string): Promise<void> {
    this.users.delete(id);
    this.onDeleteUser?.(id);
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

  async deleteRefreshToken(id: string): Promise<void> {
    this.refreshTokens.delete(id);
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

  async replacePasswordResetToken(
    userId: string,
    tokenHash: string,
    expiresAt: Date,
    now: Date,
  ): Promise<void> {
    // Single synchronous critical section; see the comment on the concurrency
    // test — the real atomicity lives in the SQL transaction.
    for (const [id, token] of this.resetTokens) {
      if (
        token.userId === userId &&
        token.usedAt === null &&
        token.expiresAt.getTime() > now.getTime()
      ) {
        this.resetTokens.set(id, { ...token, usedAt: now });
      }
    }
    const record: PasswordResetTokenRecord = {
      id: randomUUID(),
      userId,
      tokenHash,
      expiresAt,
      usedAt: null,
      createdAt: now,
    };
    this.resetTokens.set(record.id, record);
  }

  async resetPasswordWithToken(
    tokenHash: string,
    passwordHash: string,
    now: Date,
  ): Promise<boolean> {
    // Single synchronous critical section, mirroring the SQL transaction's
    // UPDATE ... WHERE used_at IS NULL guard: exactly one caller wins.
    const token = [...this.resetTokens.values()].find(
      (candidate) =>
        candidate.tokenHash === tokenHash &&
        candidate.usedAt === null &&
        candidate.expiresAt.getTime() > now.getTime(),
    );
    if (token === undefined) return false;

    this.resetTokens.set(token.id, { ...token, usedAt: now });
    const user = this.users.get(token.userId);
    if (user !== undefined) {
      this.users.set(token.userId, { ...user, passwordHash, updatedAt: now });
    }
    await this.revokeAllRefreshTokensForUser(token.userId, now);
    return true;
  }

  private findByEmailSync(email: string): UserRecord | null {
    return [...this.users.values()].find((user) => user.email === email) ?? null;
  }

  private findByAppleIdSync(appleId: string): UserRecord | null {
    return [...this.users.values()].find((user) => user.appleId === appleId) ?? null;
  }
}

export function fakeAppleVerifier(
  claims: (Omit<AppleClaims, 'nonce'> & { nonce?: string }) | Error,
): AppleVerifier {
  return {
    async verify(_identityToken: string, _rawNonce: string) {
      if (claims instanceof Error) throw claims;
      return { ...claims, nonce: claims.nonce ?? 'test-nonce' };
    },
  };
}

export class FakeMailer implements Mailer {
  readonly sent: PasswordResetEmail[] = [];

  async sendPasswordReset(email: PasswordResetEmail): Promise<void> {
    this.sent.push(email);
  }
}

function cloneSession(record: SessionFullRecord): SessionFullRecord {
  return {
    ...record,
    motionSamples:
      record.motionSamples === null
        ? null
        : record.motionSamples.map((sample: MotionSample) => ({ ...sample })),
    events: record.events.map((event) => ({ ...event })),
  };
}

function summaryOf(record: SessionFullRecord): SessionSummaryRecord {
  return {
    id: record.id,
    startTime: record.startTime,
    endTime: record.endTime,
    title: record.title,
    status: record.status,
    localHash: record.localHash,
    serverHash: record.serverHash,
    updatedAt: record.updatedAt,
    eventCount: record.events.length,
  };
}

/** In-memory `SessionRepository` matching the Drizzle semantics. */
export class FakeSessionRepository implements SessionRepository {
  readonly sessions = new Map<string, SessionFullRecord>();
  private readonly extras = new Map<string, { clips: number; analyses: number }>();

  seed(record: SessionFullRecord): SessionFullRecord {
    const clone = cloneSession(record);
    this.sessions.set(clone.id, clone);
    return clone;
  }

  setSyncExtras(userId: string, extras: { clips: number; analyses: number }): void {
    this.extras.set(userId, extras);
  }

  /** Mirrors the FK cascade for tests that delete an account. */
  removeUser(userId: string): void {
    for (const [id, session] of this.sessions) {
      if (session.userId === userId) this.sessions.delete(id);
    }
    this.extras.delete(userId);
  }

  async listSessions(userId: string, options: SessionListOptions): Promise<SessionListResult> {
    const matches = [...this.sessions.values()]
      .filter(
        (session) =>
          session.userId === userId &&
          (options.since === undefined || session.updatedAt.getTime() >= options.since.getTime()),
      )
      .sort((a, b) => {
        const byUpdated = b.updatedAt.getTime() - a.updatedAt.getTime();
        return byUpdated !== 0 ? byUpdated : b.id.localeCompare(a.id);
      });

    return {
      sessions: matches.slice(options.offset, options.offset + options.limit).map(summaryOf),
      total: matches.length,
    };
  }

  async findSessionById(id: string): Promise<SessionFullRecord | null> {
    const record = this.sessions.get(id);
    return record === undefined ? null : cloneSession(record);
  }

  async getSession(id: string, userId: string): Promise<SessionFullRecord | null> {
    const record = this.sessions.get(id);
    return record === undefined || record.userId !== userId ? null : cloneSession(record);
  }

  async createSession(input: SessionWriteInput): Promise<SessionFullRecord> {
    const now = new Date();
    const record: SessionFullRecord = {
      id: input.id,
      userId: input.userId,
      startTime: input.startTime,
      endTime: input.endTime,
      title: input.title,
      status: input.status,
      motionSamples: input.motionSamples,
      localHash: input.localHash,
      serverHash: input.serverHash,
      createdAt: now,
      updatedAt: now,
      events: input.events,
    };
    this.sessions.set(record.id, cloneSession(record));
    return cloneSession(record);
  }

  async updateSession(input: SessionUpdateInput): Promise<SessionFullRecord | null> {
    const existing = this.sessions.get(input.id);
    if (
      existing === undefined ||
      existing.userId !== input.userId ||
      existing.updatedAt.getTime() !== input.baseUpdatedAt.getTime()
    ) {
      return null;
    }
    const updated: SessionFullRecord = {
      id: input.id,
      userId: input.userId,
      startTime: input.startTime,
      endTime: input.endTime,
      title: input.title,
      status: input.status,
      motionSamples: input.motionSamples,
      localHash: input.localHash,
      serverHash: input.serverHash,
      createdAt: existing.createdAt,
      updatedAt: new Date(Math.max(Date.now(), input.baseUpdatedAt.getTime() + 1)),
      events: input.events,
    };
    this.sessions.set(updated.id, cloneSession(updated));
    return cloneSession(updated);
  }

  async deleteSession(id: string, userId: string): Promise<boolean> {
    const existing = this.sessions.get(id);
    if (existing === undefined || existing.userId !== userId) return false;
    this.sessions.delete(id);
    return true;
  }

  async getSyncStatus(userId: string): Promise<SyncStatus> {
    const owned = [...this.sessions.values()].filter((session) => session.userId === userId);
    const extras = this.extras.get(userId) ?? { clips: 0, analyses: 0 };
    const last = owned.reduce<Date | null>(
      (latest, session) =>
        latest === null || session.updatedAt.getTime() > latest.getTime()
          ? session.updatedAt
          : latest,
      null,
    );
    return {
      sessions: owned.length,
      clips: extras.clips,
      analyses: extras.analyses,
      lastSessionUpdatedAt: last,
    };
  }
}

/** In-memory clip repository with explicit session ownership + event membership. */
export class FakeClipRepository implements ClipRepository {
  readonly clips = new Map<string, ClipRecord>();
  private readonly owners = new Map<string, string>();
  private readonly events = new Map<string, Set<string>>();

  addSession(sessionId: string, userId: string, eventIds: string[]): void {
    this.owners.set(sessionId, userId);
    this.events.set(sessionId, new Set(eventIds));
  }

  async sessionOwnsEvent(sessionId: string, userId: string, eventId: string): Promise<boolean> {
    return (
      this.owners.get(sessionId) === userId &&
      this.events.get(sessionId)?.has(eventId) === true
    );
  }

  async findClipByDedup(
    sessionId: string,
    eventId: string,
    fileHash: string,
  ): Promise<ClipRecord | null> {
    return (
      [...this.clips.values()].find(
        (clip) =>
          clip.sessionId === sessionId &&
          clip.eventId === eventId &&
          clip.fileHash === fileHash,
      ) ?? null
    );
  }

  async findClipById(id: string, userId: string): Promise<ClipRecord | null> {
    const clip = this.clips.get(id);
    if (clip === undefined || this.owners.get(clip.sessionId) !== userId) return null;
    return { ...clip };
  }

  async createClip(input: NewClipRecord): Promise<ClipRecord> {
    const duplicate = [...this.clips.values()].find(
      (clip) =>
        clip.sessionId === input.sessionId &&
        clip.eventId === input.eventId &&
        clip.fileHash === input.fileHash,
    );
    if (duplicate !== undefined) {
      throw Object.assign(new Error('duplicate key value violates unique constraint'), {
        code: '23505',
        constraint: 'session_clips_session_event_hash_uq',
      });
    }
    const clip: ClipRecord = {
      id: randomUUID(),
      sessionId: input.sessionId,
      eventId: input.eventId,
      storageKey: input.storageKey,
      fileSize: input.fileSize,
      duration: input.duration,
      fileHash: input.fileHash,
      uploadedAt: new Date(),
    };
    this.clips.set(clip.id, clip);
    return { ...clip };
  }

  async deleteClip(id: string, userId: string): Promise<boolean> {
    const clip = this.clips.get(id);
    if (clip === undefined || this.owners.get(clip.sessionId) !== userId) return false;
    this.clips.delete(id);
    return true;
  }
}

/** In-memory analysis repository; one analysis per session. */
export class FakeAnalysisRepository implements AnalysisRepository {
  readonly analyses = new Map<string, AnalysisRecord>();
  private readonly owners = new Map<string, string>();

  addSession(sessionId: string, userId: string): void {
    this.owners.set(sessionId, userId);
  }

  async findLatestAnalysis(sessionId: string, userId: string): Promise<AnalysisRecord | null> {
    if (this.owners.get(sessionId) !== userId) return null;
    return this.analyses.get(sessionId) ?? null;
  }

  async replaceAnalysis(
    sessionId: string,
    userId: string,
    input: NewAnalysisRecord,
  ): Promise<AnalysisRecord | null> {
    if (this.owners.get(sessionId) !== userId) return null;
    const existing = this.analyses.get(sessionId);
    const createdAt =
      existing === undefined
        ? new Date()
        : new Date(Math.max(Date.now(), existing.createdAt.getTime() + 1));
    const record: AnalysisRecord = {
      id: existing?.id ?? randomUUID(),
      sessionId,
      payload: input.payload,
      result: input.result,
      modelUsed: input.modelUsed,
      confidence: input.confidence,
      createdAt,
    };
    this.analyses.set(sessionId, record);
    return record;
  }
}

export class FakeObjectStorage implements ObjectStorage {
  readonly putKeys: string[] = [];
  readonly getKeys: string[] = [];
  readonly deletedKeys: string[] = [];
  failDelete = false;

  async presignPut(key: string, _contentType: string, expiresInSeconds: number): Promise<string> {
    this.putKeys.push(key);
    return `https://storage.test/${key}?put=${expiresInSeconds}`;
  }

  async presignGet(key: string, expiresInSeconds: number): Promise<string> {
    this.getKeys.push(key);
    return `https://storage.test/${key}?get=${expiresInSeconds}`;
  }

  async delete(key: string): Promise<void> {
    if (this.failDelete) throw new Error('storage delete failed');
    this.deletedKeys.push(key);
  }
}
