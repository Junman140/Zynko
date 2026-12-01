# 07 — Risk Register

Status: Living document · Owner: Tech Lead · Last updated: 27 Nov 2026

Scoring: Likelihood (L) and Impact (I) on 1–5; score = L × I. Anything ≥ 12 is a program risk and
must have an owner, mitigation, and trigger. Review at every gate and monthly between gates.

| Score | Band | Handling |
| --- | --- | --- |
| 20–25 | Critical | Stop-the-line; mitigate before proceeding. |
| 12–19 | High | Active mitigation; tracked at every gate. |
| 6–11 | Medium | Mitigation planned; reviewed monthly. |
| 1–5 | Low | Accept; monitor. |

## 1. Critical and high risks

| ID | Risk | L | I | Score | Mitigation | Owner | Trigger |
| --- | --- | --- | --- | --- | --- | --- | --- |
| R-01 | **Windows/macOS NDI runtime and interoperability remain unverified**; the shared loader is implemented but platform runtime libraries are not bundled | 5 | 5 | 25 | PW-2.1/PW-2.2; compile on native Windows/macOS runners; test with installed runtimes and Studio Monitor/OBS/vMix; confirm licensing and packaging path; fallback: explicit product descope decision | Rust/native lead | G2 exit; any platform build or runtime test failure |
| R-02 | **Broken tests + no CI** allow silent regressions | 5 | 5 | 25 | G0: fix/quarantine tests, CI, branch protection; no merge on red | Tech lead | G0 exit; any red `main` |
| R-03 | **God-object architecture** makes every change risky and slow | 5 | 4 | 20 | G1 extraction; file-size limits; review rules; feature freeze in G1 | Tech lead | Any new code in god files; velocity drop |
| R-04 | **USB-C clean output is not device-verified**; Android renderer is implemented, while iOS remains stubbed | 4 | 4 | 16 | PW-3.1; verify clean 1080p and cable-cycle recovery on supported Android/iOS devices or record D-8 scope decision | Mobile lead | G3; device lab shows no output |
| R-05 | **Tokens not in secure storage**; default dev token | 4 | 4 | 16 | PW-2.4 secure storage; remove dev token (PW-2.7); security review | Security/Rust lead | G2; pen-test finding |
| R-06 | **Performance/thermal/endurance** fails in real 4 h shows | 4 | 4 | 16 | PW-4.1/PW-4.2 budgets and soak; thermal-aware behavior; cooling guidance | QA + Mobile | Soak miss; field report |
| R-07 | **Android device fragmentation** (manual controls, lenses, DP Alt Mode) | 5 | 3 | 15 | Capability model; device matrix; supported list; clear unsupported states | Mobile lead | New device class fails matrix |
| R-08 | **Network/Wi-Fi unreliability** in venues | 4 | 4 | 16 | Network guide; wired option; diagnostics; bypass path; impairment tests | QA | Beta event; support tickets |
| R-09 | **NDI licensing/compliance** blocks distribution | 3 | 5 | 15 | Confirm terms in F01/R04; notices; legal review; HX stays off | Owner + Legal | G6; store review |
| R-10 | **Scope creep** delays release | 4 | 4 | 16 | Scope doc + change control; v1.x backlog; gate discipline | Product | Any unplanned feature request |

## 2. Medium risks

| ID | Risk | L | I | Score | Mitigation | Owner | Trigger |
| --- | --- | --- | --- | --- | --- | --- | --- |
| R-11 | Hub as single point of failure during a show | 3 | 4 | 12 | Bypass path; restart restore; runbook drill | Desktop lead | Field incident |
| R-12 | Clock sync accuracy insufficient for multi-camera alignment | 3 | 4 | 12 | Measure LAN/Wi-Fi; adjust algorithm; document limits | Rust lead | G5 measurement |
| R-13 | Capture-card input complexity (Media Foundation/AVFoundation) | 4 | 3 | 12 | Conditional scope D-7; prototype before commit | Desktop lead | G2 decision |
| R-14 | iOS build/test dependency on macOS/Xcode access | 3 | 4 | 12 | Secure CI macOS runner; schedule device tests early | Mobile lead | Missed iOS build |
| R-15 | Store review rejection (foreground service, local network, NDI) | 3 | 4 | 12 | Clear permission text; review notes; pre-submission check | Release lead | Submission feedback |
| R-16 | Key-person dependency (single Rust/native owner) | 3 | 4 | 12 | Pairing; docs; code review; knowledge transfer | Tech lead | Unplanned absence |
| R-17 | Protocol version skew breaks mixed deployments | 3 | 3 | 9 | Current+previous support; skew tests | Rust lead | Release with protocol change |
| R-18 | Generated FRB code drift / hand edits | 3 | 3 | 9 | CI regeneration + diff check; codegen policy | Bridge owner | CI diff |
| R-19 | Supply-chain / dependency vulnerability | 3 | 3 | 9 | `cargo audit`, dependency review, SBOM, pinned versions | DevOps | Advisory |
| R-20 | Privacy/disclosure mismatch (logs, permissions, data safety) | 2 | 4 | 8 | Redaction rules; review forms against behavior; audit | Product + Security | G6 review |
| R-21 | Native FFI memory safety (`unsafe`, raw frames) | 3 | 4 | 12 | Unsafe review; Miri/sanitizers where possible; fuzz; bounds checks | Rust lead | Any `unsafe` change |
| R-22 | NDI HX unavailable limits Wi-Fi quality | 3 | 3 | 9 | Full NDI on wired; document limits; evaluate HX later | Product | Field quality report |
| R-23 | Localization/accessibility added late | 2 | 3 | 6 | Decide D-4 early; budget in G3 | Product | G3 slip |
| R-24 | Documentation drift from shipped behavior | 3 | 2 | 6 | Docs reviewed in release checklist; evidence links | Tech lead | Release review |

## 3. Risk review process

- Review at every gate exit; monthly otherwise.
- Update L/I with new evidence; record the change and date.
- A risk that reaches score ≥ 20 triggers a stop-the-line review with the tech lead and product.
- Accepted risks need a written rationale, an expiry date, and a named owner.
- Closed risks stay in the table for one release cycle with a closure note.

## 4. Risk-to-work-package map

| Risk | Primary mitigation |
| --- | --- |
| R-01 | PW-2.1, PW-2.2, PW-2.3 |
| R-02 | PW-0.1–PW-0.6 |
| R-03 | PW-1.2, PW-1.3, PW-1.7 |
| R-04 | PW-3.1 |
| R-05 | PW-2.4, PW-2.7 |
| R-06 | PW-4.1, PW-4.2 |
| R-07 | PW-5.1, PW-5.2 |
| R-08 | PW-5.2, PW-5.4 |
| R-09 | PW-6.2 |
| R-10 | Scope change control |
| R-11 | PW-5.4, PW-3.6 |
| R-12 | PW-4.1, PW-5.1 |
| R-13 | PW-2.6 |
| R-14 | CI macOS runner |
| R-15 | PW-6.2 |
| R-16 | PW-1.1–PW-1.7 documentation |
| R-17 | PW-2.5 |
| R-18 | CI codegen check |
| R-19 | CI `cargo audit` / dependency review |
| R-20 | PW-4.4, PW-6.2 |
| R-21 | PW-4.4, PW-4.5 |
| R-22 | Product decision |
| R-23 | D-4 |
| R-24 | Release checklist |
