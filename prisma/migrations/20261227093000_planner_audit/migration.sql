ALTER TYPE "EventType" ADD VALUE IF NOT EXISTS 'RECIPIENT_ACCESS_GRANTED' BEFORE 'RECIPIENT_ADDED';
ALTER TYPE "EventType" ADD VALUE IF NOT EXISTS 'RECIPIENT_ACCESS_REVOKED' BEFORE 'RECIPIENT_ADDED';
ALTER TABLE "User" ADD COLUMN "deletionRequestedAt" TIMESTAMP(3);
CREATE TABLE "AuditEntry" (
  "id" TEXT PRIMARY KEY, "recordedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "requestId" TEXT NOT NULL, "revision" INTEGER NOT NULL DEFAULT 1,
  "source" TEXT NOT NULL, "actorRef" TEXT, "actorRole" TEXT, "circleRef" TEXT, "objectRef" TEXT,
  "action" TEXT NOT NULL, "outcome" TEXT NOT NULL, "category" TEXT NOT NULL, "facts" JSONB NOT NULL,
  "expiresAt" TIMESTAMP(3) NOT NULL
);
CREATE INDEX "AuditEntry_expiresAt_idx" ON "AuditEntry" ("expiresAt");
CREATE INDEX "AuditEntry_actorRef_recordedAt_idx" ON "AuditEntry" ("actorRef","recordedAt");
CREATE INDEX "AuditEntry_requestId_idx" ON "AuditEntry" ("requestId");

CREATE TABLE "AgreementReceipt" (
  "id" TEXT PRIMARY KEY, "userId" TEXT NOT NULL, "version" TEXT NOT NULL, "digest" TEXT NOT NULL,
  "locale" TEXT NOT NULL, "method" TEXT NOT NULL, "acceptedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "AgreementReceipt_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE UNIQUE INDEX "AgreementReceipt_userId_version_key" ON "AgreementReceipt" ("userId","version");

CREATE TABLE "DeletionCase" (
  "id" TEXT PRIMARY KEY, "accountId" TEXT, "requestedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "status" TEXT NOT NULL, "remaining" TEXT[], "completedAt" TIMESTAMP(3), "expiresAt" TIMESTAMP(3)
);
CREATE UNIQUE INDEX "DeletionCase_accountId_key" ON "DeletionCase" ("accountId");
CREATE INDEX "DeletionCase_status_requestedAt_idx" ON "DeletionCase" ("status","requestedAt");
CREATE INDEX "DeletionCase_expiresAt_idx" ON "DeletionCase" ("expiresAt");

CREATE FUNCTION careloop_guard_evidence() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' AND OLD."expiresAt" <= (CURRENT_TIMESTAMP AT TIME ZONE 'UTC') THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'Audit evidence is immutable before expiry';
END;
$$;
CREATE TRIGGER audit_guard BEFORE UPDATE OR DELETE ON "AuditEntry"
  FOR EACH ROW EXECUTE FUNCTION careloop_guard_evidence();
CREATE TRIGGER receipt_guard BEFORE UPDATE ON "AgreementReceipt"
  FOR EACH ROW EXECUTE FUNCTION careloop_guard_evidence();

-- Remove redundant sensitive copies from existing activity without changing the source objects.
UPDATE "Event" SET payload = payload - ARRAY['name','email','title','messageId','appleProductId','consentDocumentReference']
 WHERE jsonb_typeof(payload)='object' AND payload ?| ARRAY['name','email','title','messageId','appleProductId','consentDocumentReference'];

CREATE TABLE "AuditRecovery" (
  "id" TEXT PRIMARY KEY, "recordedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "requestId" TEXT NOT NULL, "actorRef" TEXT NOT NULL, "circleRef" TEXT NOT NULL,
  "grantRef" TEXT NOT NULL, "memberRef" TEXT NOT NULL, "subjectRef" TEXT NOT NULL
);
