import { z } from 'zod';

const isoDatetime = z.iso.datetime({ offset: true });

const featureSchema = z.strictObject({
  duration_seconds: z.number().min(0),
  sample_rate: z.number().positive(),
  peak_dbfs: z.number(),
  rms_dbfs: z.number(),
  zcr_per_second: z.number().min(0),
  spectral_centroid_hz: z.number().min(0),
  band_energy_db: z.record(z.string(), z.number()),
});

const sessionEventSchema = z.strictObject({
  id: z.uuid(),
  occurredAt: isoDatetime,
  durationSeconds: z.number().int().min(0).max(3_600),
  eventType: z.string().min(1).max(100),
  transcript: z.string().max(20_000).optional(),
  features: featureSchema.optional(),
});

const motionSampleSchema = z.strictObject({
  id: z.uuid(),
  timestamp: isoDatetime,
  accX: z.number(),
  accY: z.number(),
  accZ: z.number(),
});

const sessionBaseSchema = z.strictObject({
  id: z.uuid(),
  startedAt: isoDatetime,
  endedAt: isoDatetime,
  status: z.string().min(1).max(50).optional(),
  title: z.string().max(200).optional(),
  localHash: z.string().min(1).max(128).optional(),
  motionSamples: z.array(motionSampleSchema).max(50_000).optional(),
  events: z.array(sessionEventSchema).max(10_000),
});

function validateSessionPayload(
  value: {
    startedAt: string;
    endedAt: string;
    events: Array<{ id: string; occurredAt: string; durationSeconds: number }>;
  },
  ctx: z.RefinementCtx,
): void {
  const start = Date.parse(value.startedAt);
  const end = Date.parse(value.endedAt);

  if (Number.isNaN(start) || Number.isNaN(end)) return;

  if (end < start) {
    ctx.addIssue({
      code: 'custom',
      path: ['endedAt'],
      message: 'endedAt must be greater than or equal to startedAt',
    });
    return;
  }

  const seen = new Set<string>();
  let previous = Number.NEGATIVE_INFINITY;

  value.events.forEach((event, index) => {
    const occurredAt = Date.parse(event.occurredAt);

    if (seen.has(event.id)) {
      ctx.addIssue({
        code: 'custom',
        path: ['events', index, 'id'],
        message: 'Event ids must be unique',
      });
    }
    seen.add(event.id);

    if (occurredAt < previous) {
      ctx.addIssue({
        code: 'custom',
        path: ['events', index, 'occurredAt'],
        message: 'Events must be sorted by occurredAt',
      });
    }
    previous = occurredAt;

    if (occurredAt < start || occurredAt > end) {
      ctx.addIssue({
        code: 'custom',
        path: ['events', index, 'occurredAt'],
        message: 'occurredAt must be inside the session time range',
      });
    }

    if (occurredAt + event.durationSeconds * 1000 > end) {
      ctx.addIssue({
        code: 'custom',
        path: ['events', index, 'durationSeconds'],
        message: 'Event must end at or before endedAt',
      });
    }
  });
}

export const createSessionBodySchema = sessionBaseSchema.superRefine(validateSessionPayload);

export const updateSessionBodySchema = sessionBaseSchema
  .extend({ baseUpdatedAt: isoDatetime })
  .superRefine(validateSessionPayload);

export const listSessionsQuerySchema = z.object({
  since: isoDatetime.optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
  offset: z.coerce.number().int().min(0).default(0),
});

export const sessionIdSchema = z.uuid();

export type CreateSessionBody = z.infer<typeof createSessionBodySchema>;
export type UpdateSessionBody = z.infer<typeof updateSessionBodySchema>;
export type ListSessionsQuery = z.infer<typeof listSessionsQuerySchema>;
export type ApiSessionEvent = z.infer<typeof sessionEventSchema>;
export type ApiSessionFeatures = z.infer<typeof featureSchema>;
export type ApiMotionSample = z.infer<typeof motionSampleSchema>;
