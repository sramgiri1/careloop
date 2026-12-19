# Solo pilot verification

Treat every unrun, unsupported or failed required check as a pilot blocker. Use fictional data, isolated test accounts and a dedicated test device. Keep live sharing, purchases, dictation and extraction disabled for the manual pilot.

## Automated checks on macOS

From the repository root in a complete checkout with Xcode selected, Python 3 and a compatible iOS 16+ iPhone simulator runtime installed, run

```bash
scripts/check-solo.sh
```

The script selects an available model and runtime, creates a disposable simulator and targets its exact ID with parallel testing disabled. Only this new simulator is shut down and deleted on exit. The UI tests reset app session state on first launch. Never run these fixtures against a personal device or existing simulator. A forced kill can leave the printed temporary simulator behind.

The Debug CareLoop scheme must include both CareLoopTests and CareLoopUITests. The script runs the unit target and the methods beginning with testPrivate or testSolo in CareLoopUITests.swift. It checks for explicit passing log lines for the routing test, methods discovered in Solo*Tests.swift and each selected UI method. Review the printed temporary directory's test.log and Solo.xcresult for missing solo suites, skips and failures. Keep artifacts private and discard after review. Record revision, Xcode version, runtime, model, test counts and failures. Compare existing failures with the base revision in a separate checkout. Before any XcodeGen regeneration, compare target membership and schemes in a disposable copy and preserve both test targets.

## On-device verification before recruitment

Use a dedicated test install with the Debug launch argument `-careloop-private-workspace`. Do not pass reset or fixture arguments for persistence checks. Record expected and actual behavior, device, OS, build, operator, date and sanitized evidence per row. Repeat on the minimum supported and current OS. The API guard in UI tests covers only instrumented code paths.

| Gate | Procedure and required result |
| --- | --- |
| Private entry and traffic | Start an app-scoped network trace before cold launch. Validate capture with an intentional test Circles request in a separate control run. With connectivity enabled, choose private mode, type a unique fictional marker, review, save, open the briefing, background, foreground and relaunch. Require zero app requests during private operation, including authentication, push registration and analytics. Inspect attempted connections as well as successful transfers. Repeat offline and reconnect with no queued uploads. |
| Isolation | Search device logs, diagnostic reports, network records, generic alerts and test group feeds for the marker. Require zero matches. Switch to Circles, sign out, change test accounts and reopen. Another account must never see prior private data. Verify ordinary onboarding with the flag off, existing sessions and circle links. |
| Capture and preparation | Save “I’ll book Dad’s Friday ride by Thursday noon. Mum might need a ride Friday.” Review manually. Set Madrid dates explicitly. Confirm Dad's booking deadline and separate Friday event. Keep Mum's question undated and unassigned to any helper. Save an unreviewed draft and reopen offline. Check Today, People, person filtering and visible unknowns. Completing the booking must leave the trip distinct. |
| History | Mark Dad’s call, edit and complete an item, open the briefing twice and relaunch. Expect one latest change and no Mum items. Only explicitly marking the next call clears the change list. Delete the item and check that history stays gone. |
| Timing | In Europe/Madrid reject 02:30 on 28 March 2027 and require offset selection at 02:30 on 31 October 2027. Verify Madrid noon against a New York viewer across differing DST changes. Travel must preserve the instant. Edit, skip and complete individual weekly dates. Verify the next occurrence and eight-week schedule horizon. |
| Alerts | Deny notification permission and check Today and in-app status. Repeat with permission granted. Inspect pending requests after edits, foreground and time-zone changes. Require one generic alert per chosen occurrence, cancellation on completion or deletion, earliest 48 scheduled and overflow disclosed. |
| Storage and lifecycle | Verify file protection and backup exclusion for the database, directory and any sidecars. Interrupt writes and simulate migration failure on copied fixtures. Preserve original data and ensure item and event commit together. Authenticate export, cancel once, then inspect selected JSON. Delete a note offline and retain confirmed tasks without source links. Repeat deletion, erase local data and verify alerts are gone. Fresh install and backup restore must not resurrect private records. |
| Accessibility | Complete capture, confirmation, briefing, export and deletion with VoiceOver and largest Dynamic Type. Verify owner and date labels, accessible errors, 44-point controls, readable status without color and no clipped actions. |

## Pilot decisions

1. Confirm the incident runbook, named operator, consent process and data handling before recruitment. Stop on disclosure or data loss. Resolve, rerun and record evidence before resuming. No real care decisions may depend on the prototype.
2. For the fictional capture exercise require at least 18 of 20 people to independently retrieve both Dad dates and Mum's question, with zero automatic commitments or wrong-person assignments.
3. Approach 20 eligible strangers through opt-in outreach within three founder hours. Count silence and declines. Within seven days of each approach require a pre-call briefing open and self-reported use of one detail. Four activations advance. Fewer stop this version. Report incomplete recruitment separately. Record opaque IDs, outreach, signup, opens, self-report and timestamps only. Keep consent separate, collect no call contents and remove identifiable links after analysis.
4. Counterbalance matched fictional cases against ordinary reminders. Require 14 of 20 faster with no overall accuracy loss. Score person, action and deadline against a preset key. Count failures and five-minute timeouts as incorrect.
5. Randomize consenting participants to identical reminders with or without briefing for four weeks. Use independent commitment logs and weekly checks. Include missed tasks and deadlines before calls. Report missing outcomes as both successes and failures. Require the briefing lower bound for on-time completion to exceed the control upper bound. Otherwise report uncertainty and hold paid rollout. Sharing and purchases require separate release checks.
