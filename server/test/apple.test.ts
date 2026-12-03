import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { appleNonceHash, validateAppleClaims, type AppleVerifier } from '../src/auth/apple.js';
import { linkAppleAccount, loginWithApple } from '../src/auth/service.js';
import { UnauthorizedError } from '../src/lib/errors.js';
import {
  FakeAuthRepository,
  FakeMailer,
  fakeAppleVerifier,
  makeUser,
  testEnv,
} from './fakes.js';

const env = testEnv();
const now = Math.floor(Date.now() / 1000);
const rawNonce = 'nonce-0123456789abcdef';
const nonceHash = appleNonceHash(rawNonce);

function payload(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    iss: 'https://appleid.apple.com',
    aud: 'com.julimuli1997.SleepTracker',
    exp: now + 300,
    sub: 'apple-sub-1',
    email: 'Person@Example.com',
    email_verified: true,
    is_private_email: false,
    nonce: nonceHash,
    ...overrides,
  };
}

const options = {
  issuer: 'https://appleid.apple.com',
  audience: 'com.julimuli1997.SleepTracker',
  rawNonce,
  now,
};

describe('Apple claim validation', () => {
  it('accepts a valid payload and normalises the email', () => {
    expect(validateAppleClaims(payload(), options)).toEqual({
      sub: 'apple-sub-1',
      email: 'person@example.com',
      emailVerified: true,
      isPrivateEmail: false,
      nonce: nonceHash,
    });
  });

  it('accepts string booleans Apple sometimes sends', () => {
    const claims = validateAppleClaims(
      payload({ email_verified: 'true', is_private_email: 'true' }),
      options,
    );
    expect(claims.emailVerified).toBe(true);
    expect(claims.isPrivateEmail).toBe(true);
  });

  it('reports an unverified email without treating it as usable', () => {
    const claims = validateAppleClaims(payload({ email_verified: false }), options);
    expect(claims.emailVerified).toBe(false);
  });

  it.each([
    ['issuer', { iss: 'https://evil.example.com' }],
    ['audience', { aud: 'com.example.other' }],
    ['expiry', { exp: now - 1 }],
    ['subject', { sub: '' }],
  ])('rejects a wrong %s', (_label, override) => {
    expect(() => validateAppleClaims(payload(override), options)).toThrow(UnauthorizedError);
  });

  it('rejects a missing audience', () => {
    expect(() => validateAppleClaims(payload({ aud: undefined }), options)).toThrow(
      /wrong audience/,
    );
  });

  it('rejects a mismatched nonce', () => {
    expect(() =>
      validateAppleClaims(payload({ nonce: appleNonceHash('different-nonce') }), options),
    ).toThrow(/nonce mismatch/);
  });

  it('rejects a token without a nonce claim', () => {
    expect(() => validateAppleClaims(payload({ nonce: undefined }), options)).toThrow(
      /missing nonce/,
    );
  });
});

describe('Apple login', () => {
  it('creates an account from a verified email', async () => {
    const repo = new FakeAuthRepository();
    const result = await loginWithApple(
      repo,
      env,
      fakeAppleVerifier({
        sub: 'apple-sub-1',
        email: 'person@example.com',
        emailVerified: true,
        isPrivateEmail: false,
      }),
      { identityToken: 'token', nonce: rawNonce, deviceId: 'iphone-1' },
      new Date('2026-12-03T10:00:00.000Z'),
    );

    expect(result.user.email).toBe('person@example.com');
    expect(result.user.appleLinked).toBe(true);
    expect(result.user.hasPassword).toBe(false);
    expect(result.tokens.accessToken.split('.')).toHaveLength(3);
    expect(repo.users.size).toBe(1);
  });

  it('rejects first-time creation when Apple gives no usable email', async () => {
    const repo = new FakeAuthRepository();
    await expect(
      loginWithApple(
        repo,
        env,
        fakeAppleVerifier({
          sub: 'apple-sub-1',
          emailVerified: false,
          isPrivateEmail: true,
        }),
        { identityToken: 'token', nonce: rawNonce, deviceId: null },
      ),
    ).rejects.toMatchObject({ status: 400, code: 'apple_email_required' });
    expect(repo.users.size).toBe(0);
  });

  it('refuses to auto-link a verified Apple email to an existing password account', async () => {
    const repo = new FakeAuthRepository();
    const existing = repo.seedUser(
      makeUser({ email: 'person@example.com', passwordHash: '$2b$12$placeholder' }),
    );

    await expect(
      loginWithApple(
        repo,
        env,
        fakeAppleVerifier({
          sub: 'apple-sub-1',
          email: 'person@example.com',
          emailVerified: true,
          isPrivateEmail: false,
        }),
        { identityToken: 'token', nonce: rawNonce, deviceId: null },
      ),
    ).rejects.toMatchObject({ status: 409, code: 'link_required' });

    expect(repo.users.get(existing.id)?.appleId).toBeNull();
    expect(repo.refreshTokens.size).toBe(0);
  });

  it('logs into an existing account that already has the same Apple sub', async () => {
    const repo = new FakeAuthRepository();
    const existing = repo.seedUser(
      makeUser({ email: 'person@example.com', appleId: 'apple-sub-1' }),
    );

    const result = await loginWithApple(
      repo,
      env,
      fakeAppleVerifier({
        sub: 'apple-sub-1',
        email: 'person@example.com',
        emailVerified: true,
        isPrivateEmail: false,
      }),
      { identityToken: 'token', nonce: rawNonce, deviceId: null },
    );

    expect(result.user.id).toBe(existing.id);
    expect(repo.users.size).toBe(1);
  });

  it('logs in an existing Apple account on later sign-ins', async () => {
    const repo = new FakeAuthRepository();
    const existing = repo.seedUser(
      makeUser({ email: 'person@example.com', appleId: 'apple-sub-1' }),
    );

    const result = await loginWithApple(
      repo,
      env,
      fakeAppleVerifier({
        sub: 'apple-sub-1',
        email: 'other@example.com',
        emailVerified: true,
        isPrivateEmail: false,
      }),
      { identityToken: 'token', nonce: rawNonce, deviceId: null },
    );

    expect(result.user.id).toBe(existing.id);
    expect(repo.users.size).toBe(1);
  });

  it('does not leak verifier errors as 500s', async () => {
    const repo = new FakeAuthRepository();
    await expect(
      loginWithApple(repo, env, fakeAppleVerifier(new UnauthorizedError('bad token')), {
        identityToken: 'token',
        nonce: rawNonce,
        deviceId: null,
      }),
    ).rejects.toMatchObject({ status: 401 });
  });
});

describe('Apple nonce at the HTTP boundary', () => {
  function appWithNonceVerifier(expectedNonce: string) {
    const verifier: AppleVerifier = {
      async verify(_identityToken, rawNonce) {
        return validateAppleClaims(
          {
            iss: 'https://appleid.apple.com',
            aud: env.APPLE_BUNDLE_ID,
            exp: now + 300,
            sub: `apple-${randomUUID()}`,
            email: `apple-${randomUUID()}@example.com`,
            email_verified: true,
            nonce: appleNonceHash(expectedNonce),
          },
          { ...options, rawNonce },
        );
      },
    };
    return createApp({
      env,
      authRepository: new FakeAuthRepository(),
      appleVerifier: verifier,
      mailer: new FakeMailer(),
      databaseCheck: async () => undefined,
    });
  }

  it('accepts a matching nonce', async () => {
    const response = await request(appWithNonceVerifier(rawNonce))
      .post('/api/v1/auth/apple')
      .send({ identityToken: 'x'.repeat(20), nonce: rawNonce });
    expect(response.status).toBe(200);
    expect(response.body.tokens.accessToken).toBeTruthy();
  });

  it('rejects a mismatched nonce with 401 invalid_apple_token', async () => {
    const response = await request(appWithNonceVerifier(rawNonce))
      .post('/api/v1/auth/apple')
      .send({ identityToken: 'x'.repeat(20), nonce: 'other-nonce-0123456789' });
    expect(response.status).toBe(401);
    expect(response.body.error.code).toBe('invalid_apple_token');
  });

  it('rejects a missing nonce with 400', async () => {
    const response = await request(appWithNonceVerifier(rawNonce))
      .post('/api/v1/auth/apple')
      .send({ identityToken: 'x'.repeat(20) });
    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe('validation_error');
  });
});

describe('linking Apple to an authenticated account', () => {
  it('rejects an Apple ID that belongs to another user', async () => {
    const repo = new FakeAuthRepository();
    const me = repo.seedUser(makeUser({ email: 'me@example.com' }));
    repo.seedUser(makeUser({ email: 'other@example.com', appleId: 'apple-sub-9' }));

    await expect(
      linkAppleAccount(
        repo,
        fakeAppleVerifier({
          sub: 'apple-sub-9',
          emailVerified: true,
          isPrivateEmail: false,
        }),
        me.id,
        'token',
        rawNonce,
      ),
    ).rejects.toMatchObject({ status: 409, code: 'apple_already_linked' });
  });

  it('attaches a free Apple ID', async () => {
    const repo = new FakeAuthRepository();
    const me = repo.seedUser(makeUser({ email: 'me@example.com' }));

    const profile = await linkAppleAccount(
      repo,
      fakeAppleVerifier({
        sub: 'apple-sub-2',
        email: 'me@example.com',
        emailVerified: true,
        isPrivateEmail: false,
      }),
      me.id,
      'token',
      rawNonce,
    );

    expect(profile.appleLinked).toBe(true);
    expect(repo.users.get(me.id)?.appleId).toBe('apple-sub-2');
  });
});
