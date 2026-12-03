import { computeServerHash, type HashableEvent } from '../lib/hash.js';
import type { AcousticMetrics, MotionSample } from '../db/schema.js';
import type { SessionFullRecord, SessionSummaryRecord, SessionWriteInput } from './repository.js';
import type { ApiSessionEvent, CreateSessionBody, UpdateSessionBody } from './schema.js';

export interface ApiSessionEventShape {
  id: string;
  occurredAt: string;
  durationSeconds: number;
  eventType: string;
  transcript: string | null;
  features: AcousticMetrics | null;
}

export interface ApiSessionSummaryShape {
  id: string;
  startedAt: string;
  endedAt: string;
  status: string;
  title: string | null;
  localHash: string | null;
  serverHash: string | null;
  updatedAt: string;
  eventCount: number;
}

export interface ApiSessionFullShape {
  id: string;
  startedAt: string;
  endedAt: string;
  status: string;
  title: string | null;
  localHash: string | null;
  serverHash: string | null;
  createdAt: string;
  updatedAt: string;
  motionSamples: MotionSample[];
  events: ApiSessionEventShape[];
}

function apiEvent(event: SessionFullRecord['events'][number], sessionStart: Date): ApiSessionEventShape {
  return {
    id: event.id,
    occurredAt: new Date(sessionStart.getTime() + event.startOffset * 1000).toISOString(),
    durationSeconds: event.endOffset - event.startOffset,
    eventType: event.eventType,
    transcript: event.transcript,
    features: event.acousticMetrics,
  };
}

export function toApiSummary(record: SessionSummaryRecord): ApiSessionSummaryShape {
  return {
    id: record.id,
    startedAt: record.startTime.toISOString(),
    endedAt: record.endTime.toISOString(),
    status: record.status,
    title: record.title,
    localHash: record.localHash,
    serverHash: record.serverHash,
    updatedAt: record.updatedAt.toISOString(),
    eventCount: record.eventCount,
  };
}

export function toApiSummaryFromFull(record: SessionFullRecord): ApiSessionSummaryShape {
  return {
    id: record.id,
    startedAt: record.startTime.toISOString(),
    endedAt: record.endTime.toISOString(),
    status: record.status,
    title: record.title,
    localHash: record.localHash,
    serverHash: record.serverHash,
    updatedAt: record.updatedAt.toISOString(),
    eventCount: record.events.length,
  };
}

export function toApiFull(record: SessionFullRecord): ApiSessionFullShape {
  return {
    id: record.id,
    startedAt: record.startTime.toISOString(),
    endedAt: record.endTime.toISOString(),
    status: record.status,
    title: record.title,
    localHash: record.localHash,
    serverHash: record.serverHash,
    createdAt: record.createdAt.toISOString(),
    updatedAt: record.updatedAt.toISOString(),
    motionSamples: record.motionSamples ?? [],
    events: record.events.map((event) => apiEvent(event, record.startTime)),
  };
}

function hashableEvent(event: ApiSessionEvent): HashableEvent {
  return {
    id: event.id,
    occurredAt: event.occurredAt,
    durationSeconds: event.durationSeconds,
    eventType: event.eventType,
    transcript: event.transcript ?? null,
    features: event.features ?? null,
  };
}

/**
 * Converts a validated wire body into repository input: event offsets from the
 * session start, monotonic indices, and the deterministic server hash.
 * `existingStatus` keeps the stored status when a PUT omits it.
 */
export function toWriteInput(
  body: CreateSessionBody | UpdateSessionBody,
  userId: string,
  existingStatus?: string,
): SessionWriteInput {
  const start = new Date(body.startedAt);
  const end = new Date(body.endedAt);
  const status = body.status ?? existingStatus ?? 'completed';
  const localHash = body.localHash ?? null;
  const title = body.title ?? null;

  const events = body.events.map((event, index) => {
    const occurredAtMs = Date.parse(event.occurredAt);
    const startOffset = (occurredAtMs - start.getTime()) / 1000;
    return {
      id: event.id,
      eventIndex: index,
      startOffset,
      endOffset: startOffset + event.durationSeconds,
      eventType: event.eventType,
      transcript: event.transcript ?? null,
      acousticMetrics: event.features ?? null,
    };
  });

  const serverHash = computeServerHash({
    startedAt: body.startedAt,
    endedAt: body.endedAt,
    status,
    title,
    localHash,
    motionSamples: body.motionSamples ?? [],
    events: body.events.map(hashableEvent),
  });

  return {
    id: body.id,
    userId,
    startTime: start,
    endTime: end,
    title,
    status,
    motionSamples: body.motionSamples ?? null,
    localHash,
    serverHash,
    events,
  };
}
