import type { Env } from '../config/env.js';
import { AppError } from '../lib/errors.js';
import { providerAnalysisSchema, type AnalysisResultInput } from './schema.js';

export interface AnalysisProvider {
  analyze(input: {
    payload: Record<string, unknown>;
    sessionId: string;
  }): Promise<AnalysisResultInput>;
}

function providerError(): AppError {
  return new AppError(
    502,
    'analysis_provider_error',
    'The analysis provider could not produce a valid result.',
  );
}

/** Deterministic, offline, free. The default so tests and demos cost nothing. */
class StubAnalysisProvider implements AnalysisProvider {
  private readonly model: string;

  constructor(model: string) {
    this.model = model;
  }

  async analyze(): Promise<AnalysisResultInput> {
    const base: AnalysisResultInput = {
      summary: 'Stub analysis for testing. No audio was sent to a real provider.',
      qualityScore: 6,
      confidence: 0.4,
      findings: [
        {
          label: 'stub',
          detail: 'Deterministic test result from the backend stub provider.',
          confidence: 0.4,
          eventIDs: [],
        },
      ],
      recommendations: ['This is a test analysis. Configure a real provider for a real result.'],
      model: this.model,
      createdAt: new Date().toISOString(),
      rawReply: '',
    };
    return {
      ...base,
      rawReply: JSON.stringify({
        summary: base.summary,
        qualityScore: base.qualityScore,
        confidence: base.confidence,
        findings: base.findings,
        recommendations: base.recommendations,
      }),
    };
  }
}

const SYSTEM_PROMPT = [
  'You are a sleep-analysis assistant. Return one JSON object and nothing else.',
  'The object must use exactly these camelCase keys:',
  'summary (string), qualityScore (integer 0-10), confidence (number 0-1),',
  'findings (array of {label, detail, confidence, eventIDs}),',
  'recommendations (array of strings).',
  'Do not add keys. Do not use markdown fences. eventIDs must contain integers',
  'referring to the event indexes in the supplied payload.',
].join(' ');

class OpenAICompatibleProvider implements AnalysisProvider {
  private readonly config: Env;

  constructor(config: Env) {
    this.config = config;
  }

  async analyze(input: {
    payload: Record<string, unknown>;
    sessionId: string;
  }): Promise<AnalysisResultInput> {
    const baseURL = this.config.ANALYSIS_BASE_URL;
    if (baseURL === undefined) throw providerError();

    let urlString = baseURL;
    while (urlString.endsWith('/')) urlString = urlString.slice(0, -1);
    const url = `${urlString}/chat/completions`;

    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      Accept: 'application/json',
    };
    if (this.config.ANALYSIS_API_KEY !== undefined) {
      headers.Authorization = `Bearer ${this.config.ANALYSIS_API_KEY}`;
    }

    const body: Record<string, unknown> = {
      model: this.config.ANALYSIS_MODEL,
      temperature: 0.2,
      messages: [
        { role: 'system', content: SYSTEM_PROMPT },
        { role: 'user', content: JSON.stringify(input.payload) },
      ],
    };
    if (this.config.ANALYSIS_JSON_MODE) {
      body.response_format = { type: 'json_object' };
    }

    let response: Response;
    try {
      response = await fetch(url, {
        method: 'POST',
        headers,
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(this.config.ANALYSIS_TIMEOUT_MS),
      });
    } catch {
      throw providerError();
    }

    if (!response.ok) throw providerError();

    let content: string;
    try {
      const data = (await response.json()) as {
        choices?: Array<{ message?: { content?: unknown } }>;
      };
      const raw = data.choices?.[0]?.message?.content;
      if (typeof raw !== 'string') throw providerError();
      content = raw.trim();
    } catch {
      throw providerError();
    }

    const json = stripFences(content);
    let parsed: unknown;
    try {
      parsed = JSON.parse(json);
    } catch {
      throw providerError();
    }

    const result = providerAnalysisSchema.safeParse(parsed);
    if (!result.success) throw providerError();
    return {
      ...result.data,
      model: this.config.ANALYSIS_MODEL,
      createdAt: new Date().toISOString(),
      rawReply: content.slice(0, 4_000),
    };
  }
}

/** Models like to wrap JSON in fences even when told not to. */
function stripFences(raw: string): string {
  let text = raw.trim();
  if (text.startsWith('```')) {
    const firstBreak = text.indexOf('\n');
    if (firstBreak >= 0) text = text.slice(firstBreak + 1);
    if (text.endsWith('```')) text = text.slice(0, -3);
  }
  return text.trim();
}

export function createAnalysisProvider(config: Env): AnalysisProvider {
  return config.ANALYSIS_PROVIDER === 'stub'
    ? new StubAnalysisProvider(config.ANALYSIS_MODEL)
    : new OpenAICompatibleProvider(config);
}
