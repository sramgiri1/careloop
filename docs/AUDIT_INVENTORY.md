# Audit coverage inventory

**Agent D** · 2026-12-27 16:25 PM Eastern
**Branch:** `work/careloop-d`

This is an inventory, not a claim that every event is recorded.

| Event | Current evidence | Gap |
| --- | --- | --- |
| Agreement acceptance | `agreementReceipt` plus auth registration path | Reacceptance is stored. No separate withdrawal event. |
| Registration / login | Auth routes issue tokens. Failed logins are not audited. | Add failure outcomes only if counsel approves. |
| Password reset | Codes are hashed. Consumption is stored. | Reset completion is not a dedicated audit action. |
| Session revocation | `authVersion` increment on logout/reset/deletion | Covered by token version check. |
| Sharing pause | Receiver can pause caregiver grants | Organizer access remains. One sharing path only. |
| Export | Requires recent sign-in. No export audit action found. | Add `privacy.export` if D and C agree. |
| Deletion request | `deletionCase` plus audit `deletion.target` on resolve | Request itself should stay pending until operator evidence. |
| Notification delivery | Attempt, result and suppression are recorded | Payloads are not stored. |
| Scheduler failure | Logged as a static message | No durable failure queue. |
| Reset-code purge | Hourly job logs count only | Integrated. |

## Integrity notes

- Audit writes use keyed aliases. Raw passwords, tokens, reset codes and care notes must not be stored.
- Database role separation and backup restore checks require disposable PostgreSQL and operator credentials. Not run here.
- `deleteMany` for reset codes is idempotent under duplicate workers.

## Not complete

This inventory does not close Agent D. Migration validation, role separation and recovery queues remain open.
