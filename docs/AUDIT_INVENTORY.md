# Audit coverage inventory

Review of the integration branch, December 28, 2026. See [operations](AUDIT_OPERATIONS.md) for deletion and recovery and [test execution](TEST_EXECUTION_STATUS.md) for revision-specific evidence.

The Fastify hook assigns a request ID before authentication. The response receipt uses the method and route template, HTTP status, outcome, server timestamp, verified actor alias where known and a limited set of aliased route IDs. Circle routes add a role lookup. A response records the server decision only. The audited Prisma proxy commits top-level writes and their evidence together. Nested writes and cascading deletes do not each generate a separate entry. Bulk writes can have a count only. Unauthenticated denials do not attribute an identity to a supplied email.

| Lifecycle | Evidence and limits |
|---|---|
| First launch and agreements | Local screens do not establish acceptance. Successful signup and review write a versioned English terms receipt with method, timestamp and digest. A repeat review returns the existing receipt. The canonical iOS digest has a regression test. No independent privacy-notice withdrawal history or proof of acceptance by legacy accounts. |
| Registration, sign-in and failures | User creation and identity writes, verified principal on success, security receipts for rejected responses. OAuth redirects do not prove the app redeemed a grant. |
| Logout, reset, session and preferences | User change flags include authVersion, passwordHash and pushToken field names only. Reset consumption and invalidation are transactional. A POST reset response correlates with the committed changes. No code, password, hash value or token belongs in facts. |
| Circles, invitations, membership and roles | Route receipts plus careCircle, invitation and circleMember mutations. Tracked single changes can include prior role/status. Nested membership creation is covered by the parent operation. |
| Receiver, consent and access | careRecipient, entitlement and grant changes include aliased authority references when returned. Pausing revokes grants. Resuming does not reinstate them. Recovery keeps the original event time and author. An attestation is a claim, not independent verification. |
| Tasks, appointments and handoffs | Task status and assignee changes, comment writes, careEvent links/viewers and handoff decision allowlist. Titles, notes, summaries and comment bodies are excluded. Private local journal changes are outside the server trail. |
| Notifications and scheduled work | Suppression, attempt and result for task notifications, reminders, digest claims, recovery and evidence expiry. Delivery is distinct from reading. Review abandoned jobs and provider evidence separately. |
| Export | Recent sign-in and own-profile/membership scope. The response receipt does not establish download or later handling. |
| Account closure | PENDING request disables sessions. Operator steps require evidence references. Database erasure checks shared ownership, receiver authority, authored tasks and appointments. Processor, backup and final response steps remain separate. Completed cases expire only with configured retention. |
| Privileged operations | Restricted reviewer trace and queue actions, operator evidence and scheduled expiry are recorded. Independent database console logs, external processor records, restore replay, signed-device storage and approved policy remain outstanding. |

Evidence tests include audit.test.js, audit-policy.test.js, privacy-lifecycle.test.js, planner-db.test.js, scheduler-db.test.js, notification-privacy.test.js, sprint2.test.js and the four-login restore verifier. Coverage differs by path. A successful aggregate run does not imply individual end-to-end verification of every row.
