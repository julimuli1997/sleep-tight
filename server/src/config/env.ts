import { z } from 'zod';

const booleanString = z
  .enum(['true', 'false', '1', '0'])
  .transform((value) => value === 'true' || value === '1');

/**
 * Compose and `.env` files commonly carry `KEY=` for unset optional values.
 * Treat a blank string as absent so one copied template does not fail the
 * all-or-nothing AWS/SMTP validation.
 */
const optionalString = z.preprocess(
  (value) => (typeof value === 'string' && value.trim() === '' ? undefined : value),
  z.string().min(1).optional(),
);

const optionalUrl = z.preprocess(
  (value) => (typeof value === 'string' && value.trim() === '' ? undefined : value),
  z.string().url().optional(),
);

/**
 * Every environment variable the service reads. Optional AWS/SMTP groups are
 * validated as a group below: either all credentials for a feature are present,
 * or the feature stays disabled. That keeps `docker compose up` working without
 * a bucket or a mail server.
 */
export const envSchema = z
  .object({
    NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
    PORT: z.coerce.number().int().positive().max(65_535).default(3000),
    LOG_LEVEL: z.enum(['fatal', 'error', 'warn', 'info', 'debug', 'trace']).default('info'),

    DATABASE_URL: z.string().min(1, 'DATABASE_URL is required'),
    DATABASE_POOL_MAX: z.coerce.number().int().positive().max(100).default(10),
    DATABASE_SSL: booleanString.default(false),
    /** PEM-encoded CA used when DATABASE_SSL is true. Verified TLS only. */
    DATABASE_SSL_CA: optionalString,

    JWT_SECRET: z.string().min(32, 'JWT_SECRET must be at least 32 characters'),
    JWT_ISSUER: z.string().min(1).default('sleep-tight'),
    JWT_AUDIENCE: z.string().min(1).default('sleep-tight-ios'),
    ACCESS_TOKEN_TTL_SECONDS: z.coerce.number().int().positive().default(15 * 60),
    REFRESH_TOKEN_TTL_DAYS: z.coerce.number().int().positive().default(30),
    PASSWORD_RESET_TTL_MINUTES: z.coerce.number().int().positive().default(15),

    APPLE_BUNDLE_ID: z.string().min(1, 'APPLE_BUNDLE_ID is required'),
    APPLE_ISSUER: z.string().url().default('https://appleid.apple.com'),
    APPLE_JWKS_URL: z.string().url().default('https://appleid.apple.com/auth/keys'),

    /** Backend analysis. `stub` is deterministic and makes no network calls. */
    ANALYSIS_PROVIDER: z.enum(['stub', 'openai']).default('stub'),
    ANALYSIS_MODEL: z.string().min(1).default('stub-sleep-v1'),
    ANALYSIS_BASE_URL: optionalUrl,
    ANALYSIS_API_KEY: optionalString,
    ANALYSIS_TIMEOUT_MS: z.coerce.number().int().positive().max(300_000).default(60_000),
    /** Some OpenAI-compatible servers reject response_format; set false for those. */
    ANALYSIS_JSON_MODE: booleanString.default(true),

    AWS_REGION: optionalString,
    AWS_ACCESS_KEY_ID: optionalString,
    AWS_SECRET_ACCESS_KEY: optionalString,
    AWS_BUCKET_NAME: optionalString,
    AWS_ENDPOINT_URL_S3: optionalUrl,
    AWS_S3_FORCE_PATH_STYLE: booleanString.default(false),

    SMTP_HOST: optionalString,
    SMTP_PORT: z.coerce.number().int().positive().max(65_535).default(587),
    SMTP_USER: optionalString,
    SMTP_PASS: optionalString,
    SMTP_FROM: z.string().min(1).default('Sleep Tight <no-reply@sleep-tight.app>'),
    SMTP_SECURE: booleanString.default(false),

    SENTRY_DSN: optionalUrl,
    APP_BASE_URL: z.preprocess(
      (value) => (typeof value === 'string' && value.trim() === '' ? undefined : value),
      z.string().url().default('http://localhost:3000'),
    ),
    CORS_ORIGINS: z.string().default(''),
    TRUST_PROXY: booleanString.default(false),
  })
  .superRefine((value, ctx) => {
    const s3Keys = ['AWS_REGION', 'AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_BUCKET_NAME'] as const;
    const present = s3Keys.filter((key) => value[key] !== undefined);
    if (present.length > 0 && present.length < s3Keys.length) {
      for (const key of s3Keys) {
        if (value[key] === undefined) {
          ctx.addIssue({
            code: 'custom',
            path: [key],
            message: `${key} is required when any AWS S3 variable is set`,
          });
        }
      }
    }

    if (value.SMTP_USER !== undefined && value.SMTP_PASS === undefined) {
      ctx.addIssue({ code: 'custom', path: ['SMTP_PASS'], message: 'SMTP_PASS is required when SMTP_USER is set' });
    }
    if (value.SMTP_PASS !== undefined && value.SMTP_USER === undefined) {
      ctx.addIssue({ code: 'custom', path: ['SMTP_USER'], message: 'SMTP_USER is required when SMTP_PASS is set' });
    }
    if ((value.SMTP_USER !== undefined || value.SMTP_PASS !== undefined) && value.SMTP_HOST === undefined) {
      ctx.addIssue({ code: 'custom', path: ['SMTP_HOST'], message: 'SMTP_HOST is required when SMTP credentials are set' });
    }

    if (value.ANALYSIS_PROVIDER === 'openai' && value.ANALYSIS_BASE_URL === undefined) {
      ctx.addIssue({
        code: 'custom',
        path: ['ANALYSIS_BASE_URL'],
        message: 'ANALYSIS_BASE_URL is required when ANALYSIS_PROVIDER=openai',
      });
    }

    // Password-reset links are built from APP_BASE_URL. In production the
    // development default (or any cleartext URL) would send reset tokens to
    // the wrong host, so an explicit https:// URL is required.
    if (value.NODE_ENV === 'production' && !value.APP_BASE_URL.startsWith('https://')) {
      ctx.addIssue({
        code: 'custom',
        path: ['APP_BASE_URL'],
        message: 'APP_BASE_URL must be an explicit https:// URL in production',
      });
    }

    // Placeholder secrets from templates must never reach a real environment.
    // Exact/prefix only: a random secret may legitimately contain "secret".
    if (value.NODE_ENV !== 'test') {
      const secret = value.JWT_SECRET.trim().toLowerCase();
      const isPlaceholder =
        secret === 'secret' ||
        ['dev-only', 'change-me', 'replace-me'].some((prefix) => secret.startsWith(prefix));
      if (isPlaceholder) {
        ctx.addIssue({
          code: 'custom',
          path: ['JWT_SECRET'],
          message: 'JWT_SECRET must not be a placeholder value',
        });
      }
    }
  });

export type Env = z.infer<typeof envSchema>;

/**
 * Parse and validate an environment record. Pure so tests can exercise the
 * failure messages without mutating `process.env`.
 */
export function parseEnv(raw: NodeJS.ProcessEnv = process.env): Env {
  const result = envSchema.safeParse(raw);
  if (!result.success) {
    const lines = result.error.issues.map((issue) => {
      const path = issue.path.length > 0 ? issue.path.join('.') : '(root)';
      return `  - ${path}: ${issue.message}`;
    });
    throw new Error(`Invalid environment configuration:\n${lines.join('\n')}`);
  }
  return result.data;
}

/** Validated environment for the running process. Fails fast at import time. */
export const env: Env = parseEnv();

export interface S3Config {
  region: string;
  accessKeyId: string;
  secretAccessKey: string;
  bucket: string;
  endpoint?: string;
  forcePathStyle: boolean;
}

export function getS3Config(config: Env = env): S3Config | null {
  if (
    config.AWS_REGION === undefined ||
    config.AWS_ACCESS_KEY_ID === undefined ||
    config.AWS_SECRET_ACCESS_KEY === undefined ||
    config.AWS_BUCKET_NAME === undefined
  ) {
    return null;
  }
  return {
    region: config.AWS_REGION,
    accessKeyId: config.AWS_ACCESS_KEY_ID,
    secretAccessKey: config.AWS_SECRET_ACCESS_KEY,
    bucket: config.AWS_BUCKET_NAME,
    forcePathStyle: config.AWS_S3_FORCE_PATH_STYLE,
    ...(config.AWS_ENDPOINT_URL_S3 !== undefined ? { endpoint: config.AWS_ENDPOINT_URL_S3 } : {}),
  };
}

export function getSmtpConfig(config: Env = env): {
  host: string;
  port: number;
  secure: boolean;
  auth?: { user: string; pass: string };
} | null {
  if (config.SMTP_HOST === undefined) return null;
  if (config.SMTP_USER !== undefined && config.SMTP_PASS !== undefined) {
    return {
      host: config.SMTP_HOST,
      port: config.SMTP_PORT,
      secure: config.SMTP_SECURE,
      auth: { user: config.SMTP_USER, pass: config.SMTP_PASS },
    };
  }
  return { host: config.SMTP_HOST, port: config.SMTP_PORT, secure: config.SMTP_SECURE };
}
