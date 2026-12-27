# CareLoop defect register

**Updated:** 2026-12-27 15:30 PM Eastern

| ID | Owner | Severity | Status | Summary | Evidence |
| --- | --- | --- | --- | --- | --- |
| DEF-001 | A | High | VERIFIED | Rate limiter caused 429 on existing multi-user tests | Fixed in `dcda01b`. 189/189 on `113ad44` and `dfba54c`. |
| DEF-002 | A | High | IMPLEMENTED | Auth hook did expensive work before limiting | Fixed in `113ad44`. Not scanner-verified. |
| DEF-003 | E | High | OPEN | 43 JavaScript CodeQL results lack a fresh scan on the Agent A revision | Baseline run 52144589815 was on `ae06d10`. |
| DEF-004 | D | Medium | OPEN | Expired reset-code purge is not scheduled | Function exists. Scheduler is D-owned. |
| DEF-005 | E | High | OPEN | Production API origin is still a placeholder | MASVS-NETWORK-1. Owner decision. |

No raw scan reports or credentials are stored here.
