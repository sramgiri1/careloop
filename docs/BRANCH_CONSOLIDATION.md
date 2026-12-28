# Branch audit · 28 December 2026

Fetched and pruned origin. Counts compare each tip to integration 97c619f using merge-base and left/right rev-list. git cherry found no patch-equivalent unique commits. All zero-ahead tips are exact ancestors, so they require no conflict resolution or additional merge.

| Remote ref | Tip | Ahead | Behind | Work and disposition |
|---|---|---:|---:|---|
| main | 4348de2 | 0 | 66 | Preserve as rollback point |
| codex/integrated-planner | ae06d10 | 0 | 36 | Planner, journal, widgets and automation included. Draft #3 open |
| cursor/fix-taskrow-meta-line-6dfa | 096e458 | 0 | 5 | Task metadata fix included |
| work/careloop-a | 113ad44 | 0 | 32 | Authentication protections included |
| work/careloop-b | 670eca9 | 0 | 15 | Onboarding and UI included |
| work/careloop-c | 8e9ea8a | 0 | 15 | Deletion guards included |
| work/careloop-d | e42dfb1 | 0 | 15 | Audit roles included |
| work/careloop-e | 97c619f | 0 | 0 | Active integration |
| codex/careloop-private-entry | c12dfb4 | 1 | 66 | Preserve draft #1, base for #2 |
| codex/solo-pilot | 268d2f9 | 4 | 66 | Preserve draft #2 and independent offline work |

Both experiments diverge at 4348de2. git merge-tree reports conflicts in CareLoopApp.swift, ModelTests.swift and project.yml, plus project.pbxproj for solo. c12dfb4 gates session restoration. 6e94b18 adds a separate offline workspace with dictation, reminders and briefings. 0825b6c adds isolation tests and pilot evaluation. 268d2f9 addresses name layout and verification. The integrated CallJournal already supports private local questions, atomic protected writes, backup exclusion and call preparation. The solo store operates on separate identities and reminders. Introducing its pre-login routing or duplicating those records without an account ownership and deletion model would bypass the current circle lifecycle. Keep these experiments separate.

Local main has an unpublished marketing commit 274b5ad. Leave it and all existing worktrees intact. No retirement or draft closure before verified post-merge checks and renewed tip, dependency and working tree checks.
