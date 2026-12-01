# 06 — Release and Operations

Status: Draft · Owner: Release/DevOps + Support · Last updated: 27 Nov 2026

This document covers how Zynko is versioned, built, signed, distributed, operated, and recovered.
It assumes the privacy posture in scope: LAN only, no account, no telemetry by default.

## 1. Versioning

### 1.1 Artifact versions

| Artifact | Scheme | Notes |
| --- | --- | --- |
| Camera app | SemVer `MAJOR.MINOR.PATCH+BUILD` | Android `versionName`/`versionCode`, iOS `CFBundleShortVersionString`/`CFBundleVersion`. |
| Hub | SemVer `MAJOR.MINOR.PATCH+BUILD` | Windows/macOS share the product version; build metadata may differ. |
| Protocol | Integer `PROTOCOL_VERSION` | Independent of product version. |
| Core crates | Workspace version | Not customer-facing. |

### 1.2 Compatibility policy

- The hub and camera apps accept the **current protocol version and the immediately previous one**.
- Incompatible peers receive a clear message naming which device must update.
- A protocol bump requires: version-skew tests, release notes, and a migration note.
- Never require phones and hub to update on the same day.

### 1.3 Branching

- Trunk-based: short-lived branches, squash/rebase merge to `main`.
- `main` is protected and always releasable.
- Releases are tags (`v1.0.0`) from `main`; hotfixes use a short-lived release branch.
- Release notes are generated from merged PR labels and reviewed manually.

## 2. Build reproducibility

- Toolchains pinned: Rust (via `rust-toolchain.toml`), Flutter, Android SDK/NDK, Xcode, CMake.
- Lockfiles committed: `Cargo.lock`, `pubspec.lock`.
- CI builds from a clean checkout; no local-only artifacts.
- Generated FRB code regenerated in CI and diff-checked.
- Build artifacts carry checksums; produce an SBOM (e.g., CycloneDX) per release.
- No secrets in the repo; signing material in CI secret storage with least privilege.

## 3. Signing and distribution

### 3.1 Android

- Use Play App Signing; keep the upload keystore in secure storage.
- Internal → closed → production tracks; staged rollout.
- Declare foreground service types, camera/mic permissions, and local-network usage in the listing.
- Data safety form must match shipped behavior (no collection by default).

### 3.2 iOS

- Apple Developer Program; distribution certificate and provisioning profiles in CI.
- TestFlight for beta; App Store submission with review notes explaining local-network and NDI use.
- Privacy labels match shipped behavior.
- NDI attribution and third-party notices included.

### 3.3 Windows

- Code-sign the installer and binaries with an owner-managed certificate (EV preferred to reduce
  SmartScreen friction).
- The Hub CI signing hook is enabled with repository variable `WINDOWS_SIGNING_ENABLED=true` and
  secrets `WINDOWS_SIGNING_CERTIFICATE_BASE64` (PFX bytes encoded as base64) and
  `WINDOWS_SIGNING_CERTIFICATE_PASSWORD`. CI signs the Hub executable before packaging and signs
  the installer afterward; leave the variable unset until release-owner credentials are installed.
- Ship an installer (MSIX or a signed NSIS/Inno installer) and a portable build if needed.
- Bundle or install the NDI runtime according to the license; verify on a clean machine.
- Update check at launch only; never install during a show.

### 3.4 macOS

- Sign with Developer ID; notarize with Apple; staple the ticket.
- The Hub CI signing hook is enabled with repository variable `MACOS_SIGNING_ENABLED=true`.
  Configure `MACOS_SIGNING_IDENTITY` and `APPLE_TEAM_ID` as repository variables, and provide
  `MACOS_SIGNING_CERTIFICATE_BASE64`, `MACOS_SIGNING_CERTIFICATE_PASSWORD`,
  `MACOS_KEYCHAIN_PASSWORD`, `APPLE_ID`, and `APPLE_APP_SPECIFIC_PASSWORD` as secrets. The job
  signs the app with the hardened runtime, notarizes the DMG, and staples the ticket. Leave the
  variable unset until the release owner has provisioned those credentials.
- Distribute as a signed DMG/PKG.
- Hardened runtime; document required entitlements (camera, mic, local network, screen if used).
- Update check at launch only; never install during a show.

### 3.5 Linux

- Development/QA only; not a supported customer artifact. Do not advertise it.

## 4. Update policy

- Update checks run at launch and on explicit user action.
- **Never install or restart during a show.** If an update is available, show it and defer.
- Support one previous minor version for rollback.
- Publish release notes and a known-issues list with every release.
- Keep a rollback path for the hub (previous installer) and document store limits for mobile.

## 5. Diagnostics and telemetry

### 5.1 Default posture

- No account, no cloud, no analytics, no telemetry by default.
- All diagnostics are local.

### 5.2 Local diagnostics

- Structured logs with levels and correlation IDs (see architecture doc).
- A support bundle export: app/hub versions, protocol version, device info, config (redacted),
  recent logs, and health counters.
- Never include video, audio, tokens, PINs, fingerprints, or personal data.
- Crash records stored locally; upload only if the product later adds explicit opt-in.

### 5.3 Field debugging

- Operators can export a bundle from Settings.
- Support can request the bundle; no remote access.
- Diagnostics distinguish control loss from video loss from network loss.

## 6. Support model

### 6.1 Severity levels

| Severity | Definition | Target response | Target resolution |
| --- | --- | --- | --- |
| S1 | Show is down; no workaround | 1 h during supported hours | Workaround same day |
| S2 | Major feature broken; workaround exists | 4 h | Next patch |
| S3 | Minor bug / cosmetic | 1 business day | Next minor |
| S4 | Question / enhancement | 2 business days | Backlog |

### 6.2 Supported hours and channels

- Define support hours and channels before launch (owner decision).
- Publish the support matrix and known-issues page.
- Provide an escalation path for show-day incidents.

## 7. Show-day incident runbook

The runbook must be exercised in G5. The core principle: **cameras remain independently visible to
OBS/vMix, so the hub is never a single point of failure.**

### 7.1 If the hub fails

1. Switch OBS/vMix to an individual phone NDI source (bypass).
2. Restart the hub; verify state restore.
3. Re-select Program and resume output.
4. Record the incident and export diagnostics.

### 7.2 If a camera disconnects

1. Check the independent NDI source in OBS/vMix.
2. Check the camera's control link vs video link in the hub diagnostics.
3. Reconnect or re-pair; if hardware failed, switch to another camera.
4. Confirm tally and audio after recovery.

### 7.3 If the network degrades

1. Prefer wired/Ethernet for the hub; move phones to 5 GHz.
2. Confirm client isolation/multicast settings.
3. Reduce input count or resolution if bandwidth-bound.
4. Use the bypass path if the program output is affected.

### 7.4 If audio is wrong

1. Confirm AFV vs fixed master source.
2. Check per-input gain/mute/delay and master.
3. Verify the source's own audio path.
4. Fall back to a known-good master source.

### 7.5 If an update appears

1. Do not install during the show.
2. Defer until after the event; record the version.
3. Update in a controlled window with a rollback plan.

## 8. Rollback

- **Hub:** keep the previous signed installer; rolling back must restore state and protocol
  compatibility (previous version supported).
- **Mobile:** stores do not support downgrade; mitigate with staged rollout and a kill switch for
  server-side features (none planned in v1). Test the previous version against the new hub.
- **Protocol:** keep the previous version accepted for at least one release cycle.
- Document rollback steps in the release notes.

## 9. Post-release

- Monitor support channels and crash reports (local, opt-in only).
- Triage S1/S2 immediately; publish hotfixes from a release branch.
- Review telemetry-free signals: support tickets, beta feedback, device matrix gaps.
- Update the risk register and known-issues list.
- Schedule a retrospective after the first production event.

## 10. Release checklist

Copy this into the release PR and attach evidence.

- [ ] Version bumped in all artifacts; protocol version unchanged or compatibility verified.
- [ ] CI green on the release commit (all required jobs).
- [ ] Gate evidence complete (G0–G6 as applicable).
- [ ] Signed Android App Bundle; Play track configured.
- [ ] Signed iOS archive; TestFlight build verified.
- [ ] Signed Windows installer; clean-machine install verified.
- [ ] Signed/notarized macOS app; clean-machine install verified.
- [ ] NDI runtime/attribution verified on Windows and macOS.
- [ ] Privacy forms, third-party notices, NDI attribution shipped.
- [ ] Operator guide, support matrix, known issues updated.
- [ ] Rollback plan documented and (for hub) tested.
- [ ] Release notes published.
- [ ] Support and on-call briefed.

## 11. Compliance references

- NDI license and branding: technical document Part 14.2; keep signed terms with release records.
- Open-source notices: generate and ship; review licenses for closed distribution.
- Privacy: technical document Part 14.6; match shipped behavior exactly.
- Store requirements: re-check before each submission; they change.
