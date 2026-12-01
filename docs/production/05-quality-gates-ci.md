# 05 — Quality Gates and CI

Status: Draft · Owner: Engineering + QA · Last updated: 27 Nov 2026

This document defines the automated and manual checks that every change and every release must
pass. It turns the audit findings into enforceable rules.

## 1. Non-negotiables

1. **`main` is always green.** Branch protection requires the full PR pipeline.
2. **No silent failures.** Empty `catch` blocks, skipped tests without a tracked issue, and
   ignored errors fail review.
3. **Generated code is generated.** FRB bindings are regenerated in CI; a diff means the checked-in
   code is stale.
4. **Every behavior change has a test** at the appropriate layer, or a documented reason why only a
   hardware/manual check is meaningful.
5. **No new god files.** Files over ~600 lines need justification and a split plan.
6. **No new `unsafe` without review.** Native/unsafe changes need a second reviewer with FFI
   experience.

## 2. CI pipeline

Repository: GitHub. Use GitHub Actions (or equivalent) with a self-hosted runner pool for
macOS/Windows/device jobs as needed.

The local PR checks are implemented in [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml).
The Rust license/dependency policy is in [`core/deny.toml`](../../core/deny.toml). Configure the
workflow jobs as required checks in GitHub branch protection; that repository setting is not
controlled by this file.

### 2.1 Pull-request pipeline (required)

| Job | Runs on | Steps | Blocks merge |
| --- | --- | --- | --- |
| `core` | ubuntu-latest | `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test --workspace`, `cargo deny check` | Yes |
| `flutter (app)` | ubuntu-latest | Dart format, `flutter analyze`, `flutter test` | Yes |
| `flutter (hub)` | ubuntu-latest | Dart format, `flutter analyze`, `flutter test` | Yes |
| `flutter (bridge)` | ubuntu-latest | `flutter analyze`, `flutter test` | Yes |
| `bridge generated bindings` | ubuntu-latest | regenerate FRB, normalize generated Rust, `git diff --exit-code` | Yes |
| `secrets` | ubuntu-latest | Gitleaks secret scan | Yes |

The dependency/license inventories are currently reviewed locally; the workflow does not yet
enforce a Dart license inventory diff. Rust dependencies are checked with `cargo-deny` in `core`.

### 2.2 Platform build pipeline (required before G2 closes)

| Job | Runs on | Steps |
| --- | --- | --- |
| `build-android` | ubuntu + Android SDK/NDK | debug APK build; release build with signing secrets on tags |
| `build-ios` | macOS + Xcode | `flutter build ios --no-codesign`; archive on tags |
| `build-windows` | windows-latest | `flutter build windows`; installer on tags |
| `build-macos` | macOS | `flutter build macos`; sign/notarize on tags |
| `build-linux-dev` | ubuntu | dev build only (not a shipping target) |

### 2.3 Scheduled and pre-release

| Job | Cadence | Purpose |
| --- | --- | --- |
| `nightly-soak` | nightly | 4 h camera and hub soak harness |
| `nightly-fuzz` | nightly | protocol/LUT/QR/TXT corpus |
| `nightly-e2e` | nightly | fake-camera end-to-end, reconnect/fault matrix |
| `device-lab` | on demand / pre-release | physical device matrix |
| `ndi-interop` | pre-release | Studio Monitor, OBS, vMix on Windows/macOS |
| `security` | weekly + pre-release | `cargo audit`, dependency review, pen-test findings |

## 3. Test strategy

### 3.1 Pyramid

| Layer | What | Where | Runs |
| --- | --- | --- | --- |
| Unit | Protocol codec, state model, pairing, clock math, LUT parsing, services | Rust crates, Dart services | Every PR |
| Integration | FRB boundary, WebSocket client/server, discovery, reconnect/resync | Rust e2e, bridge tests | Every PR |
| Widget | Camera/controller/hub flows with fake platform + fake bridge | Flutter widget tests | Every PR |
| Contract | Typed platform interface (Pigeon) vs native implementation | Bridge/native tests | Every PR + platform builds |
| Hardware/e2e | Real devices, real NDI, real network | Device lab | Pre-release |
| Fault/soak/performance | Network loss, restart, 4 h, load | Nightly + pre-release | Scheduled |

### 3.2 Coverage targets

Coverage is a floor for critical code, not a vanity metric.

| Area | Target |
| --- | --- |
| `core/crates/proto`, `state`, `pairing`, `client`, `server` | ≥ 80% line; critical protocol/pairing paths ≥ 90% branch |
| `core/crates/discovery` | ≥ 70% (network parts via integration) |
| `core/crates/ffi` (non-generated) | ≥ 60% + hardware e2e for NDI |
| Dart domain services (`hub/domain`, `zynko_shared`) | ≥ 70% |
| Dart widgets | Smoke + critical flows; no percentage target |
| Native Kotlin/Swift | Contract/integration coverage; documented manual matrix |

Exclude generated code from coverage. Publish the report as a CI artifact.

### 3.3 Required test cases (minimum)

- Protocol: valid/invalid envelopes, version skew, unknown types, malformed JSON, oversized
  payloads, bounded slider rate.
- Pairing: correct/wrong PIN, lockout, token issue/revoke, TLS fingerprint mismatch, replay.
- State: capability gating, out-of-range values, absolute-idempotence, state diff events.
- Discovery: advertise/browse, manual IP, QR parse, filtered multicast fallback.
- Switcher: direct/preview/mix, cut timing, FTB, tally convergence, dead input, restart restore.
- Camera: lens/format switch, permission denial, interruption, thermal/battery warnings.
- NDI: send/receive, source rename, disconnect/reconnect, program identity stability.
- Security: token storage, no plaintext secrets in prefs/logs, pairing brute-force lockout.

## 4. Static analysis and formatting

| Language | Tools | Rule |
| --- | --- | --- |
| Rust | `rustfmt`, `clippy -D warnings`, `cargo-deny`, `cargo-audit` | Clean; no new warnings |
| Dart | `dart format`, `flutter analyze` | Clean; lint set may be tightened |
| Kotlin | `ktlint`/Android lint (add if not present) | Clean |
| Swift | `swiftformat`/SwiftLint (add if not present) | Clean |
| Docs | link check | No broken internal links |

Add custom lint rules or review checks for the banned patterns in
[`03-architecture-remediation.md`](03-architecture-remediation.md#10-anti-patterns-banned-going-forward).

## 5. Performance budgets

Measured on named reference hardware (define and commit the exact models).

| Metric | Budget | Gate |
| --- | --- | --- |
| Camera startup to live preview | < 5 s | G5 |
| Control round trip (wired LAN) | p95 < 100 ms | G5 |
| Glass-to-glass NDI (wired) | < 150 ms | G5 |
| Program frame drops (5 inputs, 1080p30) | < 0.5% over 1 h | G4 |
| Hub memory over 4 h | flat (no monotonic growth) | G4 |
| Camera memory over 4 h | flat | G4 |
| App cold start (hub) | < 5 s | G4 |
| Thumbnail bandwidth (controller) | within documented budget | G4 |
| CPU/GPU on reference hardware | documented ceiling per target | G4 |

Budgets are enforced by the soak/benchmark harness and reviewed at G4. A regression beyond budget
blocks release unless waived in writing.

## 6. PR and review rules

- Small PRs: prefer < 400 changed lines; split refactors from behavior changes.
- One approval minimum; **two** for: protocol, pairing/crypto, `unsafe`, signing, permissions,
  data/privacy.
- PR description states: what changed, why, how tested, risk, rollback.
- No merge with red required checks; no admin bypass except documented incident.
- Generated-code changes must be produced by the codegen step, not hand-edited.
- Update docs/acceptance evidence when behavior changes.
- Add a release-note entry for user-visible changes.

## 7. Flaky tests

- A flaky test is quarantined within 24 hours with a tracked issue and owner.
- No silent `skip`; skipped tests must reference an issue.
- Track flake rate per job; a job above 2% flake is fixed before the next gate.
- Deleted tests need a written reason.

## 8. Evidence and traceability

- Every gate closes with evidence committed under `docs/production/evidence/G<x>/`.
- Evidence includes: command, date, commit SHA, environment, output summary, and any waiver.
- Each FR/NFR in `01-scope.md` links to its evidence.
- Release notes reference the gate evidence.

## 9. Release gate checklist

A release candidate is shippable only when all are true:

- [ ] Full PR + platform pipeline green on the release commit.
- [ ] All in-scope FRs have evidence; deferred items have signed decisions.
- [ ] NFR targets met or waived (latency, endurance, scale, startup, stability).
- [ ] No open high/critical security finding.
- [ ] Device matrix verdicts recorded for the supported list.
- [ ] NDI interop verified on Windows and macOS.
- [ ] Signed/notarized artifacts produced and installed on clean machines.
- [ ] Privacy forms, third-party notices, NDI attribution shipped.
- [ ] Operator guide and support matrix match shipped behavior.
- [ ] Rollback and incident runbook drilled.
- [ ] Release notes and known-issues list published.

See [`06-release-operations.md`](06-release-operations.md) for the operational side.
