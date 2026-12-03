import { z } from 'zod';

const isoDatetime = z.iso.datetime({ offset: true });

const findingSchema = z.strictObject({
  label: z.string(),
  detail: z.string(),
  confidence: z.number().min(0).max(1),
  eventIDs: z.array(z.number().int()),
  localEventIDs: z.array(z.uuid()).optional(),
});

/** The subset a provider is asked to return. Storage metadata is added by us. */
export const providerAnalysisSchema = z.strictObject({
  summary: z.string().max(20_000),
  qualityScore: z.number().int().min(0).max(10),
  confidence: z.number().min(0).max(1),
  findings: z.array(findingSchema),
  recommendations: z.array(z.string()),
});

/** Closed shape of the on-device `SessionAnalysis` (camelCase on the wire). */
export const analysisResultSchema = z.strictObject({
  summary: z.string().max(20_000),
  qualityScore: z.number().int().min(0).max(10),
  confidence: z.number().min(0).max(1),
  findings: z.array(findingSchema),
  recommendations: z.array(z.string()),
  model: z.string().max(200),
  createdAt: isoDatetime,
  rawReply: z.string().max(4_000),
});

export const storeAnalysisBodySchema = z.strictObject({
  payload: z.record(z.string(), z.unknown()),
  result: analysisResultSchema,
  modelUsed: z.string().max(200).optional(),
  confidence: z.number().min(0).max(1).optional(),
});

export const analyzeBodySchema = z.strictObject({
  payload: z.record(z.string(), z.unknown()),
});

export const analysisSessionIdSchema = z.uuid();

export type AnalysisResultInput = z.infer<typeof analysisResultSchema>;
export type ProviderAnalysisInput = z.infer<typeof providerAnalysisSchema>;
export type StoreAnalysisBody = z.infer<typeof storeAnalysisBodySchema>;
