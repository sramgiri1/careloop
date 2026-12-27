-- Least-privilege roles for disposable PostgreSQL 16.
-- Do not apply to production. Retention stays in application config.

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'careloop_app') then
    create role careloop_app login password 'disposable';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'careloop_scheduler') then
    create role careloop_scheduler login password 'disposable';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'careloop_operator') then
    create role careloop_operator login password 'disposable';
  end if;
end $$;

revoke all on schema public from public;
grant usage on schema public to careloop_app, careloop_scheduler, careloop_operator;

-- Application: operational data only. Audit evidence is append-only.
grant select, insert, update, delete on all tables in schema public to careloop_app;
revoke update, delete, truncate on table "AuditEntry" from careloop_app;
revoke truncate on table "DeletionCase" from careloop_app;
grant usage, select on all sequences in schema public to careloop_app;

-- Scheduler: expired reset codes only.
grant select, delete on table "PasswordResetCode" to careloop_scheduler;

-- Operator: deletion-case disposition only.
grant select, update on table "DeletionCase" to careloop_operator;
grant select on table "User", "CircleMember", "CareRecipient", "Task" to careloop_operator;
