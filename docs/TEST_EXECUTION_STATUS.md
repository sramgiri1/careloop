# CareLoop test execution

**December 28, 2026 · [Application f8fe811](https://github.com/sramgiri1/careloop/commit/f8fe811bf59c920dc49eecec0ffe2d223cc66a1e)**

| Check | Evidence |
| --- | --- |
| [PostgreSQL 16](https://github.com/sramgiri1/careloop/actions/runs/52290348089/job/161712151911) | 200 passed, zero failed, zero skipped. Historical upgrade and schema comparison passed. |
| API bootstrap | The PostgreSQL job registered the production plugins and called /health without opening a port. |
| Database roles | The API, reviewer, maintenance and operator permission checks passed on both the migrated and restored test databases. |
| Prisma with restricted logins | Four independent CI logins exercised a reset-code purge, recovery twice with a single trace entry, queue review, removal of a synthetic account, and expiry with external actions still pending. |
| Recovery | CI restored a synthetic pg_dump into a second database and compared nonzero evidence counts. The audit test exercises revocation recovery and retries. Hosted recovery and reapplication of external erasure requests remain unverified. |
| Privacy | Export route tests check recent sign-in and field selection. The database suite checks the export receipt, membership before and after circle removal, and deletion lifecycle. |
| [OSV](https://github.com/sramgiri1/careloop/actions/runs/52290348052/job/161712226381) | Zero npm advisory IDs. |
| [JavaScript CodeQL](https://github.com/sramgiri1/careloop/actions/runs/52290348052/job/161712226318) | Zero rate limiting results. One password hashing result needs private review. |
| [MobSF source](https://github.com/sramgiri1/careloop/actions/runs/52290348052/job/161712226022) | Two high (source and transport), three warning and one informational. Private review remains open. |
| [MASVS](https://github.com/sramgiri1/careloop/actions/runs/52290348052/job/161712226415) | All 24 controls open. Release API placeholder remains blocked. |
| [Xcode jobs](https://github.com/sramgiri1/careloop/actions/runs/52290348089) and [Swift analysis](https://github.com/sramgiri1/careloop/actions/runs/52290348052) | Mac runner checks were queued when this snapshot was prepared. Use the linked runs for the current results. |

The green database job on 56f529c skipped the old role check because shell quoting changed the table lookup. The replacement uses a dedicated SQL file and fails on missing objects. The first Prisma rehearsal on 4f2a469 exposed an operator permission failure on the modification timestamp. The restricted login test passed after the grant was narrowed to the needed columns including updatedAt. An earlier unsigned Release build on 55f3bcc passed, before the latest UI changes.
