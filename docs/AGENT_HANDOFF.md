# CareLoop agent handoff

**December 28, 2026 · Central integration branch `work/careloop-e` · HOLD**

Start from the [integration status](INTEGRATION_STATUS.md), [test results](TEST_EXECUTION_STATUS.md) and [remaining work](AGENT_DEPENDENCIES.md). A through D have been integrated on E. Preserve subsequent work on E. Leave hosting disabled and use synthetic data. Review the [current runbook](AUDIT_OPERATIONS.md) for role and migration changes.

## Archived initial assignments

The December 27 instructions below describe the original branch split and its historical evidence. Do not recreate those branches.

**Release on hold** · December 27, 2026, 12:22 PM Eastern · [Code reviewed at 6fea467](https://github.com/sramgiri1/careloop/commit/6fea4670639f73193bdc3a39238ed2e58072d72c)

Use the existing iOS app, widget, API, Prisma history and test suites on `codex/integrated-planner`. Keep the current UI and navigation. Do not export a second app, start from the historical schema commit or create a parallel audit system.

## Original start point

All five assignments were initially unassigned. Give each agent one letter and a separate checkout. A through D can begin independently. E coordinates integration and can collect CI evidence immediately. Use the same handoff commit for all agents.

```sh
git fetch origin codex/integrated-planner
git rev-parse FETCH_HEAD
git switch -c work/careloop-a FETCH_HEAD
```

Replace the final letter with your assignment. Check that the fetched revision contains this handoff. If the branch has advanced, use the agreed handoff SHA in place of `FETCH_HEAD` for the switch. Leave any unrelated local edits intact.

| Assignment | Files owned | First deliverable and acceptance check |
| --- | --- | --- |
| **A · API security** | Server routes and libraries outside C and D, dependency manifests, notification privacy tests | Review the 43 JavaScript results privately. Account for each result, route overlaps to C or D, and add regression coverage for confirmed fixes. Recheck redaction and the dependency scan. |
| **B · iOS and widget** | Swift app, extension, XCTest and UI tests | Review the MobSF and Swift results. Exercise terms, sharing pause, fresh sign-in, account switches and stale widget or notification actions. Verify revoked access and local cleanup with synthetic users. Return simulator results, both visual sizes and a disposition for the orientation warning. Send project-setting changes to E. |
| **C · Account lifecycle** | `src/routes/privacy.js`, `src/lib/deletion.js`, `scripts/resolve-deletion.js`, separate lifecycle tests | Check export scope and fresh sign-in. Test access loss, blocked shared ownership, retries and partial erasure. Preserve independent family records. Prove unresolved steps stay pending and retries are safe. Flag any missing consent or provider evidence. |
| **D · Audit and database** | `src/lib/audit*.js`, `scripts/review-audit.js`, `src/scheduler/index.js`, `test/audit.test.js`, Prisma schema and migrations | Exercise failed writes, recovery, privileged review, role restrictions, expiry and restore on disposable Postgres. Verify both evidence guards, zero schema drift and no sensitive payloads. Record any missing monitoring or independent integrity checks. |
| **E · Integration and release** | CI, `scripts/security/`, Xcode project settings and `ios/project.yml`, shared docs and release register | Recheck queued jobs. Reconcile findings with A and B. Run combined regressions and track each open control with a reviewer and private evidence reference. Require verified API configuration and signed-device evidence before recommending release. |

**Coordination.** D alone writes migrations. C and D agree on receipt states and failure behavior before changing the contract. B and C coordinate API changes before shipping UI changes. E keeps both project configuration files synchronized. Ask the owning agent for cross-cutting edits. Report blockers early.

**Return from each agent** — assignment, base SHA, branch and commit, changed files, checks run and results, skipped checks with reasons, unresolved dependencies and next action. Keep changes on separate branches for review. E reruns the checks on the combined revision and updates this page and the [board](IMPLEMENTATION_KANBAN.md). No production actions, real user data, raw scan reports, secrets or private evidence in Git.

## What already works in the code

- The API records versioned agreement receipts for password and social sign-up and reacceptance. Audit entries use keyed references. They record a mutation or response decision. They cannot establish that a person read a message or received care.
- A linked receiver can pause direct caregiver grants. Resuming leaves revoked grants inactive. Organizer access remains. This covers only one sharing path.
- Privacy & Account supports a limited JSON export of profile, preferences, agreements and membership roles. Export and deletion require recent sign-in. Deletion requests disable ordinary access and start a pending case. **A pending receipt does not establish erasure.**
- The [audit runbook](AUDIT_OPERATIONS.md) covers operator review, ownership, providers, backups and response evidence. Approval of consent scope, retention periods and exceptions is still outstanding.

## Evidence at the code revision above

| Check | Observed result |
| --- | --- |
| [Integrated planner](https://github.com/sramgiri1/careloop/actions/runs/52142769936) | Disposable PostgreSQL 16 upgrade and schema comparison passed. 169 of 169 tests passed. iOS source hygiene, unsigned Release build and artifact checks passed. Simulator regression and compact and standard visual jobs were queued. |
| [Security baseline](https://github.com/sramgiri1/careloop/actions/runs/52142769857) | OSV found zero npm lockfile advisories. CodeQL reported 43 JavaScript product results. Swift was queued. MobSF reported two high, two warning and one informational result. These counts need triage. |
| [MASVS register](CARELOOP_SECURITY.md) | All 24 controls open. Release API origin still points to a placeholder. Scanner completion alone cannot close these gates. |

Recheck [current runs](https://github.com/sramgiri1/careloop/actions) by commit before reporting a pass. Record cancelled or skipped jobs separately. No current production migration, signed-device validation or compliance sign-off is established by this snapshot.

## Reproduce the checks

- **API** — Use Node 22 and a fresh disposable PostgreSQL 16 database. Follow the entire `postgres` job in [planner.yml](../.github/workflows/planner.yml), including the historical schema, ordered migrations and schema diff. Run `NODE_ENV=test RUN_PLANNER_DB_TESTS=1 npm test` only on that fixture. A plain test run can skip database cases. Schema push alone omits the audit guards.
- **iOS** — Use the existing [regression script](../scripts/planner-regression.sh) on macOS with Xcode and disposable data. Follow the same workflow for compact and standard screenshots and the unsigned Release check. Keep physical-device and signing checks separate.
- **Security** — Follow [careloop-security.yml](../.github/workflows/careloop-security.yml). Run `python3 -B scripts/security/test_counts.py` and `python3 scripts/security/masvs.py` for the local reporting checks. Public summaries contain counts. Review detailed findings in an authorized private environment.

## Owner decisions before release

Engineering can start now. The owner should confirm rollout markets and policy reviewers, retention and deletion rules, authorized operators, the hosted API origin, provider setup and the Apple signing and TestFlight path. Use secure configuration for credentials. See [production readiness](PRODUCTION_READINESS.md) for external dependencies. Keep release on hold until the combined build, operational evidence and owner decisions are recorded.
