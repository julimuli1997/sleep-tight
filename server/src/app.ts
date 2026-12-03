import { randomUUID } from 'node:crypto';
import express, { type ErrorRequestHandler, type Express, type Request } from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { pinoHttp } from 'pino-http';
import { sql } from 'drizzle-orm';
import { HeadBucketCommand, S3Client } from '@aws-sdk/client-s3';
import { env, getS3Config, type Env } from './config/env.js';
import { logger as defaultLogger, type Logger } from './lib/logger.js';
import {
  AppError,
  HTTP_STATUS,
  NotFoundError,
  ValidationError,
  isAppError,
  isBodyParseError,
  isPayloadTooLargeError,
} from './lib/errors.js';
import {
  createRateLimitStore,
  type RateLimitStore,
} from './lib/rate-limit.js';
import { createHealthRouter, type HealthCheck } from './health.js';
import { getDb } from './db/client.js';
import { createAppleVerifier, type AppleVerifier } from './auth/apple.js';
import { createMailer, type Mailer } from './auth/mailer.js';
import { getAuthRepository } from './auth/repository.drizzle.js';
import type { AuthRepository } from './auth/repository.js';
import { getSessionRepository } from './sessions/repository.drizzle.js';
import type { SessionRepository } from './sessions/repository.js';
import { getClipRepository } from './clips/repository.drizzle.js';
import type { ClipRepository } from './clips/repository.js';
import { getAnalysisRepository } from './analysis/repository.drizzle.js';
import type { AnalysisRepository } from './analysis/repository.js';
import { createAnalysisProvider, type AnalysisProvider } from './analysis/provider.js';
import { createObjectStorage, type ObjectStorage } from './storage/object-storage.js';
import { createV1Router } from './routes/v1.js';

export interface AppDeps {
  env?: Env;
  logger?: Logger;
  authRepository?: AuthRepository;
  sessionRepository?: SessionRepository;
  clipRepository?: ClipRepository;
  analysisRepository?: AnalysisRepository;
  analysisProvider?: AnalysisProvider;
  /** Explicit null disables storage without reading the environment. */
  objectStorage?: ObjectStorage | null;
  appleVerifier?: AppleVerifier;
  mailer?: Mailer;
  rateLimitStore?: RateLimitStore;
  databaseCheck?: HealthCheck;
  /** Omit to derive from the environment: no bucket configured means "not critical". */
  s3Check?: HealthCheck;
}

type RequestWithId = Request & { id?: string };

function requestIdOf(req: Request): string | undefined {
  const id = (req as RequestWithId).id;
  return typeof id === 'string' ? id : undefined;
}

function defaultDatabaseCheck(): Promise<void> {
  return getDb()
    .execute(sql`select 1`)
    .then(() => undefined);
}

function defaultS3Check(config: Env): HealthCheck | undefined {
  const s3 = getS3Config(config);
  if (s3 === null) return undefined;

  return async () => {
    const client = new S3Client({
      region: s3.region,
      credentials: {
        accessKeyId: s3.accessKeyId,
        secretAccessKey: s3.secretAccessKey,
      },
      ...(s3.endpoint !== undefined ? { endpoint: s3.endpoint } : {}),
      forcePathStyle: s3.forcePathStyle,
    });
    try {
      await client.send(
        new HeadBucketCommand({ Bucket: s3.bucket }),
        { abortSignal: AbortSignal.timeout(2_000) },
      );
    } finally {
      client.destroy();
    }
  };
}

function corsOrigin(config: Env): true | string[] | false {
  const origins = config.CORS_ORIGINS.split(',')
    .map((origin) => origin.trim())
    .filter((origin) => origin.length > 0);
  // Native clients send no Origin header, so CORS does not affect them. An
  // empty list means no cross-origin browser access in production; development
  // stays permissive for local tools. `*` is an explicit opt-in everywhere.
  if (origins.includes('*')) return true;
  if (origins.length === 0) return config.NODE_ENV === 'production' ? false : true;
  return origins;
}

function createErrorHandler(config: Env, log: Logger): ErrorRequestHandler {
  return (error, req, res, next) => {
    if (res.headersSent) {
      next(error);
      return;
    }

    let appError: AppError;
    if (isAppError(error)) {
      appError = error;
    } else if (isPayloadTooLargeError(error)) {
      appError = new AppError(
        HTTP_STATUS.PAYLOAD_TOO_LARGE,
        'payload_too_large',
        'Request body is too large',
      );
    } else if (isBodyParseError(error)) {
      appError = new ValidationError('Malformed JSON body');
    } else {
      appError = new AppError(500, 'internal_error', 'Internal server error', { cause: error });
    }

    const requestId = requestIdOf(req);
    const context = {
      code: appError.code,
      method: req.method,
      path: req.path,
      requestId,
      userId: req.user?.id,
    };

    if (appError.status >= 500) {
      log.error({ ...context, err: error }, 'request failed');
    } else {
      log.warn(context, 'request rejected');
    }

    // Never leak a stack trace, cause or (in production) an internal message.
    const message =
      appError.status >= 500 && config.NODE_ENV === 'production'
        ? 'Internal server error'
        : appError.message;

    res.status(appError.status).json({
      error: {
        code: appError.code,
        message,
        ...(appError.expose && appError.details !== undefined ? { details: appError.details } : {}),
      },
      ...(requestId !== undefined ? { requestId } : {}),
    });
  };
}

/**
 * App factory. Every external dependency can be injected so supertest runs
 * without Postgres, Apple's JWKS or S3.
 */
export function createApp(options: AppDeps = {}): Express {
  const config = options.env ?? env;
  const log = options.logger ?? defaultLogger;
  const store = options.rateLimitStore ?? createRateLimitStore();
  const repo = options.authRepository ?? getAuthRepository();
  const sessionRepository = options.sessionRepository ?? getSessionRepository();
  const clipRepository = options.clipRepository ?? getClipRepository();
  const analysisRepository = options.analysisRepository ?? getAnalysisRepository();
  const analysisProvider = options.analysisProvider ?? createAnalysisProvider(config);
  const objectStorage =
    options.objectStorage !== undefined
      ? options.objectStorage
      : createObjectStorage(getS3Config(config));
  const verifier = options.appleVerifier ?? createAppleVerifier(config);
  const mailer = options.mailer ?? createMailer(config, log);
  const databaseCheck = options.databaseCheck ?? defaultDatabaseCheck;
  const s3Check = options.s3Check ?? defaultS3Check(config);

  const app = express();
  app.disable('x-powered-by');
  if (config.TRUST_PROXY) app.set('trust proxy', 1);

  app.use((req, res, next) => {
    const id = randomUUID();
    (req as RequestWithId).id = id;
    res.setHeader('X-Request-Id', id);
    next();
  });

  app.use(
    pinoHttp({
      logger: log,
      genReqId: (req) => (req as RequestWithId).id ?? randomUUID(),
      autoLogging: {
        ignore: (req) => req.url === '/health',
      },
    }),
  );

  app.use(helmet());
  app.use(cors({ origin: corsOrigin(config), credentials: false }));
  app.use(express.json({ limit: '1mb' }));
  app.use((_req, res, next) => {
    res.setHeader('Cache-Control', 'no-store');
    next();
  });

  app.use(createHealthRouter({ database: databaseCheck, ...(s3Check !== undefined ? { s3: s3Check } : {}) }));

  app.use(
    '/api/v1',
    createV1Router({
      repo,
      env: config,
      verifier,
      mailer,
      store,
      sessionRepository,
      clipRepository,
      analysisRepository,
      analysisProvider,
      objectStorage,
    }),
  );

  app.use((req, _res, next) => {
    next(new NotFoundError(`Route ${req.method} ${req.path} not found`, 'route_not_found'));
  });

  app.use(createErrorHandler(config, log));

  return app;
}
