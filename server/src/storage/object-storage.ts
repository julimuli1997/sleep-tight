import {
  DeleteObjectCommand,
  GetObjectCommand,
  PutObjectCommand,
  S3Client,
} from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';
import type { S3Config } from '../config/env.js';

export const CLIP_PUT_EXPIRES_SECONDS = 15 * 60;
/** Short on purpose: a leaked download URL is private audio for 5 minutes, not a day. The client re-presigns via GET /clips/:id. */
export const CLIP_GET_EXPIRES_SECONDS = 5 * 60;
export const CLIP_CONTENT_TYPE = 'audio/mp4';

export interface ObjectStorage {
  presignPut(key: string, contentType: string, expiresInSeconds: number): Promise<string>;
  presignGet(key: string, expiresInSeconds: number): Promise<string>;
  delete(key: string): Promise<void>;
}

class S3ObjectStorage implements ObjectStorage {
  private readonly client: S3Client;
  private readonly bucket: string;

  constructor(config: S3Config) {
    this.bucket = config.bucket;
    this.client = new S3Client({
      region: config.region,
      credentials: {
        accessKeyId: config.accessKeyId,
        secretAccessKey: config.secretAccessKey,
      },
      ...(config.endpoint !== undefined ? { endpoint: config.endpoint } : {}),
      forcePathStyle: config.forcePathStyle,
    });
  }

  async presignPut(key: string, contentType: string, expiresInSeconds: number): Promise<string> {
    return getSignedUrl(
      this.client,
      new PutObjectCommand({
        Bucket: this.bucket,
        Key: key,
        ContentType: contentType,
      }),
      { expiresIn: expiresInSeconds },
    );
  }

  async presignGet(key: string, expiresInSeconds: number): Promise<string> {
    return getSignedUrl(
      this.client,
      new GetObjectCommand({ Bucket: this.bucket, Key: key }),
      { expiresIn: expiresInSeconds },
    );
  }

  async delete(key: string): Promise<void> {
    try {
      await this.client.send(new DeleteObjectCommand({ Bucket: this.bucket, Key: key }));
    } catch (error) {
      // Deleting a missing object is success for our purposes.
      if (
        typeof error === 'object' &&
        error !== null &&
        ('name' in error && (error as { name?: unknown }).name === 'NoSuchKey')
      ) {
        return;
      }
      throw error;
    }
  }
}

/** Null when no bucket is configured; callers turn that into 503. */
export function createObjectStorage(config: S3Config | null): ObjectStorage | null {
  return config === null ? null : new S3ObjectStorage(config);
}
