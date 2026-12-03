import { and, desc, eq, sql } from 'drizzle-orm';
import { getDb } from '../db/client.js';
import { analyses, sessions, type Analysis } from '../db/schema.js';
import type {
  AnalysisRecord,
  AnalysisRepository,
  NewAnalysisRecord,
} from './repository.js';

function asAnalysis(row: Analysis): AnalysisRecord {
  return {
    id: row.id,
    sessionId: row.sessionId,
    payload: row.payload,
    result: row.result,
    modelUsed: row.modelUsed,
    confidence: row.confidence,
    createdAt: row.createdAt,
  };
}

export class DrizzleAnalysisRepository implements AnalysisRepository {
  async findLatestAnalysis(sessionId: string, userId: string): Promise<AnalysisRecord | null> {
    const [row] = await getDb()
      .select({ analysis: analyses })
      .from(analyses)
      .innerJoin(sessions, eq(analyses.sessionId, sessions.id))
      .where(and(eq(analyses.sessionId, sessionId), eq(sessions.userId, userId)))
      .orderBy(desc(analyses.createdAt), desc(analyses.id))
      .limit(1);
    return row === undefined ? null : asAnalysis(row.analysis);
  }

  async replaceAnalysis(
    sessionId: string,
    userId: string,
    input: NewAnalysisRecord,
  ): Promise<AnalysisRecord | null> {
    return getDb().transaction(async (tx) => {
      const [owned] = await tx
        .select({ id: sessions.id })
        .from(sessions)
        .where(and(eq(sessions.id, sessionId), eq(sessions.userId, userId)))
        .limit(1);
      if (owned === undefined) return null;

      const [row] = await tx
        .insert(analyses)
        .values({
          sessionId,
          payload: input.payload,
          result: input.result,
          modelUsed: input.modelUsed,
          confidence: input.confidence,
        })
        .onConflictDoUpdate({
          target: analyses.sessionId,
          set: {
            payload: input.payload,
            result: input.result,
            modelUsed: input.modelUsed,
            confidence: input.confidence,
            createdAt: sql`clock_timestamp()`,
          },
        })
        .returning();
      if (row === undefined) throw new Error('replaceAnalysis upserted no row');
      return asAnalysis(row);
    });
  }
}

let defaultRepository: DrizzleAnalysisRepository | undefined;

export function getAnalysisRepository(): AnalysisRepository {
  defaultRepository ??= new DrizzleAnalysisRepository();
  return defaultRepository;
}
