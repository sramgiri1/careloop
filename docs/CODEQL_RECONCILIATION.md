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
