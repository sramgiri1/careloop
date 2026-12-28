# CareLoop release readiness

**December 28, 2026 · f8fe811 · HOLD**

| Gate | Result |
| --- | --- |
| API and database | 200/200 passed on PostgreSQL 16. Startup, upgrade, role checks and a synthetic restore passed. |
| iOS | See the [test ledger](TEST_EXECUTION_STATUS.md) for the build, device and screenshot status. |
| Security | One JavaScript result, two high and three warning MobSF results, 24 open MASVS controls. No finding dismissed. |
| Privacy and audit | External erasure, deployed access separation, retention approval and provider restore evidence remain open. |
| Beta and distribution | Deferred. The API origin is a placeholder. Signing, APNs and physical-device verification remain open. |

See [integration status](INTEGRATION_STATUS.md) and the [audit runbook](AUDIT_OPERATIONS.md). Production configuration requires separate audit and signing secrets, restricted maintenance credentials and verified forwarding policy. No legal or security certification is implied.
