-- Each check must succeed. A missing table, connection error or syntax
-- error fails the job. Only an expected privilege error counts as denial.
\set ON_ERROR_STOP on
BEGIN;
\ir app-role.sql
SET LOCAL ROLE careloop_app;
INSERT INTO "AuditEntry" (id, "requestId", source, action, outcome, category, facts, "expiresAt")
  VALUES ('role-test','synthetic','api','check','success','read','{}',CURRENT_TIMESTAMP + interval '1 day')
  RETURNING id;
INSERT INTO "DeletionCase" (id, "accountId", status, remaining)
  VALUES ('pending-test','synthetic','PENDING','{DATABASE}') RETURNING id, status;
DO $$
BEGIN
  BEGIN
    PERFORM facts FROM "AuditEntry";
    RAISE EXCEPTION 'app read audit payloads';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    DELETE FROM "AuditEntry" WHERE false;
    RAISE EXCEPTION 'app could delete audit evidence';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    UPDATE "DeletionCase" SET status = 'COMPLETE' WHERE false;
    RAISE EXCEPTION 'app could complete a deletion case';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF has_table_privilege(current_user, '"AuditEntry"', 'TRUNCATE,UPDATE')
     OR has_table_privilege(current_user, '"AgreementReceipt"', 'DELETE,UPDATE,TRUNCATE')
     OR has_table_privilege(current_user, '"User"', 'DELETE')
     OR has_table_privilege(current_user, '"AuditRecovery"', 'DELETE,UPDATE')
     OR has_table_privilege(current_user, '"DeletionCase"', 'DELETE,TRUNCATE') THEN
    RAISE EXCEPTION 'unexpected app privileges';
  END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE careloop_reviewer;
DO $$
BEGIN
  IF NOT EXISTS (SELECT facts FROM "AuditEntry" WHERE id = 'role-test')
     OR NOT EXISTS (SELECT remaining FROM "DeletionCase" WHERE id = 'pending-test')
     OR has_table_privilege(current_user, '"DeletionCase"', 'UPDATE,DELETE')
     OR has_column_privilege(current_user, '"DeletionCase"', 'accountId', 'SELECT') THEN
    RAISE EXCEPTION 'review scope failed';
  END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE careloop_scheduler;
DO $$
BEGIN
  DELETE FROM "DeletionCase" WHERE status = 'PENDING';
  IF FOUND THEN RAISE EXCEPTION 'scheduler removed a pending case'; END IF;
  BEGIN
    DELETE FROM "AuditEntry" WHERE id = 'role-test';
    RAISE EXCEPTION 'scheduler removed unexpired evidence';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'Audit evidence is immutable before expiry' THEN RAISE; END IF;
  END;
  IF has_column_privilege(current_user, '"PasswordResetCode"', 'codeHash', 'SELECT')
     OR has_table_privilege(current_user, '"User"', 'SELECT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'unexpected maintenance privileges';
  END IF;
END $$;
DELETE FROM "PasswordResetCode" WHERE "expiresAt" < now() OR "consumedAt" IS NOT NULL;
RESET ROLE;
SET LOCAL ROLE careloop_operator;
DO $$
BEGIN
  IF NOT has_column_privilege(current_user, '"CareEvent"', 'creatorMemberId', 'SELECT')
     OR has_column_privilege(current_user, '"CareEvent"', 'title', 'SELECT')
     OR has_table_privilege(current_user, '"CareEvent"', 'DELETE,TRUNCATE') THEN
    RAISE EXCEPTION 'operator appointment ownership check is not narrowly scoped';
  END IF;
  IF has_column_privilege(current_user, '"Task"', 'title', 'UPDATE')
     OR has_table_privilege(current_user, '"Task"', 'DELETE,TRUNCATE') THEN
    RAISE EXCEPTION 'operator could rewrite or delete tasks';
  END IF;
END $$;
UPDATE "DeletionCase" SET status = 'COMPLETE', "accountId" = NULL,
  "completedAt" = CURRENT_TIMESTAMP - interval '2 days', "expiresAt" = CURRENT_TIMESTAMP - interval '1 day'
  WHERE id = 'pending-test';
RESET ROLE;
SET LOCAL ROLE careloop_scheduler;
DO $$
BEGIN
  DELETE FROM "DeletionCase" WHERE status = 'COMPLETE' AND "accountId" IS NULL AND "expiresAt" <= now();
  IF NOT FOUND THEN RAISE EXCEPTION 'scheduler failed to expire a completed case'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
\echo 'Verified API, reviewer, maintenance and operator permissions on disposable PostgreSQL'
