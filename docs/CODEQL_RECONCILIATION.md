# JavaScript CodeQL reconciliation

**Agent A / Agent E** · 2026-12-27 16:35 PM Eastern
**Scanned revision:** `e28d43874decfc305c467bca0dcbd4b15c2bec09` on `work/careloop-e`
**Source:** GitHub Code Scanning, open alerts

## Counts

| Scan | Missing rate limiting | Insufficient password hash | Total |
| --- | ---: | ---: | ---: |
| Original baseline on `ae06d10` | 42 | 1 | 43 |
| Latest on `e28d438` | 45 | 1 | 46 |

The latest scan is scanner evidence for `e28d438`. It does not close the findings.

## Original 43 against the latest 46

- Alert #1 remains `js/insufficient-password-hash` on `src/lib/auth.js`. It is still the HMAC of the OAuth state payload, not a password hash. Password hashing remains scrypt. Disposition: false positive. Not dismissed in Code Scanning.
- Alerts #2–#43 that remain are the same `js/missing-rate-limiting` class on the auth plugin and authenticated routes.
- Alerts #47–#53 are additional `js/missing-rate-limiting` locations, mostly on public auth routes that already call the custom limiter. CodeQL does not recognize that custom Fastify limiter as rate-limiting middleware.
- No new vulnerability class appeared.

## Why the count rose

The custom limiter is present and covered by route tests. CodeQL still reports the handlers because it looks for a recognized middleware pattern. Adding the limiter therefore did not reduce the scanner count, and the extra auth-route locations increased it from 43 to 46.

## Assignment

- Agent A owns the JavaScript findings. No further code change will close them unless a CodeQL-recognized limiter is introduced or the alerts are formally dismissed after review.
- Do not treat these 46 as scanner-closed.
- Do not independently accept them as unresolved production risk. The control exists; the scanner cannot see it.

## Not claimed

This document does not dismiss alerts, certify MASVS controls, or replace a private SARIF review.
