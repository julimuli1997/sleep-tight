import {
  boolean,
  doublePrecision,
  index,
  integer,
  jsonb,
  pgTable,
  real,
  text,
  timestamp,
  uniqueIndex,
  uuid,
} from 'drizzle-orm/pg-core';

/** Shape of the on-device `AudioFeatures` payload (snake_case `CodingKeys`). */
export interface AcousticMetrics {
  duration_seconds: number;
  sample_rate: number;
  peak_dbfs: number;
  rms_dbfs: number;
  zcr_per_second: number;
  spectral_centroid_hz: number;
  band_energy_db: Record<string, number>;
}

/** Shape of the on-device `MotionSampleData` payload, as sent by the client. */
export interface MotionSample {
  id: string;
  timestamp: string;
  accX: number;
  accY: number;
  accZ: number;
}

/** Analysis result as stored by the client (`SessionAnalysis`, camelCase wire). */
export interface AnalysisResult {
  summary: string;
  qualityScore: number;
  confidence: number;
  findings: Array<{
    label: string;
    detail: string;
    confidence: number;
    eventIDs: number[];
    localEventIDs?: string[];
  }>;
  recommendations: string[];
  model: string;
  createdAt: string;
  rawReply: string;
}

const timestamps = {
  createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' }).defaultNow().notNull(),
};

export const users = pgTable('users', {
  id: uuid('id').primaryKey().defaultRandom(),
  email: text('email').notNull().unique(),
  /** NULL for Apple-only accounts. */
  passwordHash: text('password_hash'),
  /** NULL for email-only accounts. Apple `sub`, never the email. */
  appleId: text('apple_id').unique(),
  createdAt: timestamps.createdAt,
  updatedAt: timestamps.updatedAt,
  lastLoginAt: timestamp('last_login_at', { withTimezone: true, mode: 'date' }),
  isActive: boolean('is_active').default(true).notNull(),
});

export const sessions = pgTable(
  'sessions',
  {
    id: uuid('id').primaryKey().defaultRandom(),
    userId: uuid('user_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    startTime: timestamp('start_time', { withTimezone: true, mode: 'date' }).notNull(),
    endTime: timestamp('end_time', { withTimezone: true, mode: 'date' }).notNull(),
    title: text('title'),
    /**
     * Added for the real iOS `SleepSession.status` ("recording", "completed", …).
     * Not in plan §3; documented in server/README.md. Defaulted so older rows and
     * clients that omit it keep working.
     */
    status: text('status').default('completed').notNull(),
    /** Added for the real iOS `SleepSession.motionSamples`. Nullable: most nights have none yet. */
    motionSamples: jsonb('motion_samples').$type<MotionSample[]>(),
    /** MD5 of the client's last uploaded state, for conflict detection. */
    localHash: text('local_hash'),
    /** Current server-side state hash. */
    serverHash: text('server_hash'),
    createdAt: timestamps.createdAt,
    updatedAt: timestamps.updatedAt,
  },
  (table) => [index('sessions_user_id_updated_at_idx').on(table.userId, table.updatedAt.desc())],
);

export const sessionEvents = pgTable(
  'session_events',
  {
    /** Same UUID the client assigns to its `AudioEvent`. */
    id: uuid('id').primaryKey().defaultRandom(),
    sessionId: uuid('session_id')
      .notNull()
      .references(() => sessions.id, { onDelete: 'cascade' }),
    eventIndex: integer('event_index').notNull(),
    /** Seconds from session start. The client sends absolute dates; see server/README.md. */
    startOffset: doublePrecision('start_offset').notNull(),
    endOffset: doublePrecision('end_offset').notNull(),
    eventType: text('event_type').notNull(),
    transcript: text('transcript'),
    /** On-device `AudioFeatures`, stored verbatim. */
    acousticMetrics: jsonb('acoustic_metrics').$type<AcousticMetrics>(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [index('session_events_session_id_event_index_idx').on(table.sessionId, table.eventIndex)],
);

export const sessionClips = pgTable(
  'session_clips',
  {
    id: uuid('id').primaryKey().defaultRandom(),
    sessionId: uuid('session_id')
      .notNull()
      .references(() => sessions.id, { onDelete: 'cascade' }),
    /** Client event UUID (`AudioEvent.id`) as text, matching plan §3. */
    eventId: text('event_id').notNull(),
    /** S3 object key. */
    storageKey: text('storage_key').notNull(),
    /** Bytes. */
    fileSize: integer('file_size'),
    duration: real('duration'),
    /** SHA-256 of the audio, required for dedup. */
    fileHash: text('file_hash').notNull(),
    uploadedAt: timestamp('uploaded_at', { withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [
    index('session_clips_session_id_idx').on(table.sessionId),
    uniqueIndex('session_clips_session_event_hash_uq').on(
      table.sessionId,
      table.eventId,
      table.fileHash,
    ),
  ],
);

export const analyses = pgTable(
  'analyses',
  {
    id: uuid('id').primaryKey().defaultRandom(),
    sessionId: uuid('session_id')
      .notNull()
      .references(() => sessions.id, { onDelete: 'cascade' }),
    /** What was sent to the provider. */
    payload: jsonb('payload').notNull(),
    /** Provider response, as consumed by the client. */
    result: jsonb('result').$type<AnalysisResult>().notNull(),
    modelUsed: text('model_used'),
    confidence: real('confidence'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [uniqueIndex('analyses_session_id_uq').on(table.sessionId)],
);

export const refreshTokens = pgTable(
  'refresh_tokens',
  {
    id: uuid('id').primaryKey().defaultRandom(),
    userId: uuid('user_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    /** SHA-256 hex of the opaque token. The raw token never reaches the DB. */
    tokenHash: text('token_hash').notNull().unique(),
    deviceId: text('device_id'),
    expiresAt: timestamp('expires_at', { withTimezone: true, mode: 'date' }).notNull(),
    revokedAt: timestamp('revoked_at', { withTimezone: true, mode: 'date' }),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).defaultNow().notNull(),
  },
  (table) => [index('refresh_tokens_user_id_expires_at_idx').on(table.userId, table.expiresAt)],
);

export const passwordResetTokens = pgTable('password_reset_tokens', {
  id: uuid('id').primaryKey().defaultRandom(),
  userId: uuid('user_id')
    .notNull()
    .references(() => users.id, { onDelete: 'cascade' }),
  /** SHA-256 hex of the single-use token. */
  tokenHash: text('token_hash').notNull().unique(),
  expiresAt: timestamp('expires_at', { withTimezone: true, mode: 'date' }).notNull(),
  usedAt: timestamp('used_at', { withTimezone: true, mode: 'date' }),
  createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).defaultNow().notNull(),
});

export type User = typeof users.$inferSelect;
export type NewUser = typeof users.$inferInsert;
export type Session = typeof sessions.$inferSelect;
export type SessionClip = typeof sessionClips.$inferSelect;
export type Analysis = typeof analyses.$inferSelect;
export type RefreshToken = typeof refreshTokens.$inferSelect;
export type PasswordResetToken = typeof passwordResetTokens.$inferSelect;
