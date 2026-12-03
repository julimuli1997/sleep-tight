import 'dotenv/config';
import path from 'node:path';
import { migrate } from 'drizzle-orm/node-postgres/migrator';
import { closeDb, getDb } from './client.js';
import { logger } from '../lib/logger.js';

const migrationsFolder = process.env.MIGRATIONS_DIR ?? path.resolve(process.cwd(), 'db/migrations');

async function main(): Promise<void> {
  logger.info({ migrationsFolder }, 'applying database migrations');
  await migrate(getDb(), { migrationsFolder });
  logger.info('database migrations applied');
}

main()
  .catch((error: unknown) => {
    logger.error({ err: error }, 'database migration failed');
    process.exitCode = 1;
  })
  .finally(async () => {
    await closeDb();
  });
