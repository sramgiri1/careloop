# Agent A — API security triage

**Integration update · December 28, 2026.** The one-hop proxy guidance below is historical. Current code ignores forwarded addresses unless the upstream IPs are explicitly listed in `TRUSTED_PROXY_ADDRESSES`. Validate the actual network path and header rewriting before configuring it. See the [latest scan results](CODEQL_RECONCILIATION.md).


**Assignment:** A · API security
**Base SHA:** ae06d103f40753b174292eb19c730b60adaaa4e0
**Branch:** work/careloop-a
**Date:** 2026-12-27

## Scope owned

Server routes and libraries outside the files owned by C (`src/routes/privacy.js`, `src/lib/deletion.js`, `scripts/resolve-deletion.js`) and D (`src/lib/audit*.js`, `scripts/review-audit.js`, `src/scheduler/index.js`, `test/audit.test.js`, Prisma schema and migrations). Dependency manifests and notification privacy tests are in scope.

## Completed on this branch

- Notification preview regression coverage for private, balanced and detailed alerts, email fallback, revoked access and deletion-requested accounts.
- Production rate limiting on public signup, login, social, OAuth start/callback and password-reset routes.
- Authenticated API rate limit in the auth plugin, keyed by user id.
- One-hop `trustProxy` so `req.ip` is the client behind a reverse proxy.
- Idempotent `purgeExpiredResetCodes` with boundary, repeat, failure and concurrency tests.
- Test isolation for synthetic multi-user flows without weakening production limits.

## CodeQL JavaScript review

Source: GitHub Code Scanning on `codex/integrated-planner` at `ae06d103f40753b174292eb19c730b60adaaa4e0`.
Baseline workflow: https://github.com/sramgiri1/careloop/actions/runs/52144589815
43 JavaScript product results. Raw SARIF is not stored in this repository.

| Alerts | Rule | Disposition | Owner | Verification |
| --- | --- | --- | --- | --- |
| 1 | `js/insufficient-password-hash` on `createOAuthState` | False positive. The flagged call is HMAC-SHA256 of an OAuth state payload, not a password hash. Passwords use scrypt with a per-password salt and a timing-safe compare. | A | Code review. No production risk accepted. |
| 7, 8, 9 | `js/missing-rate-limiting` on signup, login, social | Fixed on this branch. Public attempt limit remains 10 per 15 minutes per client address. | A | `test/rate-limit.test.js`. Pending CodeQL re-scan on this branch. |
| 3, 5, 6 | `js/missing-rate-limiting` on OAuth start and callback | Fixed on this branch with the same public attempt limit. | A | Limiter unit coverage. Pending re-scan. |
| 2 | `js/missing-rate-limiting` on the auth plugin | Fixed on this branch. Authenticated requests are limited to 300 per minute per user. | A | `test/rate-limit.test.js`. Pending re-scan. |
| 4, 10–43 | `js/missing-rate-limiting` on appointments, handoffs, users, tasks and circles | Fixed on this branch by the authenticated limiter in the auth plugin. These routes are not public. | A | Pending re-scan. No route-specific limit was added where the shared authenticated limit already applies. |

No finding in this set was closed by independently accepting unresolved production risk.
Swift CodeQL and MobSF results belong to Agent B.

## Rate limiting — production assumptions

- Limits are in-process. Multiple backend instances do not share buckets. A shared store was not added because it would introduce new infrastructure without owner approval.
- Process restart clears buckets. That is fail-open for a short window and is documented here.
- `trustProxy: 1` trusts a single reverse-proxy hop. A second untrusted hop must not be introduced without revisiting this setting.
- Public auth limits are per client address. Legitimate users behind one NAT can share a budget. The 50-user regression uses distinct synthetic addresses; production limits were not raised to make that test pass.
- Authenticated limits are per user id, so a shared address does not lock out a whole household after sign-in.
- Expired buckets are pruned. The map is capped at 10,000 keys.
- `Retry-After` is always at least 1 second. Responses do not echo the client address or account.
- Env overrides are clamped. They cannot disable the limiter or raise auth limits above 20 per window.
- Limit hits are not logged with addresses, emails or care details.

## Password reset-code retention

`purgeExpiredResetCodes(db, now)` deletes codes whose `expiresAt` is before `now` and codes that already have `consumedAt`. A code that expires at exactly `now` is kept. The function is idempotent. Database errors propagate. It does not log code values.

**Not complete as an automated job.** Agent D owns `src/scheduler/index.js`. Requested contract:

- Call `purgeExpiredResetCodes(db)` hourly.
- On failure, leave the job retryable and record a privacy-safe failure count. Do not log code hashes or emails.
- A successful run with zero deletions is normal.

## Notification and authentication privacy

Covered by `test/notification-privacy.test.js`:

- Private and balanced alerts omit the task title.
- Detailed preview still includes it.
- Email fallback stays generic even when the preference is detailed.
- Revoked access cancels the reminder without a sent event.
- Deletion-requested accounts are suppressed.
- Sanitized account responses omit `passwordHash` and `deletionRequestedAt`.

Expired-session revocation is already asserted in the sprint2 logout test. Account-switch push-token clearing remains in `src/routes/users.js`.

## Dependency scan

No lockfile change on this branch. The handoff baseline recorded zero OSV advisory IDs. `npm audit` is recorded in the agent report for this revision. A fresh OSV run against this commit is required before treating the dependency result as current for `work/careloop-a`.

## Remaining blockers

- CodeQL has not been re-run on `work/careloop-a`. Dispositions above are code-review dispositions only. None are scanner-verified.
- Disposable PostgreSQL 16 was not available in this session, so planner database tests were not re-run here.
- Reset-code purge is not scheduled until Agent D wires it.
- Production API origin is still a placeholder.
- Certificate pinning remains an owner decision.

## Integration dependencies

- **B:** Swift cleartext-logging and cleartext-transmission alerts (Code Scanning 44–46) and widget/lock-screen redaction.
- **C:** No privacy-route or deletion-library edits. Deletion-requested suppression already checks `deletionRequestedAt`.
- **D:** Schedule `purgeExpiredResetCodes` hourly. No audit-library or schema edits from this branch.
- **E:** Re-run the security baseline on this branch. Confirm `trustProxy: 1` matches the production proxy hop count. Keep the release API origin gate open until the owner sets it.

## Alert #2 — execution order

Alert #2 (`js/missing-rate-limiting`) was raised against `src/plugins/auth.js` on `ae06d10`, before this branch. On that revision the hook verified the token and loaded the user with no limiter.

On this branch the order is:

1. Public routes return immediately. They are limited in the route handlers.
2. A missing bearer token returns 401 with no token verification and no user lookup.
3. `preAuthTokenLimit` runs, keyed by a SHA-256 fingerprint of the bearer token.
4. `preAuthAddressLimit` runs, keyed by the trusted client address.
5. Only then does the hook call `verifyAccessToken` and `user.findUnique`.
6. After a valid, current account is confirmed, `authenticatedApiLimit` runs per user id.
7. The route handler runs only if none of those limits rejected the request.

This is a code-review disposition. It is **not scanner-verified**. CodeQL has not been re-run on this commit.

## Shared addresses and restarts

Verified by `test/rate-limit-routes.test.js` through real Fastify routes:

- Two authenticated users on the same address do not share a budget. Exhausting one user returns 429; the other still receives 200.
- Public login attempts from one address share the public auth budget. A different address is not affected.
- `resetRateLimits()` models a process restart. A previously limited identity succeeds again because buckets live only in process memory.
- Invalid bearer tokens are rejected before the user lookup.

A household behind one NAT can sign in and use the API independently after authentication. Public signup/login/reset from that same NAT still share the tighter public budgets.

## Distributed limiting and trusted proxies

Current limiter is in-process only.

- Each API instance has its own buckets. N instances multiply the effective limit by about N unless a shared store is added.
- A process restart or deploy clears buckets. That is fail-open until new buckets fill.
- No Redis or other shared store is included. Adding one needs owner approval.
- `trustProxy: 1` trusts exactly one reverse-proxy hop. Production must terminate TLS at that hop and overwrite, not append, a client-supplied `X-Forwarded-For` before it reaches the app.
- If a second proxy is introduced, `trustProxy` must be revisited. Leaving it at 1 behind two hops makes every client look like the inner proxy.
- Do not log raw addresses, tokens, emails or care details when a limit is hit.

## Coordination requested

### Agent D — hourly reset-code cleanup

Please schedule `purgeExpiredResetCodes(db)` hourly from `src/scheduler/index.js`.

- Interface: `purgeExpiredResetCodes(db, now = new Date()) => Promise<{ deleted: number }>`
- Deletes codes with `expiresAt < now` and codes that already have `consumedAt`.
- A code expiring at exactly `now` is kept.
- Idempotent. Database errors must propagate.
- On failure, retry the job and count the failure. Do not log code hashes, emails or care details.
- A zero-deletion run is normal.

This branch does not mark automated cleanup complete. Scheduling is still open.

### Agent E — fresh scans on this commit

Please run, against the exact Agent A commit on `work/careloop-a`:

- CodeQL JavaScript analysis
- OSV-Scanner on `package-lock.json`
- The disposable PostgreSQL 16 planner job from `.github/workflows/planner.yml`

Do not treat the handoff baseline as evidence for this commit. Agent A will reconcile the 43 original findings only after the new CodeQL result is available. Until then every rate-limit disposition remains "remediated in code, not scanner-verified."

## Verification on this revision


| Check | Result |
| --- | --- |
| `npm test` | Passed. 184/184. Previous handoff baseline was 169/169; the prior Agent A revision was 172/174. |
| Focused security tests | Passed. Rate limit, retention and notification privacy. |
| `npm audit` | Passed. 0 vulnerabilities. |
| `python3 -B scripts/security/test_counts.py` | Passed. 3/3. |
| OSV-Scanner | Unavailable in this environment. Not claimed as a current pass. |
| Disposable PostgreSQL planner tests | Unavailable. Docker and PostgreSQL were not present. Not claimed as a pass. |
| CodeQL re-scan on this branch | Not run. Requested from Agent E. No finding is scanner-verified. |

## Integration recommendation

HOLD for release. Ready for review and combination on `work/careloop-a` once E re-scans and D accepts the cleanup contract. Do not merge solely on this document.
