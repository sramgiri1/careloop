# Audit coverage inventory

**Integration update** · December 28, 2026
**Branch:** `work/careloop-e`

This is an inventory, not a claim that every event is recorded.

| Event | Current evidence | Gap |
| --- | --- | --- |
| Agreement acceptance | `agreementReceipt` plus auth registration path | Reacceptance is stored. No separate withdrawal event. |
| Registration / login | The API records route-level response decisions, including rejected logins. | These do not identify an unauthenticated person. |
| Password reset | Codes are hashed. Consumption is stored. | Reset completion is not a dedicated audit action. |
| Session revocation | `authVersion` increment on logout/reset/deletion | Covered by token version check. |
| Sharing pause | Receiver can pause caregiver grants | Organizer access remains. One sharing path only. |
| Export | Recent sign-in and a POST /privacy/export response receipt are tested. | Receipt confirms the response decision only. |
| Deletion request | `deletionCase` plus audit `deletion.target` on resolve | Request itself should stay pending until operator evidence. |
| Notification delivery | Attempt, result and suppression are recorded | Payloads are not stored. |
| Scheduler failure | Logged as a static message | No durable failure queue. |
| Reset-code purge | Hourly job logs count only | Integrated. |

## Integrity notes

- Audit writes use keyed aliases. Raw passwords, tokens, reset codes and care notes must not be stored.
- Database role separation and backup restore checks require disposable PostgreSQL and operator credentials. See the [test ledger](TEST_EXECUTION_STATUS.md) for the synthetic role and restore rehearsal.
- `deleteMany` for reset codes is idempotent under duplicate workers.

## Not complete

This inventory does not close Agent D. Production grants, restoration and external deletion replay remain open.
