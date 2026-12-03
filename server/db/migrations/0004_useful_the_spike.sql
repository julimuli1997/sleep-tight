-- Legacy rows without a hash predate required dedup and cannot be represented.
DELETE FROM "session_clips" WHERE "file_hash" IS NULL;--> statement-breakpoint
ALTER TABLE "session_clips" ALTER COLUMN "file_hash" SET NOT NULL;
