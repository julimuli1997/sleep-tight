export interface ClipRecord {
  id: string;
  sessionId: string;
  eventId: string;
  storageKey: string;
  fileSize: number | null;
  duration: number | null;
  fileHash: string | null;
  uploadedAt: Date;
}

export interface NewClipRecord {
  sessionId: string;
  eventId: string;
  storageKey: string;
  fileSize: number;
  duration: number | null;
  fileHash: string;
}

export interface ClipRepository {
  /** True only when the event belongs to a session owned by `userId`. */
  sessionOwnsEvent(sessionId: string, userId: string, eventId: string): Promise<boolean>;
  findClipByDedup(
    sessionId: string,
    eventId: string,
    fileHash: string,
  ): Promise<ClipRecord | null>;
  findClipById(id: string, userId: string): Promise<ClipRecord | null>;
  createClip(input: NewClipRecord): Promise<ClipRecord>;
  deleteClip(id: string, userId: string): Promise<boolean>;
}
