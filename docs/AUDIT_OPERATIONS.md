# Account privacy and audit operations

## Deployment gate

This is a control implementation for the API and iOS app. Public release remains on hold. Deploy the migration before enabling these routes. Use a disposable upgraded copy first and record schema validation and rollback results. Never seed or reset a live database. Prisma db push alone omits the PostgreSQL evidence guards. Use migrate deploy for a migrated installation. Check both triggers in the deployed schema. The database owner should be different from the application role.

* Restrict audit and case tables to dedicated database roles. Prohibit TRUNCATE, DDL and trigger changes for service accounts. The API requires evidence insert and the ability to return inserted IDs. Separate operator and scheduler credentials before launch. Do not give organizers, support desks or analytics users access to audit storage.
* Configure a dedicated random AUDIT_REFERENCE_KEY outside source control. Only local development and tests can fall back to the token signing secret with a separate context. Document key rotation and which reference versions are searchable. Protect aliases as personal information. Encrypt transport, database, backups and external evidence stores. Enable independent database access logs for privileged readers.
* Use approved individual access, MFA and time bounds for operator sessions. Never copy the contents of a care record or an exported profile into a support ticket. Do not log request bodies, headers or raw URLs at the reverse proxy. Protect any external ticket and restrict its retention.
* Review historical copies before migrating. The migration removes redundant fields in the Event feed. It does not modify old backups, invent missing permissions or add historical consent. Existing user acceptance fields are historical claims. Only the new receipt has a digest. The source of the current English terms is the versioned iOS LegalTermsView at af3782f. Keep that history available.
* Confirm which purposes need separate, revocable consent. Terms receipts do not authorize sharing someone else's information. Proxy attestation is a claim, not verified legal authority. Do not enable optional secondary processing or unsupported markets on the strength of a terms receipt.
* Review applicable request deadlines, incident and notification duties, exceptions, preservation obligations and post-deletion evidence with privacy counsel. Approve the configured schedules or change them before production. There is no blanket compliance certification.

## Incident and retention checks

An AuditEntry represents a committed mutation or an HTTP response decision. A response does not prove receipt, reading, delivery or actual care. Reference fields are keyed aliases. A single requestId ties entries together. Batch mutations can have counts only. The trail covers the instrumented API and its scheduler. Database consoles, ad hoc scripts and external providers need independent monitoring.

The service schedules recovery every five minutes and expiry daily at 03:17 server time. Review the queue and oldest pending case daily. Alert on any recovery backlog, failed expiry, audit write failure, repeated denial or missing scheduler heartbeat. The default windows are 14 days for delivery, 30 for successful reads, 90 for care and security, 180 for access and oversight. User-linked receipts cascade on account erasure. Family activity has a separate lifecycle. Database guards protect unexpired audit rows against UPDATE and DELETE. They cannot protect against a database owner. Arrange independent integrity checkpoints and restore tests before launch.

## Deletion procedure

1. Use the in-app flow with a fresh sign-in. It creates a PENDING receipt, increments the account session version and stops ordinary account access. Capture a verified response channel in the restricted case system before unlinking the account. If a request comes from a person without a login, verify the subject and representative independently. Route access, correction, portability, restriction, consent withdrawal, disputes and appeals through the privacy process. The in-app JSON contains profile, preferences, agreements and membership roles only.
2. Review shared records and open work with authorized parties. Record accepted transfers or approved closure. Resolve dependent proxy authority, receiver records, authored tasks, assignments, invitations, comments and shared files before erasure. Never auto-promote another member, change authorship to fake consent or erase someone else's independent records. The database step refuses unresolved ownership, linked receivers and authored tasks.
3. Where applicable obtain Apple revocation evidence using the provider workflow. Do not store refresh tokens in the audit system. Verify processor deletion, delivery queues, diagnostic systems, old devices, App Group snapshots, exports and backups. Reapply deletions before any restore becomes accessible. Treat unacknowledged copies as unresolved. The service cannot remove copies exported by the user. Older call journal files are migrated on first authorized load. Never erase files with unverified ownership on shared devices.
4. Only an authorized operator may run the following command for one specific confirmed request. Set PRIVACY_OPERATOR_ID and PRIVACY_EVIDENCE_REF in an approved session. The latter must reference independent evidence of the specific step. The database action is destructive. The other targets are manual attestations and do not call vendor APIs.

       node scripts/resolve-deletion.js RECEIPT TARGET

   Use SHARED_REVIEW and APPLE when requested, then DATABASE, PROCESSORS, BACKUPS and RESPONSE. An external record must outlive the account mapping until required work finishes. Failure leaves the target pending. Verify actual erasure and communicate exceptions or delays. Set APPROVED_CASE_RETENTION_DAYS for RESPONSE using the approved market schedule. Do not mark RESPONSE until all other steps and the actual response are verified. No account reactivation or automatic deadline extension is implied by a pending case.
5. Reconcile completed receipts against independent evidence and expiry. Investigate failed jobs without logging payloads. A preserved exception needs an approved owner, category, basis, next review and release. Until a preservation workflow is deployed, route exceptions to a restricted case process and keep the release gate closed.

## Test evidence

Use the integrated planner CI job with a disposable PostgreSQL database and RUN_PLANNER_DB_TESTS=1. The audit fixture simulates an evidence failure in its own synthetic circle. Do not point it at an existing deployment. Verify agreement text, rejected stale versions, access retries, recovery, absence of sensitive strings, immutable receipts, account isolation, partial deletion, expiry and restore behavior on each release. A successful test run alone cannot verify deployed database permissions, provider actions or legal applicability.

## Restricted review commands

Use an individual, authorized database session on a private terminal. Supply the approved ticket reference as PRIVACY_EVIDENCE_REF. Use the same audit reference key as the API. The queue shows the oldest 100 pending receipts and their unresolved targets. A trace requires a single request UUID and returns up to 100 entries. If review logging fails the command returns no data. Keep independent database activity logging enabled for access outside the commands.

    node scripts/review-audit.js DELETION_QUEUE
    node scripts/review-audit.js TRACE REQUEST_UUID

## Care receiver controls

A linked receiver can inspect caregiver names and pause direct grants under Privacy & Account. Pausing revokes existing caregiver grants in a single transaction. Resuming allows an organizer to issue new grants. It never restores old ones. Organizer access remains and the UI says so. Recheck role and grant at dispatch for queued task notifications. Already delivered notifications and offline widget snapshots cannot be recalled remotely. A pause is limited to these direct grants. It is not a general privacy withdrawal request or a substitute for processing consent.

## Validation environment

Run the database suites sequentially against an isolated PostgreSQL database. The failure test temporarily adds a constraint scoped to a synthetic circle. Running unrelated serializable transactions against the same tables during that test can cause serialization failures. Concurrent request tests inside a suite still run concurrently.

## Role and recovery rehearsal

The PostgreSQL 16 job runs `docs/sql/verify-roles.sql` in a transaction that rolls back on the disposable schema. It creates four non-login roles. The API inserts evidence and receives its ID. The maintenance role handles evidence expiry, reset-code cleanup and revocation recovery. The reviewer traces requests. Only the operator resolves deletion targets. The harness checks the expected denial separately from connection or SQL errors. CI also restores its synthetic database to a second database, compares evidence counts and repeats the role checks there. This does not exercise a hosted backup service or external erasure.

After the restore, `scripts/verify-restored-roles.js` uses four temporary logins with synthetic records to exercise the actual Prisma queries. This is limited to the GitHub Actions test service on localhost. The workflow destroys the service after the job.

For production, provision individual restricted credentials outside Git. Run `npm run migrate:deploy` separately under a migration credential before starting the API. `npm start` does not attempt DDL. The API uses `DATABASE_URL`. Use a different login for `MAINTENANCE_DATABASE_URL` on the same host, port, database and schema with TLS for remote connections. Ordinary reminder and planner jobs retain the application client. Keep migrations and operator access outside both service roles. The disposable SQL fixture is not a production provisioning script. Confirm actual database privileges and network routing before rollout.

The server ignores forwarding headers by default. Configure `TRUSTED_PROXY_ADDRESSES` only after confirming the upstream proxy IP addresses and header handling. Use comma-separated IP literals. Use a dedicated `AUDIT_REFERENCE_KEY` of at least 32 characters, distinct from the token signing secret. The local fallback is unavailable in production.

## Retention configuration

Set AUDIT_READ_DAYS, AUDIT_DELIVERY_DAYS, AUDIT_SECURITY_DAYS, AUDIT_CARE_DAYS, AUDIT_ACCESS_DAYS and AUDIT_OVERSIGHT_DAYS only after policy review. Omitted values use the existing defaults above. Use whole days from 1 through 3650. Deploy identical values to the API, scheduler and operators and restart them together. Invalid values fail startup. Existing evidence keeps its expiry. Recovered revocations use the access window at replay measured from the original event time. Completed deletion cases still require APPROVED_CASE_RETENTION_DAYS separately. These limits are technical bounds, not policy approval.
