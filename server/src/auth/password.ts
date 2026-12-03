import bcrypt from 'bcryptjs';
import { z } from 'zod';

/** Plan §4: min 8 chars, upper, lower, number. */
export const passwordSchema = z
  .string()
  .min(8, 'Password must be at least 8 characters')
  .max(72, 'Password must be at most 72 characters')
  .regex(/[A-Z]/, 'Password must contain an uppercase letter')
  .regex(/[a-z]/, 'Password must contain a lowercase letter')
  .regex(/[0-9]/, 'Password must contain a number');

/** Plan §4: bcrypt cost factor 12. */
export const PASSWORD_BCRYPT_COST = 12;

export function passwordPolicyErrors(password: string): string[] {
  const result = passwordSchema.safeParse(password);
  return result.success ? [] : result.error.issues.map((issue) => issue.message);
}

export async function hashPassword(password: string): Promise<string> {
  return bcrypt.hash(password, PASSWORD_BCRYPT_COST);
}

export async function verifyPassword(password: string, hash: string): Promise<boolean> {
  try {
    return await bcrypt.compare(password, hash);
  } catch {
    return false;
  }
}

let dummyHash: string | undefined;

/**
 * Burn the same bcrypt time as a real comparison when the account does not
 * exist, so login latency does not reveal which emails are registered.
 */
export async function verifyAgainstDummyHash(password: string): Promise<void> {
  dummyHash ??= await bcrypt.hash('not-a-real-password-placeholder', PASSWORD_BCRYPT_COST);
  await verifyPassword(password, dummyHash);
}
