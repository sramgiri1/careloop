# CareLoop defect register

December 28, 2026 · [application evidence](TEST_EXECUTION_STATUS.md)

| ID | Owner | Status | Summary |
| --- | --- | --- | --- |
| DEF-001 | A | Verified | Regression suite includes both multi-user flows. |
| DEF-002 | A | Verified in tests | Public, pre-authentication and authenticated rate checks covered. Deployment proxy verification pending. |
| DEF-003 | A | Review | One JavaScript password hashing result remains. Confirm its exact location privately. |
| DEF-004 | D | Integrated | Hourly reset-code cleanup scheduled. |
| DEF-005 | Owner | Open | Release API placeholder. Hosting remains disabled. |
| DEF-006 | B | Review | Confirm HTTPS behavior against Swift results and a signed build. |
| DEF-007 | B | Open | Privately review MobSF source and transport results. |
| DEF-008 | E | Open | All 24 MASVS controls require evidence. |
| DEF-009 | B | Implemented | Integrated task metadata fix 096e458. Added tests for absent and present names. Check the latest Xcode job. |
| DEF-010 | D | Verified in CI | Removed the conditional role check that silently skipped the audit table. Explicit permission checks and a synthetic restore passed. |
| DEF-011 | D | Verified in CI | Revocation recovery now requests only the inserted evidence ID. A restricted scheduler replayed the queue twice with one trace result. |
| DEF-012 | C and D | Verified in CI | The operator can clear task references and stamp updatedAt. CI checks that editing titles and deleting tasks remain denied. |
