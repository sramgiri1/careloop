# JavaScript CodeQL reconciliation

**Updated:** December 28, 2026

| Scan | Result |
| --- | --- |
| Original baseline | 43 open |
| `e28d438` | 46 open |
| [ebf9e0b](https://github.com/sramgiri1/careloop/actions/runs/52288906394/job/161707442575) | 1 product result |
| [4f2a469](https://github.com/sramgiri1/careloop/actions/runs/52290099057/job/161711370560) | 0 rate limiting, 1 password hashing, 0 other |
| [f8fe811](https://github.com/sramgiri1/careloop/actions/runs/52290348052/job/161712226318) | 0 rate limiting, 1 password hashing, 0 other |

The summary now groups the two original rules with fixed labels. The remaining result is in the password hashing category. The historical [triage](AGENT_A_SECURITY_TRIAGE.md) points to the OAuth state HMAC. Confirm the current location in the private report before deciding whether it is the same finding. No alert has been dismissed.

The Fastify 5 / rate-limit 9 mismatch was a startup blocker. `@fastify/rate-limit` is now 10.3.0, which registers on Fastify 5.12.10. `ban` is `-1`, so an exceeded global limit stays HTTP 429 with Retry-After. `0` would have returned 403.

The latest scan and API startup check include this dependency correction.

## Integration review from 97c619f

The private GitHub SARIF for JavaScript analysis 2499596542 (f8fe811) was inspected by rule ID and physical location. The sole result, `js/insufficient-password-hash` at `src/lib/auth.js:119` in that revision, signs the encoded OAuth state with HMAC-SHA256 using the server secret. The input consists of provider, callback scheme, random nonce and issue time. No user password enters that operation. This is a false positive for that use. No rule was disabled and no alert was dismissed. The separate password path uses scrypt (N=16384, 16 random salt bytes, 64 output bytes) and timing-safe comparison. New sprint2 tests verify salt uniqueness, correct and incorrect passwords, state expiry, tampering, format and callback restrictions.

Swift analysis 2496427882 on integration commit 1139a6b had zero results. It predates subsequent Swift changes. Both languages require fresh CI on the integrated revision. Never carry these counts forward as final CI results.

Local npm audit and OSV-Scanner 2.8.1 each reported zero vulnerabilities or advisory IDs on the 97c619f lockfile (70 packages scanned by OSV). The focused Node run after 35a8fb9 covered sprint2, env, rate-limit*, notification-privacy and bootstrap, 154 passed, zero failed or skipped. Provider responses were simulated. Live provider interoperability remains open. See [Google token claims](https://developers.google.com/identity/openid-connect/reference) and [Meta token validation](https://developers.facebook.com/docs/graph-api/reference/debug_token).
