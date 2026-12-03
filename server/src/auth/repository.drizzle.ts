import { and, eq, gt, isNull } from 'drizzle-orm';
import { getDb } from '../db/client.js';
import {
  passwordResetTokens,
  refreshTokens,
  users,
  type RefreshToken,
  type User,
} from '../db/schema.js';
import type {
  AuthRepository,
  NewPasswordResetTokenRecord,
  NewRefreshTokenRecord,
  NewUserRecord,
  RefreshTokenRecord,
  UserPatch,
  UserRecord,
} from './repository.js';

function asUser(row: User): UserRecord {
  return {
    id: row.id,
    email: row.email,
    passwordHash: row.passwordHash,
    appleId: row.appleId,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    lastLoginAt: row.lastLoginAt,
    isActive: row.isActive,
  };
}

function asRefreshToken(row: RefreshToken): RefreshTokenRecord {
  return {
    id: row.id,
    userId: row.userId,
    tokenHash: row.tokenHash,
    deviceId: row.deviceId,
    expiresAt: row.expiresAt,
    revokedAt: row.revokedAt,
    createdAt: row.createdAt,
  };
}

export class DrizzleAuthRepository implements AuthRepository {
  async findUserById(id: string): Promise<UserRecord | null> {
    const [row] = await getDb().select().from(users).where(eq(users.id, id)).limit(1);
    return row === undefined ? null : asUser(row);
  }

  async findUserByEmail(email: string): Promise<UserRecord | null> {
    const [row] = await getDb().select().from(users).where(eq(users.email, email)).limit(1);
    return row === undefined ? null : asUser(row);
  }

  async findUserByAppleId(appleId: string): Promise<UserRecord | null> {
    const [row] = await getDb().select().from(users).where(eq(users.appleId, appleId)).limit(1);
    return row === undefined ? null : asUser(row);
  }

  async createUser(input: NewUserRecord): Promise<UserRecord> {
    const [row] = await getDb().insert(users).values(input).returning();
    if (row === undefined) throw new Error('createUser returned no row');
    return asUser(row);
  }

  async updateUser(id: string, patch: UserPatch): Promise<UserRecord> {
    const [row] = await getDb()
      .update(users)
      .set({ ...patch, updatedAt: new Date() })
      .where(eq(users.id, id))
      .returning();
    if (row === undefined) throw new Error(`updateUser: user ${id} not found`);
    return asUser(row);
  }

  async createRefreshToken(input: NewRefreshTokenRecord): Promise<void> {
    await getDb().insert(refreshTokens).values(input);
  }

  async findRefreshTokenByHash(tokenHash: string): Promise<RefreshTokenRecord | null> {
    const [row] = await getDb()
      .select()
      .from(refreshTokens)
      .where(eq(refreshTokens.tokenHash, tokenHash))
      .limit(1);
    return row === undefined ? null : asRefreshToken(row);
  }

  async revokeRefreshToken(id: string, at: Date): Promise<void> {
    await getDb()
      .update(refreshTokens)
      .set({ revokedAt: at })
      .where(and(eq(refreshTokens.id, id), isNull(refreshTokens.revokedAt)));
  }

  async deleteRefreshToken(id: string): Promise<void> {
    await getDb().delete(refreshTokens).where(eq(refreshTokens.id, id));
  }

  async revokeAllRefreshTokensForUser(userId: string, at: Date): Promise<void> {
    await getDb()
      .update(refreshTokens)
      .set({ revokedAt: at })
      .where(and(eq(refreshTokens.userId, userId), isNull(refreshTokens.revokedAt)));
  }

  async rotateRefreshToken(
    oldTokenId: string,
    at: Date,
    next: NewRefreshTokenRecord,
  ): Promise<boolean> {
    return getDb().transaction(async (tx) => {
      const revoked = await tx
        .update(refreshTokens)
        .set({ revokedAt: at })
        .where(and(eq(refreshTokens.id, oldTokenId), isNull(refreshTokens.revokedAt)))
        .returning({ id: refreshTokens.id });
      if (revoked.length === 0) return false;
      await tx.insert(refreshTokens).values(next);
      return true;
    });
  }

  async createPasswordResetToken(input: NewPasswordResetTokenRecord): Promise<void> {
    await getDb().insert(passwordResetTokens).values(input);
  }

  async replacePasswordResetToken(
    userId: string,
    tokenHash: string,
    expiresAt: Date,
    now: Date,
  ): Promise<void> {
    await getDb().transaction(async (tx) => {
      await tx
        .update(passwordResetTokens)
        .set({ usedAt: now })
        .where(
          and(
            eq(passwordResetTokens.userId, userId),
            isNull(passwordResetTokens.usedAt),
            gt(passwordResetTokens.expiresAt, now),
          ),
        );
      await tx.insert(passwordResetTokens).values({ userId, tokenHash, expiresAt });
    });
  }

  async resetPasswordWithToken(
    tokenHash: string,
    passwordHash: string,
    now: Date,
  ): Promise<boolean> {
    return getDb().transaction(async (tx) => {
      const consumed = await tx
        .update(passwordResetTokens)
        .set({ usedAt: now })
        .where(
          and(
            eq(passwordResetTokens.tokenHash, tokenHash),
            isNull(passwordResetTokens.usedAt),
            gt(passwordResetTokens.expiresAt, now),
          ),
        )
        .returning({ userId: passwordResetTokens.userId });

      const row = consumed[0];
      if (row === undefined) return false;

      await tx
        .update(users)
        .set({ passwordHash, updatedAt: now })
        .where(eq(users.id, row.userId));

      await tx
        .update(refreshTokens)
        .set({ revokedAt: now })
        .where(and(eq(refreshTokens.userId, row.userId), isNull(refreshTokens.revokedAt)));

      return true;
    });
  }
}

let defaultRepository: DrizzleAuthRepository | undefined;

export function getAuthRepository(): AuthRepository {
  defaultRepository ??= new DrizzleAuthRepository();
  return defaultRepository;
}
