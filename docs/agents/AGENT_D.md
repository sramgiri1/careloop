# Agent D — Database, audit and scheduler

## Development rehearsal on 2026-12-28

The integration work began at `97c619f`. The initial disposable PostgreSQL 16.16 fixture passed 200 tests. A subsequent 208-test run passed the tests but failed the separate restore rehearsal when Prisma lacked permission on CareEvent. After the operator received column access to the appointment ID and creator membership, the rehearsal passed on `e29e57c` with the scheduler and verifier changes in this commit.

- Generated Prisma, pushed the historical schema from `4348de2` into a new database and applied six subsequent SQL migrations. Prisma found no schema difference.
- Ran 210 tests in 16 suites with database tests enabled. All 210 passed with zero skips or cancellations. Overlap tests include a mocked email transport. No external delivery was enabled.
- Verified the SQL roles on the original and restored databases. A custom-format dump and restore preserved the audit count of 67. The local test reproduced the localhost Actions service layout with a fresh cluster and the restore script's CI flag. This was local execution.
- The restored API started with listening disabled, answered a health request and identified its connection as careloop_app. Separate Prisma logins exercised transaction rollback, expired reset-code cleanup, concurrent and repeated recovery yielding a single receipt, reviewer lookup, evidence expiry and operator database erasure. PROCESSORS, BACKUPS and RESPONSE stayed pending.
- Use the PostgreSQL job in `.github/workflows/planner.yml` to repeat the rehearsal. Keep migration credentials separate. Railway's npm start path generates Prisma without running migrations. Run migrations first with the migration role.

## Scheduler behavior and limits

Recurring completion and catch-up share a transaction-scoped PostgreSQL lock per series. The scheduler rereads the seed and preserves the receiver on generated tasks. Archive writes still target unarchived completed records and repeated runs preserve the original archive time.

Digest workers claim a unique user and local date before dispatch. Existing rows are considered complete. An unfinished claim can be retried after five minutes within the configured digest hour. Each attempt uses the same provider idempotency key and rebuilds counts from currently visible tasks. A provider may reject changed content on a retry. Check outstanding claims after the delivery window before considering any manual action. Do not replay uncertain deliveries without provider evidence.

Reminder completion requires the original claim timestamp and status. After fifteen minutes, abandoned delivery and escalation claims become FAILED. This avoids automatic replay when delivery is unknown. Review failures against provider evidence. External delivery, hosted recovery, operational monitoring and approved retention settings remain release dependencies.
