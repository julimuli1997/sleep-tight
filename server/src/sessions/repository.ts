import type { AcousticMetrics, MotionSample } from '../db/schema.js';

export interface SessionEventRecord {
  id: string;
  eventIndex: number;
  startOffset: number;
  endOffset: number;
  eventType: string;
  transcript: string | null;
  acousticMetrics: AcousticMetrics | null;
}

export interface SessionFullRecord {
  id: string;
  userId: string;
  startTime: Date;
  endTime: Date;
  title: string | null;
  status: string;
  motionSamples: MotionSample[] | null;
  localHash: string | null;
  serverHash: string | null;
  createdAt: Date;
  updatedAt: Date;
  events: SessionEventRecord[];
}

export interface SessionSummaryRecord {
  id: string;
  startTime: Date;
  endTime: Date;
  title: string | null;
  status: string;
  localHash: string | null;
  serverHash: string | null;
  updatedAt: Date;
  eventCount: number;
}

export interface SessionListOptions {
  since?: Date;
  limit: number;
  offset: number;
}

export interface SessionListResult {
  sessions: SessionSummaryRecord[];
  total: number;
}

export interface SessionEventInput {
  id: string;
  eventIndex: number;
  startOffset: number;
  endOffset: number;
  eventType: string;
  transcript: string | null;
  acousticMetrics: AcousticMetrics | null;
}

export interface SessionWriteInput {
  id: string;
  userId: string;
  startTime: Date;
  endTime: Date;
  title: string | null;
  status: string;
  motionSamples: MotionSample[] | null;
  localHash: string | null;
  serverHash: string;
  events: SessionEventInput[];
}

export interface SessionUpdateInput extends SessionWriteInput {
  baseUpdatedAt: Date;
}

export interface SyncStatus {
  sessions: number;
  clips: number;
  analyses: number;
  lastSessionUpdatedAt: Date | null;
}

/**
 * All session persistence behind one interface: routes can be tested with a
 * fake, and transactions live in the Drizzle implementation.
 */
export interface SessionRepository {
  listSessions(userId: string, options: SessionListOptions): Promise<SessionListResult>;
  /** Unscoped lookup, used to distinguish "not mine" (404) from idempotent re-upload. */
  findSessionById(id: string): Promise<SessionFullRecord | null>;
  getSession(id: string, userId: string): Promise<SessionFullRecord | null>;
  createSession(input: SessionWriteInput): Promise<SessionFullRecord>;
  /** Null when the conditional update matched no row (deleted or stale base). */
  updateSession(input: SessionUpdateInput): Promise<SessionFullRecord | null>;
  deleteSession(id: string, userId: string): Promise<boolean>;
  getSyncStatus(userId: string): Promise<SyncStatus>;
}
