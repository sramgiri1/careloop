# Test execution status

**Updated:** 2026-12-27 16:30 PM Eastern
**Revision:** integrated `work/careloop-e` after B, C and D merges

| Check | Result | Notes |
| --- | --- | --- |
| `npm test` | PASS | 194/194 on the combined revision |
| `npm audit` | PASS | 0 vulnerabilities on the earlier integrated install |
| Prisma generate | PASS | Required before route tests |
| Agent C lifecycle tests | PASS | 3/3 |
| Agent D retention job tests | PASS | 2/2 |
| Security count unit tests | NOT RUN on this commit | Passed earlier on Agent A |
| Disposable PostgreSQL planner job | NOT RUN | Docker/Postgres unavailable |
| OSV-Scanner | NOT RUN | Binary unavailable |
| CodeQL JavaScript | NOT RUN | Workflow now includes this branch; no run yet |
| CodeQL Swift | NOT RUN | Workflow now includes this branch; no run yet |
| MobSF | NOT RUN | Docker unavailable |
| iOS unit / UI / visual | NOT RUN | No Xcode |

Unavailable checks are not treated as passed.
