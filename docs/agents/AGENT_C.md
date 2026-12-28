# Agent C — Privacy and Account Lifecycle Engineer

- **Assignment:** Agreements, consent, export, deletion, shared ownership
- **Current branch:** `work/careloop-c`
- **Base commit:** `dfba54cca39c0b17a7b86e24e5c1ed96fef6bf26`
- **Latest verified commit:** pending
- **Current phase:** IMPLEMENTED
- **Last updated:** 2026-12-27 16:25 PM Eastern

## Completed

- Reviewed agreement receipts, sharing pause, export and deletion request paths.
- Export now includes the account's own circle id and name. It still excludes other members, notes, tokens and password hashes.
- Added lifecycle tests for changed-session deletion, duplicate pending deletion and export secret exclusion.

## Existing controls confirmed

- Terms acceptance stores version, digest and method.
- Export and deletion require a session issued within five minutes.
- Deletion requires confirmation text and the caller's own account id.
- A pending deletion disables access, clears the push token and starts a case. It does not claim erasure.
- Shared ownership, receiver authority and authored tasks block database erasure until resolved.
- External targets (processors, backups, Apple, response) stay pending until an operator resolves them.

## Remaining

- No iOS deletion/export UI changes. Coordinate with B.
- Legal retention periods are not invented. Owner/counsel still must approve schedules.
- Disposable PostgreSQL lifecycle tests were not run here.

## Tests

- `test/privacy-lifecycle.test.js`: 3/3 passed

## Integration recommendation

READY_FOR_INTEGRATION. Do not describe deletion as complete while external targets remain pending.

## Integration review at 6411082 · December 28

Review covered settings, private question storage and export, agreements, recipient grants, invitation acceptance and appointment ownership. Password accounts must now prove control of their address by redeeming a successfully dispatched password reset before viewing or acting on mailbox invitations. Google and Apple sign-in can establish verification when the provider's verified address matches the bound account. No legacy verification is inferred. No email was sent. Existing reset codes without dispatch evidence require reissue outside the loopback test environment. The test-only fallback does not apply to staging, development or an unset environment. External delivery, account recovery messaging and signed-device verification remain release dependencies.

The account summaries now redact the unscoped primary receiver name outside administrator memberships. Invitation transitions compare the pending row and revision in the transaction. Acceptance claims the invitation before creating membership and checks receiver eligibility again at activation. Membership deletion locks the member and rejects cascading loss of authored appointments. The profile export remains limited to profile, preferences, receipts and memberships. Account deletion is a pending request. Owner-prefixed local journal files are removed on successful request. Older files without proven ownership, other devices, exported files and external backups require separate review.

The focused sprint2 suite passed 141 tests in 13 suites with no failures or skips, including five new privacy checks. The lead records full database and CI results separately. Keep release on hold.
