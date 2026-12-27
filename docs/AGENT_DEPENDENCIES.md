# Agent dependencies

**Updated:** 2026-12-27 15:30 PM Eastern

| From | To | Dependency | Status |
| --- | --- | --- | --- |
| A | E | Fresh CodeQL, OSV and disposable PostgreSQL on `113ad44` / `dfba54c` | OPEN |
| A | D | Schedule `purgeExpiredResetCodes(db)` hourly | OPEN |
| B | E | Swift CodeQL 44–46, MobSF, widget and UI evidence | NOT_STARTED |
| C | B | Privacy UX and deletion confirmation screens | NOT_STARTED |
| C | D | Deletion receipt states and failure behavior | NOT_STARTED |
| D | E | Migration order and disposable Postgres results | NOT_STARTED |
| E | Owner | API origin, proxy hop, pinning, retention approval | OPEN |

A + D: cleanup scheduling is specified in `docs/AGENT_A_SECURITY_TRIAGE.md`.
