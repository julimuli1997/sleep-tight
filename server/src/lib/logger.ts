import pino, { type Logger } from 'pino';
import { env } from '../config/env.js';

/**
 * Structured JSON logs. Secrets are censored at the logger so a stray
 * `logger.info({ body })` cannot leak a password or a token.
 */
export const logger: Logger = pino({
  level: env.LOG_LEVEL,
  base: { service: 'sleep-tight-server', env: env.NODE_ENV },
  redact: {
    paths: [
      'req.headers.authorization',
      'req.headers.cookie',
      'req.body.token',
      'req.body.refreshToken',
      'password',
      '*.password',
      'passwordHash',
      '*.passwordHash',
      'token',
      '*.token',
      'tokenHash',
      '*.tokenHash',
      'refreshToken',
      '*.refreshToken',
      'identityToken',
      '*.identityToken',
      'resetUrl',
      '*.resetUrl',
      'authorization',
      '*.authorization',
    ],
    censor: '[redacted]',
  },
  ...(env.NODE_ENV === 'development'
    ? { transport: { target: 'pino-pretty', options: { colorize: true, translateTime: 'SYS:standard' } } }
    : {}),
});

export type { Logger };
