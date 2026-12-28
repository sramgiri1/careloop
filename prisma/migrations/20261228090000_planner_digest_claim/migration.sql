-- Existing entries were inserted only after delivery, so NULL means completed.
ALTER TABLE "DigestLog" ADD COLUMN "processingStartedAt" TIMESTAMP(3);
