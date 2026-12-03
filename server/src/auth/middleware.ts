import type { RequestHandler } from 'express';
import type { Env } from '../config/env.js';
import { UnauthorizedError } from '../lib/errors.js';
import { verifyAccessToken } from './tokens.js';

/**
 * Mandatory bearer authentication. A missing, malformed, expired or otherwise
 * invalid access token is a 401; the middleware never falls through.
 */
export function createAuthMiddleware(config: Env): RequestHandler {
  return async (req, _res, next) => {
    try {
      const header = req.header('authorization');
      if (header === undefined || !header.startsWith('Bearer ')) {
        throw new UnauthorizedError('Missing bearer token');
      }
      const token = header.slice('Bearer '.length).trim();
      if (token.length === 0) throw new UnauthorizedError('Missing bearer token');

      const claims = await verifyAccessToken(config, token);
      req.user = { id: claims.userId, deviceId: claims.deviceId };
      next();
    } catch (error) {
      next(error);
    }
  };
}
