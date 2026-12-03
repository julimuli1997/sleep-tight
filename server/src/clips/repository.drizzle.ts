import { and, eq, inArray } from 'drizzle-orm';
import { getDb } from '../db/client.js';
import { sessionClips, sessionEvents, sessions, type SessionClip } from '../db/schema.js';
import type { ClipRecord, ClipRepository, NewClipRecord } from './repository.js';

function asClip(row: SessionClip): ClipRecord {
  return {
    id: row.id,
    sessionId: row.sessionId,
    eventId: row.eventId,
    storageKey: row.storageKey,
    fileSize: row.fileSize,
    duration: row.duration,
    fileHash: row.fileHash,
    uploadedAt: row.uploadedAt,
  };
}

export class DrizzleClipRepository implements ClipRepository {
  async sessionOwnsEvent(
    sessionId: string,
    userId: string,
    eventId: string,
  ): Promise<boolean> {
    const [row] = await getDb()
      .select({ id: sessionEvents.id })
      .from(sessionEvents)
      .innerJoin(sessions, eq(sessionEvents.sessionId, sessions.id))
      .where(
        and(
          eq(sessionEvents.id, eventId),
          eq(sessionEvents.sessionId, sessionId),
          eq(sessions.userId, userId),
        ),
      )
      .limit(1);
    return row !== undefined;
  }

  async findClipByDedup(
    sessionId: string,
    eventId: string,
    fileHash: string,
  ): Promise<ClipRecord | null> {
    const [row] = await getDb()
      .select()
      .from(sessionClips)
      .where(
        and(
          eq(sessionClips.sessionId, sessionId),
          eq(sessionClips.eventId, eventId),
          eq(sessionClips.fileHash, fileHash),
        ),
      )
      .limit(1);
    return row === undefined ? null : asClip(row);
  }

  async findClipById(id: string, userId: string): Promise<ClipRecord | null> {
    const [row] = await getDb()
      .select({ clip: sessionClips })
      .from(sessionClips)
      .innerJoin(sessions, eq(sessionClips.sessionId, sessions.id))
      .where(and(eq(sessionClips.id, id), eq(sessions.userId, userId)))
      .limit(1);
    return row === undefined ? null : asClip(row.clip);
  }

  async createClip(input: NewClipRecord): Promise<ClipRecord> {
    const [row] = await getDb().insert(sessionClips).values(input).returning();
    if (row === undefined) throw new Error('createClip returned no row');
    return asClip(row);
  }

  async deleteClip(id: string, userId: string): Promise<boolean> {
    const ownedSessions = getDb()
      .select({ id: sessions.id })
      .from(sessions)
      .where(eq(sessions.userId, userId));
    const deleted = await getDb()
      .delete(sessionClips)
      .where(and(eq(sessionClips.id, id), inArray(sessionClips.sessionId, ownedSessions)))
      .returning({ id: sessionClips.id });
    return deleted.length > 0;
  }
}

let defaultRepository: DrizzleClipRepository | undefined;

export function getClipRepository(): ClipRepository {
  defaultRepository ??= new DrizzleClipRepository();
  return defaultRepository;
}
