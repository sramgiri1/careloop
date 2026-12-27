# JavaScript CodeQL reconciliation

**Updated:** 2026-12-27 17:15 PM Eastern

| Scan | Result |
| --- | --- |
| Original baseline | 43 open |
| `e28d438` | 46 open |
| Latest owner-verified scan | 1 open |

The drop from 46 to 1 is owner-verified Actions evidence. This session has not retrieved the remaining alert id. It is not dismissed.

The Fastify 5 / rate-limit 9 mismatch was a startup blocker. `@fastify/rate-limit` is now 10.3.0, which registers on Fastify 5.12.10. `ban` is `-1`, so an exceeded global limit stays HTTP 429 with Retry-After. `0` would have returned 403.

A fresh scan after this dependency correction has not run yet.
