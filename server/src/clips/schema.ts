import { z } from 'zod';

export const presignClipBodySchema = z.strictObject({
  eventId: z.uuid(),
  fileSize: z.number().int().min(1).max(512_000),
  duration: z.number().min(0).max(3_600).optional(),
  fileHash: z.string().regex(/^[0-9a-fA-F]{64}$/, 'fileHash must be 64 hex characters'),
});

export const clipIdSchema = z.uuid();

export type PresignClipBody = z.infer<typeof presignClipBodySchema>;
