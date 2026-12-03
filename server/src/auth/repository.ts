export interface UserRecord {
  id: string;
  email: string;
  passwordHash: string | null;
  appleId: string | null;
  createdAt: Date;
  updatedAt: Date;
  lastLoginAt: Date | null;
  isActive: boolean;
}

export interface NewUserRecord {
  email: string;
  passwordHash?: string | null;
  appleId?: string | null;
  lastLoginAt?: Date | null;
}

export interface UserPatch {
  passwordHash?: string | null;
  appleId?: string | null;
  lastLoginAt?: Date | null;
}

export interface RefreshTokenRecord {
  id: string;
  userId: string;
  tokenHash: string;
  deviceId: string | null;
  expiresAt: Date;
  revokedAt: Date | null;
  createdAt: Date;
}

export interface NewRefreshTokenRecord {
  userId: string;
  tokenHash: string;
  deviceId: string | null;
  expiresAt: Date;
}

export interface PasswordResetTokenRecord {
  id: string;
  userId: string;
  tokenHash: string;
  expiresAt: Date;
  usedAt: Date | null;
  createdAt: Date;
}

/**
 * All auth persistence behind one interface so rotation, replay and reset logic
 * can be unit-tested with a fake repository and no Postgres.
 */
export interface AuthRepository {
  findUserById(id: string): Promise<UserRecord | null>;
  findUserByEmail(email: string): Promise<UserRecord | null>;
  findUserByAppleId(appleId: string): Promise<UserRecord | null>;
  createUser(input: NewUserRecord): Promise<UserRecord>;
  updateUser(id: string, patch: UserPatch): Promise<UserRecord>;

  /** Deletes the user; sessions, clips, analyses and tokens cascade in Postgres. */
  deleteUser(id: string): Promise<void>;

  createRefreshToken(input: NewRefreshTokenRecord): Promise<void>;
  findRefreshTokenByHash(tokenHash: string): Promise<RefreshTokenRecord | null>;
  revokeRefreshToken(id: string, at: Date): Promise<void>;
  /**
   * Logout deletes the row instead of marking it revoked: a later replay is an
   * unknown token, not evidence of compromise, so other devices stay signed in.
   */
  deleteRefreshToken(id: string): Promise<void>;
  revokeAllRefreshTokensForUser(userId: string, at: Date): Promise<void>;
  /**
   * Atomically revoke `oldTokenId` (only if still active) and insert the next
   * token. Returns false when another request already rotated the row or the
   * row was deleted (logout). The caller re-reads the token by hash and only
   * revokes the whole family when the row still exists and is revoked.
   */
  rotateRefreshToken(oldTokenId: string, at: Date, next: NewRefreshTokenRecord): Promise<boolean>;

  /**
   * One transaction: mark every active reset token for the user used, then
   * insert the new one. A newly requested link is the only usable link.
   */
  replacePasswordResetToken(
    userId: string,
    tokenHash: string,
    expiresAt: Date,
    now: Date,
  ): Promise<void>;
  /**
   * Consumes a reset token and changes the password in one transaction:
   * token marked used (only when unused and unexpired), password hash updated,
   * all active refresh tokens revoked. False means the token was unusable.
   */
  resetPasswordWithToken(tokenHash: string, passwordHash: string, now: Date): Promise<boolean>;
}
