import { createHash } from 'node:crypto';

export interface HashableEvent {
  id: string;
  occurredAt: string;
  durationSeconds: number;
  eventType: string;
  transcript: string | null;
  features: HashableFeatures | null;
}

export interface HashableFeatures {
  duration_seconds: number;
  sample_rate: number;
  peak_dbfs: number;
  rms_dbfs: number;
  zcr_per_second: number;
  spectral_centroid_hz: number;
  band_energy_db: Record<string, number>;
}

export interface HashableSession {
  startedAt: string;
  endedAt: string;
  status: string;
  title: string | null;
  localHash: string | null;
  motionSamples: Array<{
    id: string;
    timestamp: string;
    accX: number;
    accY: number;
    accZ: number;
  }>;
  events: HashableEvent[];
}

function canonicalFeatures(features: HashableFeatures | null): HashableFeatures | null {
  if (features === null) return null;
  const bands: Record<string, number> = {};
  for (const key of Object.keys(features.band_energy_db).sort()) {
    const value = features.band_energy_db[key];
    if (value !== undefined) bands[key] = value;
  }
  return {
    duration_seconds: features.duration_seconds,
    sample_rate: features.sample_rate,
    peak_dbfs: features.peak_dbfs,
    rms_dbfs: features.rms_dbfs,
    zcr_per_second: features.zcr_per_second,
    spectral_centroid_hz: features.spectral_centroid_hz,
    band_energy_db: bands,
  };
}

/**
 * `serverHash` = SHA-256 of the normalized session content. Event order is the
 * sorted order the route validated; every object is rebuilt here in a fixed key
 * order so the same night always produces the same hash.
 */
export function computeServerHash(session: HashableSession): string {
  const normalized = {
    startedAt: session.startedAt,
    endedAt: session.endedAt,
    status: session.status,
    title: session.title,
    localHash: session.localHash,
    motionSamples: session.motionSamples.map((sample) => ({
      id: sample.id,
      timestamp: sample.timestamp,
      accX: sample.accX,
      accY: sample.accY,
      accZ: sample.accZ,
    })),
    events: session.events.map((event) => ({
      id: event.id,
      occurredAt: event.occurredAt,
      durationSeconds: event.durationSeconds,
      eventType: event.eventType,
      transcript: event.transcript,
      features: canonicalFeatures(event.features),
    })),
  };
  return createHash('sha256').update(JSON.stringify(normalized)).digest('hex');
}

export function sha256Hex(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}
