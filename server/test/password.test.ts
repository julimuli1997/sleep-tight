import bcrypt from 'bcryptjs';
import { describe, expect, it } from 'vitest';
import {
  PASSWORD_BCRYPT_COST,
  hashPassword,
  passwordPolicyErrors,
  verifyAgainstDummyHash,
  verifyPassword,
} from '../src/auth/password.js';

describe('password policy', () => {
  it('accepts a password with 8+ chars, upper, lower and digit', () => {
    expect(passwordPolicyErrors('Str0ngPass')).toEqual([]);
  });

  it.each([
    ['short', 'Sh0rt'],
    ['no uppercase', 'str0ngpass'],
    ['no lowercase', 'STR0NGPASS'],
    ['no digit', 'StrongPassword'],
  ])('rejects %s', (_reason, password) => {
    expect(passwordPolicyErrors(password).length).toBeGreaterThan(0);
  });

  it('rejects passwords over bcrypt’s 72-byte input limit', () => {
    expect(passwordPolicyErrors(`A1${'a'.repeat(71)}`).join(' ')).toMatch(/72/);
  });
});

describe('bcrypt helpers', () => {
  it('hashes with cost factor 12 and verifies the same password', async () => {
    const hash = await hashPassword('Str0ngPass');
    expect(hash.startsWith('$2')).toBe(true);
    expect(bcrypt.getRounds(hash)).toBe(PASSWORD_BCRYPT_COST);
    expect(PASSWORD_BCRYPT_COST).toBe(12);
    await expect(verifyPassword('Str0ngPass', hash)).resolves.toBe(true);
  });

  it('does not verify a wrong password or a malformed hash', async () => {
    const hash = await hashPassword('Str0ngPass');
    await expect(verifyPassword('Wr0ngPass', hash)).resolves.toBe(false);
    await expect(verifyPassword('Str0ngPass', 'not-a-hash')).resolves.toBe(false);
  });

  it('burns time against a dummy hash without throwing', async () => {
    await expect(verifyAgainstDummyHash('anything')).resolves.toBeUndefined();
  });
});
