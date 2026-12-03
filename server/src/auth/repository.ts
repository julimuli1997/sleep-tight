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

export interface NewPasswordResetTokenRecord {
  userId: string;
  tokenHash: string;
  expiresAt: Date;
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

  createRefreshToken(input: NewRefreshTokenRecord): Promise<void>;
  findRefreshTokenByHash(tokenHash: string): Promise<RefreshTokenRecord | null>;
  revokeRefreshToken(id: string, at: Date): Promise<void>;
  revokeAllRefreshTokensForUser(userId: string, at: Date): Promise<void>;
  /**
   * Atomically revoke `oldTokenId` (only if still active) and insert the next
   * token. Returns false when another request already rotated it — the caller
   * treats that as replay and revokes the user's whole family.
   */
  rotateRefreshToken(oldTokenId: string, at: Date, next: NewRefreshTokenRecord): Promise<boolean>;

  createPasswordResetToken(input: NewPasswordResetTokenRecord): Promise<void>;
  findPasswordResetTokenByHash(tokenHash: string): Promise<PasswordResetTokenRecord | null>;
  markPasswordResetTokenUsed(id: string, at: Date): Promise<void>;
  updatePasswordHash(userId: string, passwordHash: string): Promise<void>;
}
