import 'dotenv/config';
import http from 'node:http';
import { createApp } from './app.js';
import { env } from './config/env.js';
import { closeDb } from './db/client.js';
import { logger } from './lib/logger.js';

const app = createApp();
const server = http.createServer(app);

server.listen(env.PORT, () => {
  logger.info({ port: env.PORT, nodeEnv: env.NODE_ENV }, 'server listening');
});

let shuttingDown = false;

async function shutdown(signal: string): Promise<void> {
  if (shuttingDown) return;
  shuttingDown = true;
  logger.info({ signal }, 'shutting down');

  const forced = setTimeout(() => {
    logger.error('graceful shutdown timed out; forcing exit');
    process.exit(1);
  }, 10_000);
  forced.unref();

  server.close((closeError) => {
    void (async () => {
      if (closeError !== undefined) {
        logger.error({ err: closeError }, 'error closing http server');
      }
      try {
        await closeDb();
      } catch (error) {
        logger.error({ err: error }, 'error closing database pool');
      }
      clearTimeout(forced);
      process.exit(closeError === undefined ? 0 : 1);
    })();
  });
}

process.on('SIGTERM', () => {
  void shutdown('SIGTERM');
});
process.on('SIGINT', () => {
  void shutdown('SIGINT');
});
process.on('unhandledRejection', (reason) => {
  logger.error({ err: reason }, 'unhandled promise rejection');
  void shutdown('unhandledRejection');
});
process.on('uncaughtException', (error) => {
  logger.error({ err: error }, 'uncaught exception');
  void shutdown('uncaughtException');
});
