import * as pg from 'pg';
import { drizzle, type NodePgDatabase } from 'drizzle-orm/node-postgres';
import { env } from '../config/env.js';
import { logger } from '../lib/logger.js';
import * as schema from './schema.js';

const { Pool } = pg;

export type Database = NodePgDatabase<typeof schema>;

let pool: pg.Pool | undefined;
let database: Database | undefined;

/**
 * Pool created on first use, not at import time: unit tests and `drizzle-kit
 * generate` must not need a live Postgres.
 */
export function getPool(): pg.Pool {
  if (pool === undefined) {
    pool = new Pool({
      connectionString: env.DATABASE_URL,
      max: env.DATABASE_POOL_MAX,
      idleTimeoutMillis: 30_000,
      connectionTimeoutMillis: 5_000,
      allowExitOnIdle: env.NODE_ENV === 'test',
      ...(env.DATABASE_SSL
        ? {
            ssl: {
              rejectUnauthorized: true,
              ...(env.DATABASE_SSL_CA !== undefined ? { ca: env.DATABASE_SSL_CA } : {}),
            },
          }
        : {}),
    });
    pool.on('error', (error) => {
      logger.error({ err: error }, 'unexpected postgres pool error');
    });
  }
  return pool;
}

export function getDb(): Database {
  if (database === undefined) {
    database = drizzle(getPool(), { schema });
  }
  return database;
}

/** Close the pool on shutdown or after a migration run. */
export async function closeDb(): Promise<void> {
  if (pool !== undefined) {
    await pool.end();
    pool = undefined;
    database = undefined;
  }
}
