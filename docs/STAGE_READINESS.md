# Stage readiness

**Updated:** 2026-12-27 16:50 PM Eastern
**Revision:** `b60987d`
**No purchases. No production deploy.**

| Stage | Status | Remaining blockers | External cost |
| --- | --- | --- | --- |
| 1. Development complete | IN PROGRESS | 46 CodeQL findings still open because the scanner does not recognize the custom limiter. MobSF highs not individually reviewed. UI not visually verified. | None |
| 2. Local simulator QA | BLOCKED HERE | No Xcode or simulator in this environment. Unsigned Release previously passed in Actions. Screenshots not retrieved. | None if using existing Mac/CI |
| 3. Free-tier staging | BLOCKED | Railway and Supabase are intentionally disabled. A free local or free-tier host can be used later. Placeholder API origin must stay blocked for production. | Free tier only; not authorized to activate |
| 4. Apple Developer enrollment | BLOCKED | Membership not purchased. Required before signing, TestFlight, or App Store. | Apple Developer fee |
| 5. TestFlight beta | BLOCKED | Needs enrollment, signing, a real API origin, and device checks. | Enrollment plus hosting if a public API is required |
| 6. Production release | HOLD | Domain, hosting, enrollment, scans, MASVS, and owner retention approval remain open. | Domain, hosting, enrollment, monitoring |

Development configuration does not require a purchased domain. Production placeholder protection stays enabled.
