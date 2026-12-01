# 01 — Production Scope (v1)

Status: Draft for approval · Owner: Product + Engineering · Last updated: 27 Nov 2026

This document fixes what "production v1" means. It is the contract that the roadmap, quality
gates, and release plan are measured against. If a requirement is not listed as in scope here, it
does not ship in v1.

## 1. Product definition

Zynko is a LAN-only multi-camera production system with three deliverables:

1. **Camera app** (Android + iOS): manual camera controls, LUTs, monitoring aids, audio, health,
   and video output.
2. **Hub** (desktop): discovery, pairing, remote camera control, profiles, and a built-in live
   switcher that publishes one program feed to OBS/vMix/NDI receivers.
3. **Shared Rust core**: discovery, pairing, control protocol, state model, clock sync, profile
   and LUT metadata, used by both apps and the hub.

Deployment model: no cloud, no account, no telemetry by default. Devices communicate over the
customer's local network.

## 2. v1 in scope

### 2.1 Camera app

| Area | In scope for v1 |
| --- | --- |
| Capture | Rear and front lenses where reported; lens switching; preview in landscape. |
| Manual controls | ISO, shutter, EV, white balance (Kelvin + tint where supported), focus (auto/manual/tap), zoom, and exposure/focus/WB locks — all capability-gated. |
| Formats | 720p/1080p/4K where supported at 24/25/30/50/60 fps (plus fractional rates only if the product decision opens them). |
| LUTs | Import `.cube` (17/33/65), intensity, on/off, persist across restart, apply to output. |
| Monitoring aids | Zebra, focus peaking, grid, histogram — monitor-only, never burned into output. |
| Audio | Built-in mic in v1; 48 kHz capture, level meter, gain where the OS exposes it, sent with NDI. External/USB audio is **conditional** (see §4). |
| Output A (NDI) | Full-bandwidth NDI send with configurable source name, tally input, remote-control metadata. NDI HX is out of scope. |
| Output B (USB-C) | Clean 1080p to an external display, detection, letterboxing, plug/unplug recovery. Android now has an external-display EGL render path; device acceptance remains open and iOS is still a stub. See G3 evidence. |
| Control | mDNS discovery, secure PIN pairing, remote setting changes, state/health events, unpair. |
| Sync | Clock sync with hub, timecode/timestamp stamping, tally display, identify flash. |
| Health | Battery, charging, thermal state, network quality, storage; warnings and recovery. |
| Lifecycle | Android foreground service; iOS foreground capture; screen kept awake; long-running stability. |
| Controller role | Same app can act as a paired production controller with thumbnails and switch controls. |

### 2.2 Hub and switcher

| Area | In scope for v1 |
| --- | --- |
| Discovery | mDNS camera discovery plus manual IP and QR/manual-address fallback. |
| Camera operations | Pair/unpair, camera list, capabilities/state, remote controls for every supported setting, format and output. |
| Profiles | Create/edit, partial apply, per-camera trims, hash-addressed LUT upload, on-program confirmation, per-camera results. |
| Health | Battery/thermal/network warnings, identify, output status, per-camera tally. |
| Inputs | NDI inputs; at least 5 concurrent in v1, designed for 10. Capture-card input is **conditional** (see §4). |
| Multiview | Always-visible grid with name, tally, online status, audio meter, NO SIGNAL state. |
| Buses | Preview/Program, Direct mode, CUT, MIX (0.2–2 s), fade-to-black/in. |
| Output | One fixed-format NDI program source (video + audio) with stable identity; Linux local monitor is dev-only. |
| Audio | AFV or fixed master source, per-input gain/mute/delay, master gain/mute, persistent state. |
| Hotkeys | Default and remappable, collision-checked, focus-safe. |
| Controller | Authenticated controller pairing, one switching-rights holder, approval/lockout, read-only mode, thumbnails, action attribution. |
| Recovery | Hold/black policy on loss, dead-input safeguards, restart restore, reconnect. |
| Diagnostics | Per-link status separating control, video, audio, and network quality. |

### 2.3 Shared core and platform

| Area | In scope for v1 |
| --- | --- |
| Protocol | Versioned envelope, command/reply/event, error codes, bounded slider updates, heartbeat/offline detection, reconnect/backoff, resync. |
| Security | PAKE pairing, token issue/revocation, pinned TLS identity, OS secure credential storage on every target. |
| Compatibility | Hub and camera tolerate the current protocol version and the immediately previous one. |
| Observability | Structured local logs, crash-safe diagnostics, no video/audio/personal data in logs. |
| Builds | Reproducible builds for every shipped target; generated bindings pinned and reproducible. |

## 3. Supported platforms and devices

### 3.1 Shipping targets

| Target | v1 support | Notes |
| --- | --- | --- |
| Android camera | Android 9 (API 28)+ | Camera2 FULL recommended; LIMITED supported with reduced controls. |
| iOS camera | iOS 16+ | iPhone XR or newer recommended; iPhone 15+ for USB-C output. |
| Windows hub | Windows 10/11 x64 | **Primary shipping hub.** Shared native NDI loader is implemented in source; Windows runtime discovery, redistribution, build, and send/receive verification remain open under PW-2.1. |
| macOS hub | macOS 13+ (Apple silicon + Intel) | **Shipping hub.** Native NDI loader is implemented in source; runtime discovery, approved redistribution, native builds, send/receive verification, and notarization remain open under PW-2.2 and PW-6.1. |
| Linux hub | Development only | Not a supported customer target; may remain a dev/QA convenience. |

### 3.2 Supported-device policy

- The support matrix is defined by the tested rows in the device lab, not by OS version alone.
- A device family is "supported" only when the required features pass the v1 test suite on it.
- Unsupported hardware must fail clearly and guide the user; it must never silently degrade.
- Publish a supported-device list with the release notes and keep it current.

## 4. Conditional scope (decide before G2)

These items are in the product vision but their v1 inclusion depends on measured feasibility and
licensing. Each needs an explicit in/out decision with an owner and date before G2 closes.

| Item | Why conditional | Decision owner |
| --- | --- | --- |
| External/USB audio input (phone) | OS support and device variance; adds device-matrix cost. | Product + Mobile |
| Capture-card input (hub) | Platform-native capture (Media Foundation / AVFoundation) is not built; significant new surface. | Product + Desktop |
| USB-C clean output on Android | Requires DP Alt Mode hardware; verification cost. | Product + Mobile |
| Fractional frame rates (29.97/59.94) | Regional requirement; affects clock, NDI timing, and tests. | Product |
| QR scanning for controller pairing | Currently manual entry; a scanner adds a dependency and camera-permission complexity. | Product + Mobile |
| NDI HX | Requires Advanced SDK/licensing; currently disabled. | Product + Licensing |

Default if a decision misses its deadline: **out of v1**, tracked in the v1.x backlog.

## 5. Explicit non-goals for v1

- Cloud services, accounts, remote/off-site production, or multi-site control.
- Desktop color grading (OBS/vMix remain the grading/streaming endpoints).
- On-device recording, direct RTMP/SRT streaming from the phone.
- Simultaneous NDI + USB-C output from one phone.
- Switcher picture-in-picture, titles/graphics, keying, replay, recording.
- Virtual camera and full-screen program on a second desktop display.
- Automatic color matching from a gray card/reference (v1 uses manual per-camera trim).
- Linux as a supported customer platform.

## 6. Non-functional requirements and how they are proven

Targets are release gates, not aspirations. Each has a named verification method and gate.

| ID | Requirement | Target | Verification | Gate |
| --- | --- | --- | --- | --- |
| NFR-1 | Control round trip | < 100 ms on wired LAN, p95 | Instrumented test harness + device lab | G5 |
| NFR-2 | Glass-to-glass video latency | < 150 ms NDI wired | Capture-card measurement | G5 |
| NFR-3 | Camera startup | Live preview < 5 s from launch | Automated device timing | G5 |
| NFR-4 | Endurance | 4 h powered camera stream; 4 h 5-input hub soak, flat memory, no thermal shutdown | Soak harness + lab | G5 |
| NFR-5 | Scale | 5 concurrent inputs v1; 10-input design validated by benchmark | Load benchmark | G5 |
| NFR-6 | Reconnect | Auto-recover control and video after network loss without operator action | Fault-injection suite | G5 |
| NFR-7 | Stability | No crash on lens/format switch, plug/unplug, network loss | Fault-injection + monkey tests | G5 |
| NFR-8 | Privacy | LAN only; no account; no telemetry by default; logs exclude media/PII | Code review + egress audit | G6 |
| NFR-9 | Security | All control traffic paired + encrypted; tokens in OS secure storage; pairing lockout | Threat model + pen test | G5/G6 |
| NFR-10 | Reproducibility | Clean-checkout build of every target from documented toolchain | CI on clean runners | G0 |
| NFR-11 | Compatibility | Current + previous protocol version interoperate | Version-skew test matrix | G5 |
| NFR-12 | Observability | Failures identifiable from local logs without media capture | Log review + incident drill | G5 |

## 7. Definition of "production v1"

v1 is shippable only when all of the following are true:

1. Every in-scope requirement is **Implemented** with reproducible evidence, or explicitly
   deferred with a signed product decision.
2. The full CI pipeline is green on `main` and branch protection requires it.
3. The device matrix has tested verdicts for the supported list; unsupported devices fail clearly.
4. All four shipping artifacts exist and are signed/notarized as applicable: Android, iOS,
   Windows, macOS.
5. The operator guide, support matrix, privacy disclosures, third-party notices, and NDI
   attribution are published and match the shipped behavior.
6. The incident/rollback runbook has been exercised in a field rehearsal.
7. The risk register has no open release-blocking risk without an accepted mitigation.

## 8. Blocking open decisions

These come from the existing product roadmap (F00). They block scope finalization, not G0.

| ID | Decision | Blocks | Owner | Needed by |
| --- | --- | --- | --- | --- |
| D-1 | Product name/brand and commercial model | Release, store listings | Owner | G4 |
| D-2 | First officially supported phone models | Device matrix, support list | Product | G3 |
| D-3 | Default frame rate by region; fractional rates in v1 | Format scope, clock tests | Product | G2 |
| D-4 | Languages for v1 | UI scope, localization work | Product | G4 |
| D-5 | OBS/vMix bridge vs built-in switcher only | Scope, integrations | Product | G2 |
| D-6 | Direct RTMP/SRT in v1 | Scope, architecture | Product | G2 |
| D-7 | Capture-card input in v1 | Hub scope, platform work | Product + Desktop | G2 |
| D-8 | USB-C output on Android in v1 | Mobile scope, device lab | Product + Mobile | G2 |
| D-9 | External/USB audio in v1 | Audio scope, device lab | Product + Mobile | G2 |
| D-10 | Hub distribution model (installer, update channel) | Release engineering | Owner + Desktop | G4 |
| D-11 | Controller role in v1: full second-phone controller, minimal emergency remote, or defer to v1.x | Pairing/authority, thumbnail transport, mobile test matrix | Product | G2 |
| D-12 | Phone-side LUT library in v1, or receive/apply/restore only | Mobile UI and shared LUT storage | Product | G2 |

### 8.1 Decisions to resolve before further feature-specific architecture

The following are recommendations for owner review, not approved scope changes:

- **D-11 recommendation:** defer the full controller role to v1.x. If a v1 remote is required,
  limit it to three actions (select preview/program and CUT) and omit thumbnails, haptics, and
  switching authority arbitration beyond what the hub requires. Do not deepen the controller
  implementation until this is decided.
- **D-12 recommendation:** keep phone-side LUT receive, apply, and last-look restore, but defer
  local library management and browsing to v1.x. The hub remains the v1 library owner. Preserve
  crash recovery and avoid maintaining two independent LUT stores; the planned shared package
  remains the target if storage is still needed on both apps.

These recommendations do not remove existing requirements or code. Product approval and impact
analysis are required before changing v1 scope or acceptance criteria.

## 9. Scope change control

- Any addition to §2 requires: a written decision, an updated acceptance criterion, an estimate,
  and an identified gate impact.
- Any removal requires: a written decision, a note in the release notes, and confirmation that no
  shipped surface depends on it.
- "While we're in here" additions are rejected by default. The v1.x backlog is the holding area.

## 10. Traceability

Functional requirements remain FR-1…FR-14, FR-D1…FR-D6, and FR-S1…FR-S10 from the technical
document. Their mapping to work packages is maintained in
[`04-production-roadmap.md`](04-production-roadmap.md#12-requirement-traceability). The original
slice IDs (C/M/H/S/O/R) remain valid references for feature work; this program adds production
gates and remediation packages around them.
