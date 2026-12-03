import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp, type AppDeps } from '../src/app.js';
import { UnauthorizedError } from '../src/lib/errors.js';
import { hashPassword } from '../src/auth/password.js';
import { signAccessToken } from '../src/auth/tokens.js';
import {
  FakeAuthRepository,
  FakeMailer,
  fakeAppleVerifier,
  makeUser,
  testEnv,
} from './fakes.js';

const env = testEnv();

function buildApp(overrides: Partial<AppDeps> = {}) {
  return createApp({
    env,
    authRepository: new FakeAuthRepository(),
    appleVerifier: fakeAppleVerifier(new UnauthorizedError('unexpected Apple call')),
    mailer: new FakeMailer(),
    databaseCheck: async () => undefined,
    ...overrides,
  });
}

describe('GET /health', () => {
  it('returns 200 with database and unconfigured S3 status', async () => {
    const response = await request(buildApp()).get('/health');
    expect(response.status).toBe(200);
    expect(response.body).toMatchObject({
      status: 'ok',
      components: { database: 'ok', s3: 'not_configured' },
    });
    expect(response.headers['cache-control']).toBe('no-store');
    expect(response.headers['x-request-id']).toMatch(/^[0-9a-f-]{36}$/);
  });

  it('returns 503 when the database check fails', async () => {
    const app = buildApp({
      databaseCheck: async () => {
        throw new Error('connection refused');
      },
    });
    const response = await request(app).get('/health');
    expect(response.status).toBe(503);
    expect(response.body).toMatchObject({ status: 'error', components: { database: 'error' } });
  });

  it('returns 503 when a configured S3 check fails', async () => {
    const app = buildApp({
      s3Check: async () => {
        throw new Error('bucket missing');
      },
    });
    const response = await request(app).get('/health');
    expect(response.status).toBe(503);
    expect(response.body).toMatchObject({ status: 'error', components: { s3: 'error' } });
  });
});

describe('404 and validation', () => {
  it('returns a structured 404 for unknown routes', async () => {
    const response = await request(buildApp()).get('/api/v1/nope');
    expect(response.status).toBe(404);
    expect(response.body.error.code).toBe('route_not_found');
  });

  it('returns field-level validation errors without touching the repository', async () => {
    const repo = new FakeAuthRepository();
    const response = await request(buildApp({ authRepository: repo }))
      .post('/api/v1/auth/email/register')
      .send({ email: 'not-an-email', password: 'short' });

    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe('validation_error');
    const fields = response.body.error.details.fields as Array<{ field: string }>;
    expect(fields.map((field) => field.field)).toEqual(
      expect.arrayContaining(['email', 'password']),
    );
    expect(repo.users.size).toBe(0);
  });

  it('rejects malformed JSON', async () => {
    const response = await request(buildApp())
      .post('/api/v1/auth/email/register')
      .set('Content-Type', 'application/json')
      .send('{"email":');
    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe('validation_error');
  });

  it('rejects a weak password with the policy message', async () => {
    const response = await request(buildApp())
      .post('/api/v1/auth/email/register')
      .send({ email: 'a@example.com', password: 'alllowercase1' });
    expect(response.status).toBe(400);
    expect(JSON.stringify(response.body)).toMatch(/uppercase/);
  });
});

describe('email auth flows', () => {
  it('registers, returns a pair and never returns the password hash', async () => {
    const repo = new FakeAuthRepository();
    const app = buildApp({ authRepository: repo });

    const response = await request(app)
      .post('/api/v1/auth/email/register')
      .send({ email: 'New@Example.com', password: 'Str0ngPass', deviceId: 'iphone-1' });

    expect(response.status).toBe(201);
    expect(response.body.user.email).toBe('new@example.com');
    expect(response.body.user.hasPassword).toBe(true);
    expect(response.body.user.appleLinked).toBe(false);
    expect(response.body.tokens.accessToken.split('.')).toHaveLength(3);
    expect(response.body.tokens.tokenType).toBe('Bearer');
    expect(JSON.stringify(response.body)).not.toContain('passwordHash');
    expect(JSON.stringify(response.body)).not.toContain('$2b$');
    expect(repo.users.size).toBe(1);
  });

  it('rejects a duplicate email with 409', async () => {
    const repo = new FakeAuthRepository();
    repo.seedUser(makeUser({ email: 'taken@example.com' }));
    const response = await request(buildApp({ authRepository: repo }))
      .post('/api/v1/auth/email/register')
      .send({ email: 'taken@example.com', password: 'Str0ngPass' });
    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('email_taken');
  });

  it('logs in with the right password and rejects a wrong one generically', async () => {
    const repo = new FakeAuthRepository();
    repo.seedUser(
      makeUser({ email: 'login@example.com', passwordHash: await hashPassword('Str0ngPass') }),
    );
    const app = buildApp({ authRepository: repo });

    const wrong = await request(app)
      .post('/api/v1/auth/email/login')
      .send({ email: 'login@example.com', password: 'Wr0ngPass1' });
    expect(wrong.status).toBe(401);
    expect(wrong.body.error.code).toBe('invalid_credentials');
    expect(wrong.body.error.message).toBe('Invalid email or password');

    const right = await request(app)
      .post('/api/v1/auth/email/login')
      .send({ email: 'login@example.com', password: 'Str0ngPass' });
    expect(right.status).toBe(200);
    expect(right.body.tokens.refreshToken).toBeTruthy();
  });

  it('gives the same generic answer for forgot-password whether or not the account exists', async () => {
    const repo = new FakeAuthRepository();
    const mailer = new FakeMailer();
    repo.seedUser(makeUser({ email: 'known@example.com' }));
    const app = buildApp({ authRepository: repo, mailer });

    const known = await request(app)
      .post('/api/v1/auth/forgot-password')
      .send({ email: 'known@example.com' });
    const unknown = await request(app)
      .post('/api/v1/auth/forgot-password')
      .send({ email: 'ghost@example.com' });

    expect(known.status).toBe(202);
    expect(unknown.status).toBe(202);
    expect(known.body).toEqual(unknown.body);
    expect(mailer.sent).toHaveLength(1);
    expect(mailer.sent[0]?.resetUrl).toContain('token=');
  });

  it('resets the password, consumes the token and revokes refresh tokens', async () => {
    const repo = new FakeAuthRepository();
    const mailer = new FakeMailer();
    const user = repo.seedUser(
      makeUser({ email: 'reset@example.com', passwordHash: await hashPassword('OldPass1') }),
    );
    const app = buildApp({ authRepository: repo, mailer });

    await request(app).post('/api/v1/auth/forgot-password').send({ email: 'reset@example.com' });
    const resetUrl = mailer.sent[0]?.resetUrl;
    expect(resetUrl).toBeDefined();
    const token = new URL(resetUrl as string).searchParams.get('token');
    expect(token).toBeTruthy();

    const reset = await request(app)
      .post('/api/v1/auth/reset-password')
      .send({ token, password: 'NewPass1' });
    expect(reset.status).toBe(200);
    expect(repo.activeRefreshTokensFor(user.id)).toHaveLength(0);
    expect(repo.users.get(user.id)?.passwordHash).not.toBe('$2b$12$placeholder');

    const replay = await request(app)
      .post('/api/v1/auth/reset-password')
      .send({ token, password: 'Another1' });
    expect(replay.status).toBe(400);
    expect(replay.body.error.code).toBe('invalid_reset_token');

    const login = await request(app)
      .post('/api/v1/auth/email/login')
      .send({ email: 'reset@example.com', password: 'NewPass1' });
    expect(login.status).toBe(200);
  });
});

describe('protected routes', () => {
  it('rejects /me without a bearer token', async () => {
    const response = await request(buildApp()).get('/api/v1/auth/me');
    expect(response.status).toBe(401);
    expect(response.body.error.code).toBe('unauthorized');
  });

  it('rejects /me with an invalid token', async () => {
    const response = await request(buildApp())
      .get('/api/v1/auth/me')
      .set('Authorization', 'Bearer not.a.jwt');
    expect(response.status).toBe(401);
    expect(response.body.error.code).toBe('invalid_access_token');
  });

  it('returns the profile without secrets for a valid token', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(
      makeUser({ email: 'me@example.com', passwordHash: await hashPassword('Str0ngPass') }),
    );
    const token = await signAccessToken(env, { userId: user.id, deviceId: 'iphone-1' });

    const response = await request(buildApp({ authRepository: repo }))
      .get('/api/v1/auth/me')
      .set('Authorization', `Bearer ${token}`);

    expect(response.status).toBe(200);
    expect(response.body.user.id).toBe(user.id);
    expect(response.body.user.hasPassword).toBe(true);
    expect(JSON.stringify(response.body)).not.toContain('passwordHash');
  });

  it('rejects /me for a deactivated account', async () => {
    const repo = new FakeAuthRepository();
    const user = repo.seedUser(makeUser({ isActive: false }));
    const token = await signAccessToken(env, { userId: user.id, deviceId: null });

    const response = await request(buildApp({ authRepository: repo }))
      .get('/api/v1/auth/me')
      .set('Authorization', `Bearer ${token}`);
    expect(response.status).toBe(401);
    expect(response.body.error.code).toBe('invalid_token_subject');
  });

  it('logs out and makes the refresh token unusable', async () => {
    const repo = new FakeAuthRepository();
    const app = buildApp({ authRepository: repo });

    const registered = await request(app)
      .post('/api/v1/auth/email/register')
      .send({ email: 'logout@example.com', password: 'Str0ngPass' });
    const accessToken = registered.body.tokens.accessToken as string;
    const refreshToken = registered.body.tokens.refreshToken as string;

    const loggedOut = await request(app)
      .post('/api/v1/auth/logout')
      .set('Authorization', `Bearer ${accessToken}`)
      .send({ refreshToken });
    expect(loggedOut.status).toBe(204);

    const refresh = await request(app)
      .post('/api/v1/auth/refresh')
      .send({ refreshToken });
    expect(refresh.status).toBe(401);
    expect(refresh.body.error.code).toBe('refresh_token_reused');
  });
});

describe('rate limiting', () => {
  it('enforces 5 register attempts per hour per IP with plan headers', async () => {
    const app = buildApp();

    for (let attempt = 0; attempt < 5; attempt += 1) {
      const response = await request(app)
        .post('/api/v1/auth/email/register')
        .send({ email: 'bad', password: 'short' });
      expect(response.status).toBe(400);
      expect(response.headers['x-ratelimit-limit']).toBe('5');
    }

    const limited = await request(app)
      .post('/api/v1/auth/email/register')
      .send({ email: 'bad', password: 'short' });

    expect(limited.status).toBe(429);
    expect(limited.body.error.code).toBe('rate_limited');
    expect(limited.headers['retry-after']).toBeDefined();
    expect(limited.headers['x-ratelimit-remaining']).toBe('0');
  });
});
