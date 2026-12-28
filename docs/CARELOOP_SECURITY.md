# CareLoop security review

Use [OWASP MASVS 2.1](https://mas.owasp.org/MASVS/) and the [MAS testing guide](https://mas.owasp.org/MASTG/) with synthetic accounts. This is a review register, not certification. Each row stays open until a reviewer records a build ID, result and private evidence reference or a justified scope decision. Keep screenshots of sensitive data, raw reports and credentials out of the public repository and Actions artifacts.

## Review criteria

| Control | Evidence to collect before sign-off | Status |
| --- | --- | --- |
| MASVS-STORAGE-1 | Verify Keychain access on device after reboot, journal file protection, backup exclusions and logout cleanup. | Open |
| MASVS-STORAGE-2 | Verify redaction on locked widgets, notification previews, logs, backups and application switcher. | Open |
| MASVS-CRYPTO-1 | Review system cryptography usage for tokens, local notes and exports. | Open |
| MASVS-CRYPTO-2 | Record key creation, storage, rotation, recovery and deletion policies for each protected store. | Open |
| MASVS-AUTH-1 | Verify session expiry, sign-out, two-circle access and grant revocation for separate test accounts. | Open |
| MASVS-AUTH-2 | Check device authentication, cancellation and fallback for protected exports. | Open |
| MASVS-AUTH-3 | Review identity confirmation before account deletion, export and access changes. | Open |
| MASVS-NETWORK-1 | Confirm the signed build's HTTPS endpoint and ATS policy, including whether local networking is needed. | Open |
| MASVS-NETWORK-2 | Document identity pinning decision and certificate rotation for owned endpoints. | Open |
| MASVS-PLATFORM-1 | Check URLs, widget actions and notification taps after account changes and revoked access. | Open |
| MASVS-PLATFORM-2 | Inventory embedded web views and authentication redirects. Document scope if no web view ships. | Open |
| MASVS-PLATFORM-3 | Review keyboard, clipboard, app switcher and sensitive screen presentation on a locked device. | Open |
| MASVS-CODE-1 | Verify minimum supported OS and security update policy for the app and extension. | Open |
| MASVS-CODE-2 | Exercise the upgrade path from an older supported build and confirm minimum version enforcement policy. | Open |
| MASVS-CODE-3 | Review shipped iOS frameworks and dependency inventory. The OSV npm result covers the server separately. | Open |
| MASVS-CODE-4 | Review CodeQL Swift results and tests for validated input, dates, links and role changes. | Open |
| MASVS-RESILIENCE-1 | Document device integrity assumptions, platform restrictions and risk decisions. | Open |
| MASVS-RESILIENCE-2 | Inspect signing, provisioning and entitlements for the app and widget in the distributed archive. | Open |
| MASVS-RESILIENCE-3 | Review release symbols, debug feature exclusions and need for additional static analysis resistance. | Open |
| MASVS-RESILIENCE-4 | Review debugger entitlements and runtime integrity requirements for the production threat model. | Open |
| MASVS-PRIVACY-1 | Compare collected fields, SDKs and permissions to minimum care coordination needs. | Open |
| MASVS-PRIVACY-2 | Review stable identifiers and third-party data sharing against the disclosure inventory. | Open |
| MASVS-PRIVACY-3 | Match privacy notices and App Store disclosures to the actual release data flows. | Open |
| MASVS-PRIVACY-4 | Confirm consent withdrawal, export, deletion and retention across devices and backend records. | Open |

## Interpreting automation

A successful job indicates a completed check. The summary separates scanner findings, incomplete execution, and open manual review. No automated result constitutes approval to release. Triage findings privately, record fixes or accepted risks, and rerun on the fixed revision.

- CodeQL analyzes JavaScript and the Swift Release build. Review results in GitHub code scanning for the scanned ref.
- MobSF runs inside an ephemeral container without network access. It inspects the tracked iOS source ZIP and its scorecard. It does not assess the signed IPA or runtime behavior. Network-dependent reputation checks are outside scope.
- OSV-Scanner checks the npm lockfile against published advisories. Package metadata is queried against OSV. To review the full dependency report locally use OSV-Scanner v2 with the same lockfile.
- The MASVS job validates the register and a limited set of configuration properties. The existing planner suite provides separate evidence through widget redaction, shortcut authorization, private appointment and revoked-access tests. Record the workflow run and fixture scope during review.

## Private triage

Use the exact commit listed on the workflow. CodeQL findings are grouped by their primary location. Test code can still point to behavior that affects the application. Review the GitHub Security tab with the branch filter set to the scanned branch.

For the npm report, use OSV-Scanner v2.8.1 locally with `osv-scanner scan source --lockfile=package-lock.json`. Prioritize supported dependency upgrades and rerun regression tests. An advisory ID can cover multiple package versions. The workflow counts each ID once and assigns each affected name/version pair to direct runtime, transitive runtime, development-only or unclassified, in that order.

For the MobSF scorecard, use Docker and `bash scripts/security/mobsf.sh --local-scorecard` from the checkout root. This optional local mode writes a restricted, unique file under the user's home directory. Treat it as sensitive and remove it after review. It is disabled in CI. The automated job prints only counts with fixed category labels. A source scorecard does not demonstrate runtime impact.

## Integration evidence from 97c619f

The private Docker MobSF 4.7.1 source review identified two high findings, three warnings, one informational and zero hotspots. The first cold start timed out on its readiness request. The scanner now retries read timeouts during readiness only. The completed rescan on ec7c1d7 reported one high, two warnings, two informational and zero hotspots.

- High transport finding fixed. Release app and widget use default ATS. Debug permits HTTP only for 127.0.0.1 per [Apple’s IP exception guidance](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking). The Debug exception is now informational. The register check compares both plists and checks their build configurations. Release hygiene rejects bundled Debug plists or ATS overrides.
- High source finding reviewed as a false positive. The constant in APIClient.swift names a Keychain account. The runtime bearer value comes from KeychainStore.get. No credential is embedded in the string. No suppression added.
- Keychain warning fixed for newly stored tokens with WhenUnlockedThisDeviceOnly. Commit 63eb82c also migrates preexisting items on read. Signed device lock and reboot verification remains open.
- IP warning is the loopback literal used to validate local URLs. It reveals no private server address.
- Journal warning remains open for device evaluation. LAContext authenticates device ownership before exporting or deleting a question. The session is checked again after authentication. This check alone does not cryptographically bind decryption to hardware. File protection, backup exclusion and the locked-device threat model require device evidence.
- App Group is intentional for the planner widget. Both entitlements name one group. Review signed provisioning and cross-account cleanup before distribution.

### Evidence by MASVS family

All register rows remain open pending their complete evidence. These observations cover source and synthetic tests only.

| Controls in row order | Current evidence and limits |
| --- | --- |
| STORAGE 1–2 | CallJournal and PlannerSnapshot use atomic writes, complete protection and backup exclusion. API responses specify no-store. Notification privacy has synthetic tests. Verify locked previews and switcher exposure physically. |
| CRYPTO 1–2 | Security framework protects bearer storage. Journal JSON relies on file protection. The Keychain migration does not establish recovery or rotation policies. |
| AUTH 1–3 | Node regression covers revocation and permissions. Journal uses deviceOwnerAuthentication with session rechecks. Test device cancellation and step-up requirements for account-wide operations separately. |
| NETWORK 1–2 | ATS remediated as above. Release endpoint remains a placeholder. Pinning and rotation depend on the actual origin. |
| PLATFORM 1–3 | Notification actions require authentication. No WKWebView or UIWebView found in product Swift. SocialAuthSession uses ASWebAuthenticationSession and the registered careloop scheme. Review OS callback routing and keyboard/switcher behavior on device. |
| CODE 1–4 | iOS 16 app and 17 extension targets. Product Swift imports Apple frameworks only, with no remote Swift packages in the project. Update policy, older-build migration, signed inventory and fresh final Swift analysis remain pending. |
| RESILIENCE 1–4 | No committed get-task-allow privilege. Release hygiene checks fixture exclusion. Device integrity policy, signed entitlements, distributed symbols and runtime hardening need review. |
| PRIVACY 1–4 | Account, invitation, notification, provider identity and export flows require data inventory. App Group and Apple frameworks reviewed at source. Confirm notices, stable IDs, processor/backup handling and withdrawal across devices before distribution. |

A third scan after the Keychain migration on the 948ecbe product source reproduced the ec7c1d7 totals. XcodeGen regeneration in a temporary checkout passed the same MASVS configuration checks as the committed project. The isolated source hygiene check passed. An automatically discovered older local Release artifact failed the new ATS rule and cannot serve as build evidence. Use the explicit path of the newly built application for the artifact check.
