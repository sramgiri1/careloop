# Test execution status

**Updated:** 2026-12-27 15:30 PM Eastern
**Revision:** `dfba54cca39c0b17a7b86e24e5c1ed96fef6bf26` on `work/careloop-e`

| Check | Result | Notes |
| --- | --- | --- |
| `npm test` | PASS | 189/189 |
| `npm audit` | PASS | 0 vulnerabilities |
| `npm ci --ignore-scripts` | PASS | 68 packages |
| Prisma generate | PASS | Client generated |
| Security count unit tests | NOT RUN on this commit | Passed earlier on `113ad44` |
| Disposable PostgreSQL planner job | NOT RUN | Docker/Postgres unavailable here |
| OSV-Scanner | NOT RUN | Binary unavailable here |
| CodeQL JavaScript | NOT RUN | Needs Agent E workflow on this commit |
| CodeQL Swift | NOT RUN | Agent B |
| MobSF | NOT RUN | Agent B |
| iOS unit / UI / visual | NOT RUN | Agent B |

Database-gated tests are not claimed as passed.
