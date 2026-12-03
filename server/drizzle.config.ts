import 'dotenv/config';
import { defineConfig } from 'drizzle-kit';

/**
 * `drizzle-kit generate` reads only the schema, so it works offline. The URL is
 * a placeholder when no `DATABASE_URL` is set; `migrate` and `studio` need a
 * live database.
 */
export default defineConfig({
  dialect: 'postgresql',
  schema: './src/db/schema.ts',
  out: './db/migrations',
  strict: true,
  verbose: true,
  dbCredentials: {
    url: process.env.DATABASE_URL ?? 'postgres://localhost:5432/sleep_tight',
  },
});
