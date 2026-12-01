# 03 — Architecture Remediation

Status: Draft · Owner: Engineering · Last updated: 27 Nov 2026

This document defines the target structure and the standards that keep it from regressing. It is
the engineering counterpart to the product architecture in Part 4 of the technical document.

The existing architecture is conceptually sound: native capture, a Rust core, Flutter UI, and
frames that never cross language boundaries. The problem is that the implementation ignored the
boundaries. Remediation restores them without rewriting the working parts.

## 1. Principles

1. **One owner per piece of state.** The Rust core owns the camera control state model. Flutter
   owns ephemeral UI state. Persistence is explicit and owned by one service per domain.
2. **Thin edges, deep core.** FFI and method channels are thin adapters. Domain logic lives in
   testable Rust or Dart services, never in widgets or god objects.
3. **Errors are values, not silence.** No swallowed exceptions. Every failure has a type, a
   user-facing message, and a log entry.
4. **Observability is a feature.** If a field failure cannot be diagnosed from local logs, the
   feature is not done.
5. **Platform differences are explicit.** Capability-gated behavior is data, not `if (iOS)`.
6. **No frame copies across languages.** Video stays native/GPU-resident.
7. **Every module has a test seam.** If it cannot be tested without hardware, it must be isolated
   behind an interface that can.

## 2. Target repository layout

```
core/                          Rust workspace (source of truth for protocol/state/pairing)
  crates/
    proto/ state/ discovery/ pairing/ server/ client/ tools/   (keep)
    ffi/
      src/
        api/                 FRB-facing functions only (thin)
        ndi/
          mod.rs             facade + shared types
          linux.rs           dlopen loader + SDK bindings
          windows.rs         LoadLibrary loader + SDK bindings
          macos.rs           dlopen/framework loader + SDK bindings
          receive.rs         receive session + frame buffer
          program.rs         program output + clock
          audio.rs           resampling/mix
        camera/              camera server FFI
        controller/          controller server FFI
        clock/               program clock
bridge/                        FRB plugin; generated code regenerated, not hand-edited
packages/
  zynko_shared/                Dart package: DTOs, LUT store, Result type, logging, diagnostics
app/
  lib/
    app/                       bootstrap, routing, theme, error boundary
    features/camera/           monitor, controls, looks, overlays
    features/controller/       controller mode, pairing, thumbnails
    features/settings/         settings, diagnostics, about
    platform/                  typed native interface (Pigeon) + fakes
hub/
  lib/
    app/                       bootstrap, routing, theme, error boundary
    domain/                    services extracted from HubController:
                                 discovery, pairing, camera_link, switcher, audio,
                                 profiles, persistence, controller_authority
    features/switcher/         switcher view, multiview, transport controls
    features/cameras/          camera list, detail panel, pairing
    features/profiles/         profile editor/library
    features/settings/         settings, hotkeys, diagnostics, about
    platform/                  desktop integration (NDI view, display, hotkeys)
```

`packages/zynko_shared` is new and removes the app/hub duplication of LUT storage and DTOs.

## 3. Module boundaries and dependency rules

| Layer | May depend on | Must not depend on |
| --- | --- | --- |
| `core` crates | other core crates (acyclic) | Flutter, platform UI, native camera APIs |
| `core/crates/ffi/api` | core crates, `ffi/ndi` facade | widgets, Dart |
| `bridge` generated | `core/crates/ffi/api` | app/hub code |
| `zynko_shared` | Flutter foundation only | app/hub features, Rust |
| `app/features/*` | `zynko_shared`, `app/platform`, bridge | each other's internals |
| `app/platform` | bridge, native channels | widgets |
| `hub/domain/*` | `zynko_shared`, bridge, core | widgets |
| `hub/features/*` | `hub/domain`, `zynko_shared`, platform | each other's internals |

Enforce with import lint rules (Dart) and `cargo-deny`/clippy where practical. A dependency that
crosses a boundary needs an ADR.

## 4. State management standard

### 4.1 Decision

Use **Riverpod** in both Flutter apps. Remove ad-hoc cross-cutting `setState`. `setState` remains
allowed only for local, ephemeral widget state (animation, focus, scroll) that never leaves the
widget.

### 4.2 Ownership

| State | Owner | Exposure |
| --- | --- | --- |
| Camera control state | Rust `CameraModel` | FRB stream → Riverpod provider |
| Pairing/link state | Rust client/server + hub `CameraLinkService` | stream → provider |
| Switcher buses/transitions | Hub `SwitcherService` | stream → provider |
| Audio mix | Hub `AudioService` | stream → provider |
| Profiles/LUT metadata | Rust state + `ProfileService` | repository → provider |
| UI-only state | widget | `setState` (local only) |

### 4.3 Rules

- One provider per domain service; services are constructor-injected for tests.
- No widget calls the bridge or native channel directly; it calls a service/provider.
- No mutable global singletons.
- Persisted state goes through a repository, never `SharedPreferences` calls scattered in widgets.

## 5. Error handling standard

### 5.1 Rust

- Use typed errors (`thiserror`) per crate; map to protocol `ErrorCode` at the edge.
- No `unwrap()`/`expect()` in production paths except for documented invariants with a message.
  Every remaining one is justified in review.
- FFI functions return `Result` and never panic across the boundary.
- Catch panics at the FFI boundary and convert to an error (no process abort on a camera error).

### 5.2 Dart

- Define a `Result<T>` (or sealed `Success/Failure`) for service calls; no silent `catch (_) {}`.
- A global error boundary reports unexpected failures to the diagnostics service.
- Every user-facing failure states what happened and what to do next.
- Logs carry a correlation ID so a hub action can be traced to a camera response.

### 5.3 Banned patterns

- `catch (_) {}` / empty `on ... catch`.
- Stringified exceptions shown raw to users.
- `print`/`debugPrint` in shipped code.
- `dynamic` maps for protocol payloads at module boundaries (parse into typed models).

## 6. Observability standard

| Concern | Requirement |
| --- | --- |
| Rust logging | `tracing` with levels; JSON to a rotating local file; ring buffer for export. |
| Dart logging | `logging` package routed to `DiagnosticsService`; same correlation IDs. |
| Redaction | Never log media, tokens, PINs, fingerprints, or personal data. |
| Support bundle | One action exports logs + version + device matrix info + config (redacted). |
| Crash handling | Capture and store a local crash record; opt-in upload only if product adds it. |
| Health | Structured counters for frames sent/received, drops, reconnects, RTT, thermal. |

## 7. Platform interface standard

- Replace the hand-written `MethodChannel` string maps in `app/lib/camera_shell_platform.dart`
  with a typed interface. Prefer **Pigeon**; if retained, wrap the channel in a typed class with
  contract tests.
- Version the interface. On mismatch, fail with a clear "update the app" message, never a silent
  unsupported state.
- Provide a fake implementation for tests and the fake camera, so UI flows run without hardware.
- Native code is split by concern (camera session, controls, NDI, audio, display, health), not one
  service/AppDelegate.

## 8. Refactor sequence (strangler, not big bang)

Do these in order. Each step must keep the build green and add tests before moving on.

### Step 1 — Characterize

- Add characterization tests around current behavior of `HubController` and camera UI flows.
- Add a fake `CameraPlatform` and fake bridge so tests run without devices.
- Fix the existing test suite (G0).

### Step 2 — Extract hub domain services

Order: `DiscoveryService` → `PairingService` → `CameraLinkService` → `SwitcherService` →
`AudioService` → `ProfileService` → `PersistenceService` → `ControllerAuthorityService`.

- Keep `HubController` as a thin facade until all callers migrate, then delete it.
- Move persisted keys into repositories; remove `SharedPreferences` from widgets.

### Step 3 — Split Flutter UI

- `app/lib/main.dart` → `app/app/` + `features/camera/` + `features/controller/`.
- `hub/lib/main.dart` → `app/` + `features/*`.
- `ndi_receive_view.dart` → `NdiReceiveService` + `features/switcher/` widgets.

### Step 4 — Consolidate shared Dart

- Move LUT store and DTOs to `packages/zynko_shared`.
- Remove the Dart QR mirror; call the Rust function.

### Step 5 — Split native

- Android: `CameraSession`, `CameraControls`, `NdiSender`, `AudioCapture`, `HealthMonitor`,
  `DisplayOutput`.
- iOS: same split under `Runner/`.
- Add a Pigeon contract and fakes.

### Step 6 — Split Rust NDI

- `ndi/` facade with per-platform loaders.
- Implement Windows (`LoadLibrary`/`GetProcAddress`) and macOS (`dlopen`/framework) loaders.
- Keep Linux for dev/QA.
- Move the program compositor/audio into focused modules.

### Step 7 — Remove prototype shortcuts

- Delete `dev-token` default; require a real token.
- Wire `SecureStore` to Android Keystore, iOS Keychain, Windows DPAPI/Credential Manager, macOS
  Keychain.
- Add protocol current+previous compatibility.

## 9. Performance architecture

- Keep the native/GPU frame path; no `Uint8List` copies through Dart/Rust for program video.
- NDI receive: bounded queues (already 8 frames / 48 MiB); preserve frame timestamps.
- Program output: fixed-rate clock; never render on UI frames.
- Thumbnails: bounded size/rate, separate from program path.
- Measure before optimizing; publish budgets in `05-quality-gates-ci.md`.

## 10. Anti-patterns banned going forward

- New `catch (_) {}`.
- New `setState` for cross-cutting state.
- New code in `main.dart`, `hub_controller.dart`, `ndi_receive_view.dart`, or the native god files
  once extraction begins.
- New `unwrap()`/`expect()` in production Rust without justification.
- New `dynamic` protocol parsing at module boundaries.
- New platform `if` checks in widgets; use capabilities.
- Hand-editing generated FRB code.

## 11. Migration risks

| Risk | Mitigation |
| --- | --- |
| Refactor breaks working camera path | Characterization tests + device smoke before merge. |
| Two sources of truth during migration | Facade with single writer; delete old path at end of each step. |
| Team velocity drops | Timebox per step; merge small; keep features frozen in G1. |
| Generated code churn | Regenerate in CI; diff must be empty except for intentional API changes. |
| Platform split introduces regressions | Contract tests + fake camera; device lab per platform. |
