import { and, asc, desc, eq, gte, sql } from 'drizzle-orm';
import { getDb, type Database } from '../db/client.js';
import {
  analyses,
  sessionClips,
  sessionEvents,
  sessions,
  type AcousticMetrics,
  type MotionSample,
  type Session as SessionRow,
} from '../db/schema.js';
import type {
  SessionEventInput,
  SessionEventRecord,
  SessionFullRecord,
  SessionListOptions,
  SessionListResult,
  SessionRepository,
  SessionSummaryRecord,
  SessionUpdateInput,
  SessionWriteInput,
  SyncStatus,
} from './repository.js';

function eventRecord(row: typeof sessionEvents.$inferSelect): SessionEventRecord {
  return {
    id: row.id,
    eventIndex: row.eventIndex,
    startOffset: row.startOffset,
    endOffset: row.endOffset,
    eventType: row.eventType,
    transcript: row.transcript,
    acousticMetrics: row.acousticMetrics as AcousticMetrics | null,
  };
}

function fullRecord(row: SessionRow, events: SessionEventRecord[]): SessionFullRecord {
  return {
    id: row.id,
    userId: row.userId,
    startTime: row.startTime,
    endTime: row.endTime,
    title: row.title,
    status: row.status,
    motionSamples: (row.motionSamples as MotionSample[] | null) ?? null,
    localHash: row.localHash,
    serverHash: row.serverHash,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    events,
  };
}

function summaryRecord(row: {
  id: string;
  startTime: Date;
  endTime: Date;
  title: string | null;
  status: string;
  localHash: string | null;
  serverHash: string | null;
  updatedAt: Date;
  eventCount: number | string;
}): SessionSummaryRecord {
  return {
    id: row.id,
    startTime: row.startTime,
    endTime: row.endTime,
    title: row.title,
    status: row.status,
    localHash: row.localHash,
    serverHash: row.serverHash,
    updatedAt: row.updatedAt,
    eventCount: Number(row.eventCount),
  };
}

function eventValues(sessionId: string, events: SessionEventInput[]) {
  return events.map((event) => ({
    id: event.id,
    sessionId,
    eventIndex: event.eventIndex,
    startOffset: event.startOffset,
    endOffset: event.endOffset,
    eventType: event.eventType,
    transcript: event.transcript,
    acousticMetrics: event.acousticMetrics,
  }));
}

export class DrizzleSessionRepository implements SessionRepository {
  async listSessions(userId: string, options: SessionListOptions): Promise<SessionListResult> {
    const db = getDb();
    const filters = [
      eq(sessions.userId, userId),
      ...(options.since !== undefined ? [gte(sessions.updatedAt, options.since)] : []),
    ];
    const where = and(...filters);

    const rows = await db
      .select({
        id: sessions.id,
        userId: sessions.userId,
        startTime: sessions.startTime,
        endTime: sessions.endTime,
        title: sessions.title,
        status: sessions.status,
        localHash: sessions.localHash,
        serverHash: sessions.serverHash,
        createdAt: sessions.createdAt,
        updatedAt: sessions.updatedAt,
        eventCount: sql<number>`count(${sessionEvents.id})::int`,
      })
      .from(sessions)
      .leftJoin(sessionEvents, eq(sessionEvents.sessionId, sessions.id))
      .where(where)
      .groupBy(
        sessions.id,
        sessions.userId,
        sessions.startTime,
        sessions.endTime,
        sessions.title,
        sessions.status,
        sessions.localHash,
        sessions.serverHash,
        sessions.createdAt,
        sessions.updatedAt,
      )
      .orderBy(desc(sessions.updatedAt), desc(sessions.id))
      .limit(options.limit)
      .offset(options.offset);

    const [totalRow] = await db
      .select({ value: sql<number>`count(*)::int` })
      .from(sessions)
      .where(where);

    return {
      sessions: rows.map(summaryRecord),
      total: Number(totalRow?.value ?? 0),
    };
  }

  async findSessionById(id: string): Promise<SessionFullRecord | null> {
    return this.loadById(id);
  }

  async getSession(id: string, userId: string): Promise<SessionFullRecord | null> {
    return this.loadById(id, userId);
  }

  async createSession(input: SessionWriteInput): Promise<SessionFullRecord> {
    const db = getDb();
    const now = new Date();
    await db.transaction(async (tx) => {
      await tx.insert(sessions).values({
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
      });
      if (input.events.length > 0) {
        await tx.insert(sessionEvents).values(eventValues(input.id, input.events));
      }
    });

    const created = await this.getSession(input.id, input.userId);
    if (created === null) throw new Error('created session could not be read back');
    return created;
  }

  async updateSession(input: SessionUpdateInput): Promise<SessionFullRecord | null> {
    const db = getDb();
    const now = new Date();

    const updated = await db.transaction(async (tx) => {
      const rows = await tx
        .update(sessions)
        .set({
          startTime: input.startTime,
          endTime: input.endTime,
          title: input.title,
          status: input.status,
          motionSamples: input.motionSamples,
          localHash: input.localHash,
          serverHash: input.serverHash,
          // Millisecond-aligned and strictly monotonic: two PUTs echoing the
          // same baseUpdatedAt cannot both match the conditional WHERE.
          updatedAt: sql`greatest(date_trunc('milliseconds', ${now}::timestamptz), date_trunc('milliseconds', ${sessions.updatedAt}) + interval '1 millisecond')`,
        })
        .where(
          and(
            eq(sessions.id, input.id),
            eq(sessions.userId, input.userId),
            eq(sessions.updatedAt, input.baseUpdatedAt),
          ),
        )
        .returning({ id: sessions.id });

      if (rows.length === 0) return false;

      await tx.delete(sessionEvents).where(eq(sessionEvents.sessionId, input.id));
      if (input.events.length > 0) {
        await tx.insert(sessionEvents).values(eventValues(input.id, input.events));
      }
      return true;
    });

    if (!updated) return null;
    return this.getSession(input.id, input.userId);
  }

  async deleteSession(id: string, userId: string): Promise<boolean> {
    const deleted = await getDb()
      .delete(sessions)
      .where(and(eq(sessions.id, id), eq(sessions.userId, userId)))
      .returning({ id: sessions.id });
    return deleted.length > 0;
  }

  async getSyncStatus(userId: string): Promise<SyncStatus> {
    const db = getDb();
    const [sessionRow] = await db
      .select({ value: sql<number>`count(*)::int` })
      .from(sessions)
      .where(eq(sessions.userId, userId));
    const [clipRow] = await db
      .select({ value: sql<number>`count(*)::int` })
      .from(sessionClips)
      .innerJoin(sessions, eq(sessionClips.sessionId, sessions.id))
      .where(eq(sessions.userId, userId));
    const [analysisRow] = await db
      .select({ value: sql<number>`count(*)::int` })
      .from(analyses)
      .innerJoin(sessions, eq(analyses.sessionId, sessions.id))
      .where(eq(sessions.userId, userId));
    const [lastRow] = await db
      .select({ value: sql<Date | null>`max(${sessions.updatedAt})` })
      .from(sessions)
      .where(eq(sessions.userId, userId));

    return {
      sessions: Number(sessionRow?.value ?? 0),
      clips: Number(clipRow?.value ?? 0),
      analyses: Number(analysisRow?.value ?? 0),
      lastSessionUpdatedAt: lastRow?.value ?? null,
    };
  }

  private async loadById(id: string, userId?: string): Promise<SessionFullRecord | null> {
    const db: Database = getDb();
    const [row] = await db
      .select()
      .from(sessions)
      .where(
        userId === undefined
          ? eq(sessions.id, id)
          : and(eq(sessions.id, id), eq(sessions.userId, userId)),
      )
      .limit(1);
    if (row === undefined) return null;

    const eventRows = await db
      .select()
      .from(sessionEvents)
      .where(eq(sessionEvents.sessionId, id))
      .orderBy(asc(sessionEvents.eventIndex));

    return fullRecord(row, eventRows.map(eventRecord));
  }
}

let defaultRepository: DrizzleSessionRepository | undefined;

export function getSessionRepository(): SessionRepository {
  defaultRepository ??= new DrizzleSessionRepository();
  return defaultRepository;
}
