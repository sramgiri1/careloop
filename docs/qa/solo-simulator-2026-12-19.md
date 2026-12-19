# Solo simulator verification — 19 December 2026

Base: `0825b6c` from PR #2, `codex/solo-pilot`. Work used an isolated Git worktree; existing checkouts were left intact. Implementation and independent QA agents reviewed the changes. Only fictional data and newly created simulators were used. No physical iPhone, real account, patient data, merge or deployment was involved.

## Environment and reproduction

Xcode 27.3 (27C47), iOS 26.5 (23F77), iPhone 17 Pro, Debug. The host selects Command Line Tools by default and its first Python executable has an incompatible architecture, so the working invocation is:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
PATH=/usr/bin:/bin:/usr/sbin:/sbin bash scripts/check-solo.sh
node --test test/solo-pilot.test.mjs
```

The script creates and deletes its own simulator. UI launches include `-careloop-private-workspace`; fixture tests use an isolated store and forbid instrumented API calls. The notification-denial test deliberately uses the ordinary private store instead of the fixture.

Final result: script exit 0, **140 unit tests and 7 selected UI tests passed**, no test failures or skips. All discovered solo methods and the routing test had explicit recorded passes. The five synthetic pilot-scoring tests also passed. The retained result bundle contains screenshots from the UI scenarios. Xcode reported a non-fatal diagnostic-collection warning because its helper selected Command Line Tools and could not find `simctl`; test execution, result-bundle creation and disposable-simulator cleanup succeeded. This is not evidence of complete diagnostic capture.

## Change and visual review

At the largest accessibility text size, the native Person picker truncated the selected name to “Fictio…Mum”. Capture/review and briefing now also show the full selected name on a wrapping line. Retained XCTest screenshots show the complete “Fictional Mum” in both locations. Capture, manual review, question detail, briefing and settings screenshots were inspected. Accessibility identifiers make the ownership, timing, edit and delete controls unambiguous to tests.

Added regression coverage for the exact 2027 Madrid gap/fold dates and weekly completion, skipping, individual editing, Codable model persistence and the rolling eight-week horizon.

## Coverage and limits

| SOLO_TESTING gate | Simulator evidence | Still required |
| --- | --- | --- |
| Private entry and traffic | Cold launch, relaunch and private/Circles routing; instrumented API guard | Complete attempted-traffic trace with positive control, background/offline/reconnect trace; the API guard is not a network capture |
| Isolation | Per-person UI briefing checks and domain history isolation; ordinary onboarding route without flag | Account changes, existing authenticated sessions, incoming circle links, diagnostics and test feed inspection |
| Capture and preparation | Draft persistence; manual undated Ask; explicit ownership gate; deadline/event fields retained through completion and reopening | Full exact Madrid Thursday-noon/Friday input exercise in the UI; distinct dates are covered in domain tests |
| History | Edit/complete, repeated briefing, relaunch, explicit checkpoint and delete-history scenario | Repeat on dedicated hardware |
| Timing | 2027 gap rejection/fold offset selection, Madrid/New York DST, weekly exceptions and horizon in model tests | Date-picker error/offset selection UI, travel and time-zone changes on device |
| Alerts | Real notification denial status; earliest-48 and reminder timing model tests | Granted permission, OS pending-request inspection after edits/foreground/time-zone changes, cancellation, overflow and delivery |
| Storage and lifecycle | SQLite round trip, failed-write rollback, unsupported/corrupt schema rejection, backup exclusion attributes, repeated offline erase; source deletion retains confirmed item | Locked file/sidecar protection, interrupted migration/write on copied fixtures, fresh-install/restore behavior, authenticated export/erase and alert cancellation |
| Accessibility | Largest Dynamic Type capture/review/detail/briefing screenshots and reachable workflow controls | Complete VoiceOver flow, authenticated export/deletion, control-size audit and minimum/current OS repetition |

Authenticated export was attempted on the disposable simulator. It reached neither a file picker nor the expected unavailable-authentication error, including a second attempt. This is unresolved, not a successful export or cancellation check. A speculative authentication preflight did not resolve it and was removed. Validate authentication, export cancellation, saved JSON and erase on dedicated hardware before recruitment; investigate any reproduced stall.

The remaining gates above are pilot blockers under SOLO_TESTING.md. These checks do not authorize recruitment, real care decisions, sharing, purchases or paid rollout. Participant/outreach/scoring experiments and incident ownership/consent remain separate requirements.
