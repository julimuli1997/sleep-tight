import { Router } from 'express';
import { z } from 'zod';
import type { Env } from '../config/env.js';
import { UnauthorizedError } from '../lib/errors.js';
import { createLimiterFor, type RateLimitStore } from '../lib/rate-limit.js';
import { parseBody } from '../lib/validation.js';
import type { AppleVerifier } from './apple.js';
import type { Mailer } from './mailer.js';
import { createAuthMiddleware } from './middleware.js';
import { passwordSchema } from './password.js';
import type { AuthRepository } from './repository.js';
import {
  deleteUserAccount,
  linkAppleAccount,
  loginWithApple,
  loginWithEmail,
  logout,
  refreshSession,
  registerWithEmail,
  requestPasswordReset,
  resetPassword,
  toPublicUser,
} from './service.js';
import type { AuthUser } from './types.js';

export const emailSchema = z.string().trim().toLowerCase().pipe(z.email('Enter a valid email address'));
const deviceIdSchema = z.string().trim().min(1).max(200).optional();
const tokenSchema = z.string().min(16).max(1024);

const appleSchema = z.object({
  identityToken: z.string().min(16).max(16_384),
  nonce: z.string().min(16).max(200),
  deviceId: deviceIdSchema,
});

const registerSchema = z.object({
  email: emailSchema,
  password: passwordSchema,
  deviceId: deviceIdSchema,
});

const loginSchema = z.object({
  email: emailSchema,
  password: z.string().min(1).max(1024),
  deviceId: deviceIdSchema,
});

const refreshSchema = z.object({
  refreshToken: tokenSchema,
  deviceId: deviceIdSchema,
});

const logoutSchema = z.object({ refreshToken: tokenSchema });

const forgotPasswordSchema = z.object({ email: emailSchema });

const resetPasswordSchema = z.object({
  token: tokenSchema,
  password: passwordSchema,
});

const linkAppleSchema = z.object({
  identityToken: z.string().min(16).max(16_384),
  nonce: z.string().min(16).max(200),
});

export interface AuthRouterDeps {
  repo: AuthRepository;
  env: Env;
  verifier: AppleVerifier;
  mailer: Mailer;
  store: RateLimitStore;
}

function currentUser(user: AuthUser | undefined): AuthUser {
  if (user === undefined) throw new UnauthorizedError();
  return user;
}

export function createAuthRouter(deps: AuthRouterDeps): Router {
  const router = Router();
  const requireAuth = createAuthMiddleware(deps.env);

  const registerLimiter = createLimiterFor('authRegister', deps.store);
  const loginLimiter = createLimiterFor('authLogin', deps.store);
  const forgotLimiter = createLimiterFor('authForgotPassword', deps.store);
  const resetLimiter = createLimiterFor('authResetPassword', deps.store);
  const refreshLimiter = createLimiterFor('authRefresh', deps.store);
  const authenticatedLimiter = createLimiterFor('authenticatedGeneral', deps.store);

  router.post('/apple', loginLimiter, async (req, res) => {
    const body = parseBody(appleSchema, req.body);
    const result = await loginWithApple(deps.repo, deps.env, deps.verifier, {
      identityToken: body.identityToken,
      nonce: body.nonce,
      deviceId: body.deviceId ?? null,
    });
    res.status(200).json(result);
  });

  router.post('/email/register', registerLimiter, async (req, res) => {
    const body = parseBody(registerSchema, req.body);
    const result = await registerWithEmail(deps.repo, deps.env, {
      email: body.email,
      password: body.password,
      deviceId: body.deviceId ?? null,
    });
    res.status(201).json(result);
  });

  router.post('/email/login', loginLimiter, async (req, res) => {
    const body = parseBody(loginSchema, req.body);
    const result = await loginWithEmail(deps.repo, deps.env, {
      email: body.email,
      password: body.password,
      deviceId: body.deviceId ?? null,
    });
    res.status(200).json(result);
  });

  router.post('/refresh', refreshLimiter, async (req, res) => {
    const body = parseBody(refreshSchema, req.body);
    const result = await refreshSession(deps.repo, deps.env, {
      refreshToken: body.refreshToken,
      deviceId: body.deviceId ?? null,
    });
    res.status(200).json(result);
  });

  router.post('/logout', requireAuth, authenticatedLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const body = parseBody(logoutSchema, req.body);
    await logout(deps.repo, user.id, body.refreshToken);
    res.status(204).end();
  });

  router.post('/forgot-password', forgotLimiter, async (req, res) => {
    const body = parseBody(forgotPasswordSchema, req.body);
    await requestPasswordReset(deps.repo, deps.env, deps.mailer, body.email);
    res.status(202).json({
      message: 'If an account exists for that email, a password reset link has been sent.',
    });
  });

  router.post('/reset-password', resetLimiter, async (req, res) => {
    const body = parseBody(resetPasswordSchema, req.body);
    await resetPassword(deps.repo, { token: body.token, password: body.password });
    res.status(200).json({ message: 'Password updated. Sign in again.' });
  });

  router.get('/me', requireAuth, authenticatedLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const record = await deps.repo.findUserById(user.id);
    if (record === null || !record.isActive) {
      throw new UnauthorizedError('User no longer exists', 'invalid_token_subject');
    }
    res.status(200).json({ user: toPublicUser(record) });
  });

  router.delete('/me', requireAuth, authenticatedLimiter, async (req, res) => {
    const user = currentUser(req.user);
    await deleteUserAccount(deps.repo, user.id);
    res.status(204).end();
  });

  router.put('/link-apple', requireAuth, authenticatedLimiter, async (req, res) => {
    const user = currentUser(req.user);
    const body = parseBody(linkAppleSchema, req.body);
    const profile = await linkAppleAccount(
      deps.repo,
      deps.verifier,
      user.id,
      body.identityToken,
      body.nonce,
    );
    res.status(200).json({ user: profile });
  });

  return router;
}
