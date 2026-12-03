import nodemailer from 'nodemailer';
import type { Env } from '../config/env.js';
import { getSmtpConfig } from '../config/env.js';
import type { Logger } from '../lib/logger.js';

export interface PasswordResetEmail {
  to: string;
  resetUrl: string;
  expiresAt: Date;
}

export interface Mailer {
  sendPasswordReset(email: PasswordResetEmail): Promise<void>;
}

/**
 * SMTP is optional. Without it, development logs the reset link (the plan asks
 * for exactly that); production logs the failure without the token so a real
 * deployment never writes a reset secret to its logs.
 */
export function createMailer(config: Env, logger: Logger): Mailer {
  const smtp = getSmtpConfig(config);
  const transporter = smtp === null ? null : nodemailer.createTransport(smtp);

  return {
    async sendPasswordReset({ to, resetUrl, expiresAt }: PasswordResetEmail): Promise<void> {
      if (transporter === null) {
        if (config.NODE_ENV === 'production') {
          logger.error({ to }, 'SMTP is not configured; password reset email was not sent');
        } else {
          logger.info({ to, resetUrl, expiresAt: expiresAt.toISOString() }, 'password reset link (dev)');
        }
        return;
      }

      await transporter.sendMail({
        from: config.SMTP_FROM,
        to,
        subject: 'Reset your Sleep Tight password',
        text: [
          'A password reset was requested for your Sleep Tight account.',
          '',
          `Open this link within ${config.PASSWORD_RESET_TTL_MINUTES} minutes:`,
          resetUrl,
          '',
          'If you did not request this, you can ignore this email.',
        ].join('\n'),
      });
    },
  };
}
