-- Least-privilege application role for a disposable or staging database.
-- Do not run against production. Retention periods stay in application config
-- until the owner approves them.
--
-- Usage on disposable PostgreSQL 16:
--   create role careloop_app login password '...';
--   \i docs/sql/app-role.sql

revoke all on schema public from public;
grant usage on schema public to careloop_app;

grant select, insert, update, delete on all tables in schema public to careloop_app;
grant usage, select on all sequences in schema public to careloop_app;

-- Audit and deletion evidence should not be truncated by the application role.
revoke truncate on table "AuditEntry" from careloop_app;
revoke truncate on table "DeletionCase" from careloop_app;

alter default privileges in schema public
  grant select, insert, update, delete on tables to careloop_app;
