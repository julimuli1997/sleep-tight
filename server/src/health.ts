import { Router } from 'express';

/** A health check resolves on success and throws on failure. */
export type HealthCheck = () => Promise<void>;

export interface HealthRouterDeps {
  database: HealthCheck;
  /** Undefined means S3 is not configured and is therefore not critical. */
  s3?: HealthCheck;
  timeoutMs?: number;
}

type ComponentStatus = 'ok' | 'error' | 'not_configured';

async function runCheck(check: HealthCheck, timeoutMs: number): Promise<ComponentStatus> {
  let timer: NodeJS.Timeout | undefined;
  try {
    await Promise.race([
      check(),
      new Promise<never>((_resolve, reject) => {
        timer = setTimeout(() => reject(new Error('health check timed out')), timeoutMs);
        timer.unref();
      }),
    ]);
    return 'ok';
  } catch {
    return 'error';
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

/**
 * Plan §12: DB and S3 component statuses, 200 when critical components are up,
 * 503 when one is down. An unconfigured S3 bucket is reported, not fatal, so
 * local development without a bucket still passes.
 */
export function createHealthRouter(deps: HealthRouterDeps) {
  const router = Router();
  const timeoutMs = deps.timeoutMs ?? 2_000;

  router.get('/health', async (_req, res) => {
    const [database, s3] = await Promise.all([
      runCheck(deps.database, timeoutMs),
      deps.s3 === undefined ? Promise.resolve<ComponentStatus>('not_configured') : runCheck(deps.s3, timeoutMs),
    ]);

    const criticalDown = database === 'error' || s3 === 'error';
    res.status(criticalDown ? 503 : 200).json({
      status: criticalDown ? 'error' : 'ok',
      timestamp: new Date().toISOString(),
      uptimeSeconds: Math.round(process.uptime()),
      components: {
        database,
        s3,
      },
    });
  });

  return router;
}
