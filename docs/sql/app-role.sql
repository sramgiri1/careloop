-- Dedicated PostgreSQL 16 CI database only. Use verify-roles.sql to run
-- in a rolled-back transaction. A preexisting role is an error.
CREATE ROLE careloop_app NOLOGIN;
CREATE ROLE careloop_scheduler NOLOGIN;
CREATE ROLE careloop_operator NOLOGIN;
CREATE ROLE careloop_reviewer NOLOGIN;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO careloop_app, careloop_scheduler, careloop_operator, careloop_reviewer;

-- An explicit list keeps new tables private by default. The API can open
-- erasure cases but cannot dispose of them or erase an account directly.
GRANT SELECT, INSERT, UPDATE, DELETE ON
  "CareCircle", "Invitation", "CareRecipient", "CircleMember",
  "CareRecipientAccess", "CareRecipientEntitlement", "PremiumUpgradeRequest",
  "Task", "TaskComment", "Reminder", "Event", "DigestLog", "CareEvent",
  "CareEventTask", "CareEventViewer", "TaskHandoff", "PasswordResetCode"
  TO careloop_app;
GRANT SELECT, INSERT, UPDATE ON "User", "AuthIdentity" TO careloop_app;
GRANT SELECT, INSERT ON "AgreementReceipt" TO careloop_app;
GRANT INSERT ON "AuditRecovery", "DeletionCase" TO careloop_app;
GRANT SELECT (id) ON "AuditRecovery" TO careloop_app;
GRANT SELECT (id, status) ON "DeletionCase" TO careloop_app;

-- Prisma requests the generated evidence id with INSERT ... RETURNING.
GRANT INSERT, SELECT (id) ON "AuditEntry"
  TO careloop_app, careloop_operator, careloop_scheduler, careloop_reviewer;

-- Maintenance jobs only. Expiry of audit entries is independently guarded
-- by the migration trigger. Deletion case expiry also requires completion.
GRANT SELECT, DELETE ON "AuditRecovery" TO careloop_scheduler;
GRANT SELECT ("expiresAt"), DELETE ON "AuditEntry" TO careloop_scheduler;
GRANT SELECT ("expiresAt", status, "accountId"), DELETE ON "DeletionCase" TO careloop_scheduler;
GRANT SELECT ("expiresAt", "consumedAt"), DELETE ON "PasswordResetCode" TO careloop_scheduler;
ALTER TABLE "DeletionCase" ENABLE ROW LEVEL SECURITY;
CREATE POLICY open_case ON "DeletionCase" FOR INSERT TO careloop_app
  WITH CHECK (status = 'PENDING' AND "accountId" IS NOT NULL AND "expiresAt" IS NULL AND "completedAt" IS NULL);
CREATE POLICY receipt ON "DeletionCase" FOR SELECT TO careloop_app USING (status = 'PENDING');
CREATE POLICY resolution ON "DeletionCase" TO careloop_operator USING (true) WITH CHECK (true);
CREATE POLICY queue ON "DeletionCase" FOR SELECT TO careloop_reviewer USING (status = 'PENDING');
CREATE POLICY expired_case ON "DeletionCase" TO careloop_scheduler USING (
  status = 'COMPLETE' AND "accountId" IS NULL AND "expiresAt" <= (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')
);

-- A reviewer can trace an event or see the pending queue. Only the
-- independent erasure operator can execute resolveTarget.
GRANT SELECT ON "AuditEntry" TO careloop_reviewer;
GRANT SELECT (id, "requestedAt", remaining, status) ON "DeletionCase" TO careloop_reviewer;
GRANT SELECT, UPDATE ON "DeletionCase" TO careloop_operator;
GRANT SELECT, DELETE ON "User", "TaskComment", "Event", "Invitation" TO careloop_operator;
GRANT SELECT ON "CircleMember", "CareRecipient", "Task" TO careloop_operator;
-- Prisma also writes the modification timestamp when clearing a user reference.
GRANT UPDATE ("assigneeId", "completedById", "updatedAt") ON "Task" TO careloop_operator;
GRANT SELECT (id, "creatorMemberId") ON "CareEvent" TO careloop_operator;
