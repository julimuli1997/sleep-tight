import { afterEach, describe, expect, it, vi } from 'vitest';
import { createAnalysisProvider } from '../src/analysis/provider.js';
import { AppError } from '../src/lib/errors.js';
import { testEnv } from './fakes.js';

const openAI = testEnv({
  ANALYSIS_PROVIDER: 'openai',
  ANALYSIS_BASE_URL: 'http://provider.test/v1',
  ANALYSIS_MODEL: 'test-model',
});

function providerReply(payload: Record<string, unknown>): Response {
  const content = JSON.stringify(payload);
  return new Response(
    JSON.stringify({ choices: [{ message: { content } }] }),
    { status: 200, headers: { 'Content-Type': 'application/json' } },
  );
}

const validPayload = {
  summary: 'A quiet night.',
  qualityScore: 7,
  confidence: 0.8,
  findings: [
    {
      label: 'snore',
      detail: 'One short episode.',
      confidence: 0.7,
      eventIDs: [1],
    },
  ],
  recommendations: ['Keep the room cool.'],
};

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('OpenAI-compatible provider result validation', () => {
  it('enriches a valid provider JSON with model, createdAt and rawReply', async () => {
    const fetchMock = vi.fn().mockResolvedValue(providerReply(validPayload));
    vi.stubGlobal('fetch', fetchMock);

    const provider = createAnalysisProvider(openAI);
    const result = await provider.analyze({ payload: { events: [] }, sessionId: 'session-1' });

    expect(result.summary).toBe(validPayload.summary);
    expect(result.qualityScore).toBe(7);
    expect(result.findings).toEqual(validPayload.findings);
    expect(result.model).toBe('test-model');
    expect(Number.isNaN(Date.parse(result.createdAt))).toBe(false);
    expect(result.rawReply).toBe(JSON.stringify(validPayload));

    const init = fetchMock.mock.calls[0]?.[1] as RequestInit;
    const body = JSON.parse(init.body as string) as Record<string, unknown>;
    expect(body.response_format).toEqual({ type: 'json_object' });
  });

  it('rejects an extra key with 502', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn().mockResolvedValue(providerReply({ ...validPayload, extra: true })),
    );

    await expect(
      createAnalysisProvider(openAI).analyze({ payload: {}, sessionId: 'session-1' }),
    ).rejects.toMatchObject({ status: 502, code: 'analysis_provider_error' });
  });

  it('rejects a missing key with 502', async () => {
    const missing = {
      qualityScore: validPayload.qualityScore,
      confidence: validPayload.confidence,
      findings: validPayload.findings,
      recommendations: validPayload.recommendations,
    };
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue(providerReply(missing)));

    await expect(
      createAnalysisProvider(openAI).analyze({ payload: {}, sessionId: 'session-1' }),
    ).rejects.toBeInstanceOf(AppError);
  });

  it('omits response_format when ANALYSIS_JSON_MODE is false', async () => {
    const fetchMock = vi.fn().mockResolvedValue(providerReply(validPayload));
    vi.stubGlobal('fetch', fetchMock);

    const provider = createAnalysisProvider(testEnv({
      ANALYSIS_PROVIDER: 'openai',
      ANALYSIS_BASE_URL: 'http://provider.test/v1',
      ANALYSIS_MODEL: 'test-model',
      ANALYSIS_JSON_MODE: 'false',
    }));
    await provider.analyze({ payload: {}, sessionId: 'session-1' });

    const init = fetchMock.mock.calls[0]?.[1] as RequestInit;
    const body = JSON.parse(init.body as string) as Record<string, unknown>;
    expect(body.response_format).toBeUndefined();
  });
});
