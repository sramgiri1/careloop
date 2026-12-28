# Owner decisions

**Updated:** December 28, 2026

| Decision | Recommendation | Alternatives | Cost | Security | If delayed | Can engineering continue? |
| --- | --- | --- | --- | --- | --- | --- |
| Production API domain and host | Set the real HTTPS origin before any beta | Keep placeholder | Hosting cost | Required for ATS and release | Release stays blocked | Yes |
| Railway / Supabase config | Remain disabled during development | New project | Existing plan | Credential separation | Deploy stays blocked | Yes |
| Apple Developer / App Store Connect | Enrollment deferred | New team | Apple fee | Signing identity | TestFlight blocked | Yes |
| APNs and OAuth | Configure production keys outside Git | Delay providers | Provider plans | Token and redirect safety | Push/social blocked | Yes |
| Email sender domain | Verify the CareLoop sender | Keep simulated | Domain/email plan | Delivery trust | Mail stays simulated | Yes |
| Shared rate-limit store | Defer for single instance | Redis or equivalent | New infra | Multi-instance limit multiplication | Single instance remains valid | Yes |
| Trusted proxy | Confirm actual upstream addresses before setting `TRUSTED_PROXY_ADDRESSES` | Ignore forwarding headers by default | None | Client IP accuracy | Shared-IP limits may be wrong | Yes |
| Certificate pinning | Decide pin or explicit accept for beta | Pin now | Rotation cost | MITM resistance | MASVS-NETWORK-2 stays open | Yes |
| Retention schedules | Approve hourly reset-code purge and evidence expiry | Different cadence | None | Data minimization | Hourly purge is wired. Evidence policy still needs approval. | Yes |
| Legal / privacy review | Counsel reviews export, deletion and notices | Delay review | Counsel | Compliance risk | Public release blocked | Yes |
| Monitoring provider | Choose one and require scrubbing | None for beta | Vendor plan | Incident visibility | No production telemetry | Yes |
| TestFlight device access | Provide a signed device path | Simulator only | Device/account | Real APNs/StoreKit | Device checks blocked | Yes |

Engineering continues on all items that do not need these decisions.
