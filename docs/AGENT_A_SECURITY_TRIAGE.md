# Agent A — API security triage

**Assignment:** A · API security  
**Base SHA:** ae06d103f40753b174292eb19c730b60adaaa4e0  
**Branch:** work/careloop-a  
**Date:** 2026-12-27

## Scope owned

Server routes and libraries outside the files owned by C (`src/routes/privacy.js`, `src/lib/deletion.js`, `scripts/resolve-deletion.js`) and D (`src/lib/audit*.js`, `scripts/review-audit.js`, `src/scheduler/index.js`, `test/audit.test.js`, Prisma schema and migrations). Dependency manifests and notification privacy tests are in scope.

## CodeQL JavaScript results

The handoff records 43 JavaScript product results from the security baseline run. The GitHub code-scanning API returned no open alerts for this repository through the connected account, so the individual SARIF findings could not be retrieved in this session. A manual review of the owned server routes and libraries was performed against the classes of issue CodeQL typically reports for this stack.

### Manual review summary (owned code)

| Area | Finding | Disposition |
| --- | --- | --- |
| Auth token issuance and verification (`src/lib/auth.js`) | HS256 JWT with issuer, audience, subject, issued-at and expiry; authVersion checked on every request | No change. Matches current design. |
| Password hashing (`src/lib/auth.js`) | scrypt with per-password salt and timing-safe compare | No change. |
| Password reset codes | `crypto.randomInt`; codes hashed before storage; prior codes consumed | No change. |
| Auth plugin (`src/plugins/auth.js`) | Bearer required; deletion-requested and version-mismatched tokens rejected | No change. |
| OAuth callback redirect URI (`src/routes/auth.js`) | Falls back to forwarded headers only when `PUBLIC_API_BASE_URL` is unset. Production env validation requires an https public URL. | Accepted for non-production; production is gated. |
| Error responses in routes | Several routes return `error.message` for expected domain errors. Messages are application-controlled strings, not stack traces. | No change in owned routes. |
| Notification content (`src/lib/push.js`) | `private` and `balanced` previews omit task titles and names from the alert. Email always uses a generic subject and body. Access is re-checked at dispatch. Deletion-requested users are suppressed. | Regression tests added. |
| Push token uniqueness (`src/routes/users.js`) | Reassigning a token clears it from other accounts and resets their preview to `private`. | Existing behavior preserved. |
| Dependency lockfile | Handoff records zero OSV advisories. Lockfile and direct dependencies reviewed; no upgrade required for this assignment. | Rechecked; no action. |

### Overlaps routed to other agents

- Account deletion, export scope, and pending-receipt behavior belong to **C**. Notification suppression already checks `deletionRequestedAt`; no change was made to deletion or privacy routes.
- Audit entry shape, privileged review, and scheduler recovery belong to **D**. Notification audit calls use the existing `record` helper and were not modified.
- iOS widget redaction, MobSF, and Swift CodeQL results belong to **B**.

## Regression coverage added

`test/notification-privacy.test.js` now also asserts:

- `private` and `balanced` push alerts never include the task title
- detailed preview still includes the title (positive control)
- email fallback never includes the task title even when the user preference is detailed
- deletion-requested accounts are suppressed without writing an audit entry or returning the sensitive value

## Dependency scan

OSV result from the handoff baseline: zero unique advisory IDs. No lockfile changes were made.

## Remaining risks

- The 43 CodeQL product results could not be individually dispositioned from the private SARIF. E should re-export the counts and, if authorized, share the private finding list so any residual issues in owned files can be fixed or explicitly accepted.
- Production API origin is still a placeholder (tracked by E / MASVS-NETWORK-1).
- Certificate pinning decision remains open (MASVS-NETWORK-2).

## Integration dependencies

- None for this change set. No schema, privacy-route, or audit-library edits.
- B may want the new notification-privacy assertions when validating widget and lock-screen redaction.

## Follow-up enhancements (same branch)

### Auth rate limiting
Public signup, login, and password-reset endpoints now reject excess attempts from the same address with HTTP 429 and a `Retry-After` header.

- Login and signup: 10 attempts per 15 minutes
- Reset request, verify, and complete: 5 attempts per 15 minutes
- Limits are independent per route and per address
- Covered by `test/rate-limit.test.js`

### Retention cleanup
`purgeExpiredResetCodes` removes expired and already-consumed password reset codes and leaves active codes untouched. Covered by `test/retention.test.js`.

Scheduling the cleanup is owned by Agent D (`src/scheduler/index.js`). Suggested cadence: hourly. The function is idempotent.

### Original enhancement list — status from this agent

| Item | Status |
| --- | --- |
| Notification preview redaction tests | Done on this branch |
| Auth rate limiting | Done on this branch |
| Expired reset-code cleanup function | Done; scheduling depends on D |
| Account deletion and export | Already implemented; owned by C. Not modified. |
| Empty states and first-run UX | iOS; owned by B |
| Lock-screen and widget redaction | iOS; owned by B |
| Sentry / production telemetry | Not started; needs an owner decision on the vendor and scrubbing rules |
| Physical-device TestFlight | Requires a signed device; not done here |
| Accessibility pass | iOS; owned by B |
| Certificate pinning decision | Still open; owner decision |
| Production API origin | Still a placeholder; owned with E |
