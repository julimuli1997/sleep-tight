import type { AnalysisResult } from '../db/schema.js';

export interface AnalysisRecord {
  id: string;
  sessionId: string;
  payload: unknown;
  result: AnalysisResult;
  modelUsed: string | null;
  confidence: number | null;
  createdAt: Date;
}

export interface NewAnalysisRecord {
  payload: unknown;
  result: AnalysisResult;
  modelUsed: string | null;
  confidence: number | null;
}

export interface AnalysisRepository {
  /** Latest analysis for an owned session, or null (also for foreign sessions). */
  findLatestAnalysis(sessionId: string, userId: string): Promise<AnalysisRecord | null>;
  /**
   * Replaces the session's analysis in one transaction. Returns null when the
   * session does not exist or belongs to another user.
   */
  replaceAnalysis(
    sessionId: string,
    userId: string,
    input: NewAnalysisRecord,
  ): Promise<AnalysisRecord | null>;
}
