# CareLoop defect register

**Updated:** 2026-12-27 16:30 PM Eastern

| ID | Owner | Severity | Status | Summary | Evidence |
| --- | --- | --- | --- | --- | --- |
| DEF-001 | A | High | VERIFIED | Rate limiter caused 429 on existing multi-user tests | Fixed in `dcda01b`. Covered by later full-suite passes. |
| DEF-002 | A | High | IMPLEMENTED | Auth hook did expensive work before limiting | Fixed in `113ad44`. Not scanner-verified. |
| DEF-003 | E | High | OPEN | 43 JavaScript CodeQL results lack a fresh scan on the integrated revision | Baseline was on `ae06d10`. |
| DEF-004 | D | Medium | INTEGRATED | Expired reset-code purge was not scheduled | Hourly job landed in `445dacb` and is on `work/careloop-e`. |
| DEF-005 | E | High | OPEN | Production API origin is still a placeholder | MASVS-NETWORK-1. Owner decision. |
| DEF-006 | B | High | IMPLEMENTED | Non-local API origin could be cleartext | HTTPS required except local hosts in `ab99370`. Not scanner-verified. |

No raw scan reports or credentials are stored here.
