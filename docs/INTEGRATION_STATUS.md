# CareLoop integration status

**December 28, 2026 · work/careloop-e · application f8fe811 · release HOLD**

Use the [test ledger](TEST_EXECUTION_STATUS.md) for the exact revision, results and live run links. The [defect register](DEFECT_REGISTER.md) records work that is still open. No production deployment or cloud activation.

| Area | Integrated work | Verification left |
| --- | --- | --- |
| A · API | Compatible Fastify plugin and startup regression, explicit trusted proxy addresses and production key checks | Reconcile the remaining scanner result and verify actual routing before deployment. |
| B · iOS | Task metadata compilation fix, large-text layouts, activity summary and People shortcuts | Review fresh simulator captures and signed-device behavior. |
| C · Privacy | Export selection and membership tests, confirmation and deletion guards | Independently verify processor actions and retention policy. |
| D · Audit | Hourly purge, separate maintenance connection, restricted role tests and synthetic restore | Verify deployed identity separation and real recovery procedures. |
| E · Integration | PostgreSQL tests and restore rehearsal in CI, same-branch superseded planner runs cancelled | Finish the [release checklist](RELEASE_READINESS.md). |
