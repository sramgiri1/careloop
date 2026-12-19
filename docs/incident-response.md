# CareLoop pilot incident response

**Current limit — fictional records only.** No release, participant recruitment, external notices or real data collection are authorized by this document.

## Before a real-data pilot

The release owner records the incident lead, backup, privacy reviewer, support contact, affected build IDs, test evidence and approval date in the private release record. Leave the pilot closed if any role or sign-off is missing. Confirm data protection and backup exclusion on a physical device, test authenticated export and erasure, verify the disposable simulator report, inspect logs and network traffic for synthetic markers and rehearse a failed restore. Review the current consent text, withdrawal procedure, study deletion date and existing backend readiness checklist. Keep clinical integrations out of scope.

## Triage and containment

1. For exposed notes, incorrect recipient, data loss, unexpected server traffic, stale reminders or an unauthorized charge, stop the affected test and new enrollments. Record UTC time, build, device class, reproducible steps and affected capability. Keep participant identifiers, notes, tokens, recordings and screenshots out of GitHub issues, analytics and public logs.
2. The incident lead opens a restricted case. Identify whether private on-device storage, exported copies or a circle service is involved. Preserve only necessary redacted evidence with access history. Escalate suspected disclosure to the designated privacy reviewer immediately. The reviewer determines applicable actions and deadlines and records the basis. Use approved communication channels only.
3. For private records, stop distributing the affected build. Do not uninstall or reset an affected installation to troubleshoot. Local data has no server restore path. Do not promise remote deletion of an exported file. For missed reminders, advise the tester through the approved support process to verify commitments independently. For circle access, isolate the affected service or revoke the affected grant under the deployment runbook. Never revoke unrelated access.
4. A launch argument affects a future launch only. It cannot remotely disable an installed build. Preserve read, export and delete functionality where safe. Do not downgrade a database in place. Reproduce on a disposable copy with synthetic inputs.
5. The incident lead verifies the fix on the failing case and relevant regression suite. Review affected device and service scope, purge windows and remaining risks with the release owner and privacy reviewer before restarting. Record approvals, root cause, follow-up owners and dates. Close only after checking the remediation and any required communications.
