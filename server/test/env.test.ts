import { describe, expect, it } from 'vitest';
import { getS3Config, getSmtpConfig, parseEnv } from '../src/config/env.js';

const minimal = {
  DATABASE_URL: 'postgres://localhost:5432/sleep_tight',
  JWT_SECRET: 'a'.repeat(32),
  APPLE_BUNDLE_ID: 'com.julimuli1997.SleepTracker',
};

describe('parseEnv', () => {
  it('applies documented defaults', () => {
    const env = parseEnv(minimal);
    expect(env.NODE_ENV).toBe('development');
    expect(env.PORT).toBe(3000);
    expect(env.ACCESS_TOKEN_TTL_SECONDS).toBe(900);
    expect(env.REFRESH_TOKEN_TTL_DAYS).toBe(30);
    expect(env.PASSWORD_RESET_TTL_MINUTES).toBe(15);
    expect(env.APPLE_ISSUER).toBe('https://appleid.apple.com');
    expect(env.APPLE_JWKS_URL).toBe('https://appleid.apple.com/auth/keys');
    expect(env.DATABASE_POOL_MAX).toBe(10);
    expect(env.TRUST_PROXY).toBe(false);
    expect(env.ANALYSIS_PROVIDER).toBe('stub');
    expect(env.ANALYSIS_MODEL).toBe('stub-sleep-v1');
    expect(env.ANALYSIS_TIMEOUT_MS).toBe(60_000);
  });

  it('requires ANALYSIS_BASE_URL when the openai provider is selected', () => {
    expect(() => parseEnv({ ...minimal, ANALYSIS_PROVIDER: 'openai' })).toThrow(
      /ANALYSIS_BASE_URL is required when ANALYSIS_PROVIDER=openai/,
    );
  });

  it('accepts openai with an optional API key for a local server', () => {
    const env = parseEnv({
      ...minimal,
      ANALYSIS_PROVIDER: 'openai',
      ANALYSIS_BASE_URL: 'http://127.0.0.1:11434/v1',
      ANALYSIS_MODEL: 'llama3.2',
    });
    expect(env.ANALYSIS_API_KEY).toBeUndefined();
    expect(env.ANALYSIS_MODEL).toBe('llama3.2');
  });

  it('fails fast when DATABASE_URL is missing', () => {
    expect(() =>
      parseEnv({
        JWT_SECRET: minimal.JWT_SECRET,
        APPLE_BUNDLE_ID: minimal.APPLE_BUNDLE_ID,
      }),
    ).toThrow(/DATABASE_URL/);
  });

  it('rejects a JWT secret shorter than 32 characters', () => {
    expect(() => parseEnv({ ...minimal, JWT_SECRET: 'short' })).toThrow(
      /JWT_SECRET must be at least 32 characters/,
    );
  });

  it('rejects a non-numeric PORT with the field name in the message', () => {
    expect(() => parseEnv({ ...minimal, PORT: 'not-a-port' })).toThrow(/PORT/);
  });

  it('requires the whole S3 group once one variable is set', () => {
    expect(() => parseEnv({ ...minimal, AWS_REGION: 'eu-central-1' })).toThrow(
      /AWS_ACCESS_KEY_ID is required when any AWS S3 variable is set/,
    );
  });

  it('requires SMTP_HOST and SMTP_PASS for SMTP credentials', () => {
    expect(() => parseEnv({ ...minimal, SMTP_USER: 'mailer' })).toThrow(/SMTP_PASS/);
    expect(() => parseEnv({ ...minimal, SMTP_USER: 'mailer', SMTP_PASS: 'secret' })).toThrow(
      /SMTP_HOST/,
    );
  });

  it('coerces boolean strings', () => {
    const env = parseEnv({ ...minimal, DATABASE_SSL: 'true', TRUST_PROXY: '1' });
    expect(env.DATABASE_SSL).toBe(true);
    expect(env.TRUST_PROXY).toBe(true);
  });

  it('reads an optional database CA for verified TLS', () => {
    const env = parseEnv({ ...minimal, DATABASE_SSL: 'true', DATABASE_SSL_CA: '-----BEGIN CERTIFICATE-----' });
    expect(env.DATABASE_SSL_CA).toBe('-----BEGIN CERTIFICATE-----');
  });

  it.each([
    'secret',
    `dev-only-${'a'.repeat(32)}`,
    `change-me-${'a'.repeat(32)}`,
    `replace-me-${'a'.repeat(32)}`,
  ])('rejects the placeholder JWT secret %s outside tests', (placeholder) => {
    expect(() => parseEnv({ ...minimal, JWT_SECRET: placeholder })).toThrow(
      /JWT_SECRET must not be a placeholder value/,
    );
  });

  it('accepts a random secret that merely contains the word "secret"', () => {
    const env = parseEnv({
      ...minimal,
      JWT_SECRET: `${'a'.repeat(20)}secret${'b'.repeat(20)}`,
    });
    expect(env.JWT_SECRET).toContain('secret');
  });

  it('allows a test environment secret that contains "secret"', () => {
    const env = parseEnv({
      ...minimal,
      NODE_ENV: 'test',
      JWT_SECRET: 'test-secret-0123456789abcdef0123456789abcdef',
    });
    expect(env.NODE_ENV).toBe('test');
  });

  it('treats a blank APP_BASE_URL as unset and applies the development default', () => {
    const env = parseEnv({ ...minimal, APP_BASE_URL: '' });
    expect(env.APP_BASE_URL).toBe('http://localhost:3000');
  });

  it('requires an explicit https APP_BASE_URL in production', () => {
    // The development default must not carry reset links in production.
    expect(() => parseEnv({ ...minimal, NODE_ENV: 'production' })).toThrow(
      /APP_BASE_URL must be an explicit https:\/\/ URL in production/,
    );
    expect(() =>
      parseEnv({ ...minimal, NODE_ENV: 'production', APP_BASE_URL: 'http://api.sleep-tight.app' }),
    ).toThrow(/APP_BASE_URL must be an explicit https:\/\/ URL in production/);
  });

  it('accepts an https APP_BASE_URL in production', () => {
    const env = parseEnv({
      ...minimal,
      NODE_ENV: 'production',
      APP_BASE_URL: 'https://api.sleep-tight.app',
    });
    expect(env.APP_BASE_URL).toBe('https://api.sleep-tight.app');
  });
});

describe('feature config helpers', () => {
  it('returns null for S3 when the group is absent', () => {
    expect(getS3Config(parseEnv(minimal))).toBeNull();
  });

  it('returns a complete S3 config', () => {
    const config = getS3Config(
      parseEnv({
        ...minimal,
        AWS_REGION: 'eu-central-1',
        AWS_ACCESS_KEY_ID: 'key',
        AWS_SECRET_ACCESS_KEY: 'secret',
        AWS_BUCKET_NAME: 'sleep-tight-clips-test',
        AWS_S3_FORCE_PATH_STYLE: 'true',
      }),
    );
    expect(config).not.toBeNull();
    expect(config?.bucket).toBe('sleep-tight-clips-test');
    expect(config?.forcePathStyle).toBe(true);
  });

  it('returns null for SMTP without a host', () => {
    expect(getSmtpConfig(parseEnv(minimal))).toBeNull();
  });

  it('returns SMTP auth when user and password are configured', () => {
    const smtp = getSmtpConfig(
      parseEnv({
        ...minimal,
        SMTP_HOST: 'smtp.example.com',
        SMTP_USER: 'mailer',
        SMTP_PASS: 'secret',
      }),
    );
    expect(smtp).toEqual({
      host: 'smtp.example.com',
      port: 587,
      secure: false,
      auth: { user: 'mailer', pass: 'secret' },
    });
  });
});
