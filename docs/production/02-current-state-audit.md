# 02 — Current State Audit

Status: Evidence snapshot · Audit date: 27 Nov 2026 · Branch: `main` · HEAD: `3f77812 init`

This audit is the factual baseline for the production program. It records what was measured, not
what was intended. Re-run the commands in §9 before starting G0 and update this file if the state
has changed.

## 1. Executive summary

The Rust core is a credible foundation: it is modular, compiles, and has meaningful protocol,
pairing, and end-to-end tests. Everything around it is prototype-grade. The repository does not
pass its own documented verification commands, has no CI, has no production NDI on the shipping
hub platforms, and implements several v1 requirements as stubs.

**Bottom line: the project is not close to shippable, but the core is salvageable.** The correct
next move is a stabilization gate (G0), then architectural remediation (G1), then platform work
(G2) — not new features.

## 2. Measured build and test health

Commands were run from the repository root on the audit date.

| Check | Command | Result |
| --- | --- | --- |
| Core compiles | `cargo check --workspace` | **Pass** (1m09s) |
| Core tests compile | `cargo test --workspace` | **Fail** — 5 × `E0061` in `core/crates/ffi/src/ndi_native.rs` |
| Hub analysis | `flutter analyze` (hub) | **Pass** — no issues |
| App analysis | `flutter analyze` (app) | **Pass with 4 info lints** |
| Hub tests | `flutter test` (hub) | **Fail** — 35 passed, 16 failed (51 total) |
| App tests | `flutter test` (app) | **Fail** — 3 passed, 7 failed (10 total) |
| CI | — | **None** (no `.github/`, no pipeline config) |

### 2.1 Why the core tests fail

`send_program_output_frame` and `send_program_transition_frame` gained parameters (audio handle,
audio-follows-video) but the `#[cfg(test)]` call sites were not updated:

- `core/crates/ffi/src/ndi_native.rs:1769`, `:1771`, `:1782`, `:1801`, `:1811`
- Definitions at `:1333` and `:1426`

This is a stale-test failure, not a library failure. `cargo check` proves the production code
compiles.

### 2.2 Why the app tests fail

The tests target an older UI. They search for `"Broadcast Camera"` and a `"Start camera"` button
that no longer exist after `app/lib/main.dart` was rewritten (2,247 changed lines in the working
tree). Example: `app/test/widget_test.dart:227`, `:247`.

### 2.3 Why the hub tests fail

Mixed causes, all symptoms of tests not tracking the implementation:

- Hard-coded expected output name `"Studio Master"` vs the actual hostname-derived default
  (`hub/test/widget_test.dart`, switcher snapshot test).
- Stale UI strings (`"Broadcast Control Hub"` not found).
- Ambiguous finders (`Found 2 widgets with text "Switcher"`).
- State/expectation drift in NDI input snapshots.

### 2.4 Working tree state

- Single commit (`init`) plus **25 modified/untracked paths**, including a 2,247-line rewrite of
  `app/lib/main.dart` and a 1,919-line change to `hub/lib/ndi_receive_view.dart`.
- Generated FRB code is committed (`bridge/lib/src/rust/frb_generated*.dart`,
  `core/crates/ffi/src/frb_generated.rs`).
- Build artifacts (`.cxx/`, `.dart_tool/`) are present but ignored.
- `hub/pubspec.yaml:2` still says `"A new Flutter project."`

## 3. Structural audit

### 3.1 Monolithic files

| File | Lines | Problem |
| --- | ---: | --- |
| `hub/lib/hub_controller.dart` | 3,156 | One `HubController` class (line 345) owns discovery, pairing, reconnect, clock sync, switcher, audio, profiles, LUTs, persistence, controller authority. |
| `app/lib/main.dart` | 2,860 | App shell, role gate, camera screen, settings, control sheet, overlays, painters, networking, persistence. |
| `hub/lib/main.dart` | 2,002 | Dashboard, settings, selected-camera panel, mini controls, profiles. |
| `hub/lib/ndi_receive_view.dart` | 1,718 | NDI receive lifecycle, program output, audio, thumbnails, discovery, widgets. |
| `core/crates/ffi/src/ndi_native.rs` | 1,908 | FFI loader, receive loop, program output, compositor, audio mix, thumbnails, tests. |
| `app/android/.../CameraForegroundService.kt` | 1,408 | Camera session, NDI, audio, health, display listener, controls. |
| `app/ios/Runner/AppDelegate.swift` | 1,115 | Entire iOS camera/native surface in one file. |

Widget build methods reach 192–265 lines (`app/lib/main.dart:1751`, `:2411`).

### 3.2 State management

Three paradigms coexist with no rule:

- Riverpod is used in the camera app (`camera_runtime_state.dart`, `ref.read(cameraRuntimeProvider…)`).
- `setState` is used heavily: **67** in `app/lib/main.dart`, **38** in `ndi_receive_view.dart`,
  **30** in `controller_mode_screen.dart`, **12** in `hub/lib/main.dart` (**147** total).
- The hub uses a mutable god object plus broadcast streams.

Consequence: no single source of truth at the UI layer; control state, persisted state, and Rust
state can disagree.

### 3.3 Error handling

- **37** `catch (_) {}` / `catch (_)` blocks silently discard failures. Examples:
  `app/lib/main.dart:27`, `hub/lib/hub_controller.dart:793`, `:2340`.
- Rust has ~**420** `unwrap()`/`expect()` occurrences. Not all are in tests; several are in live
  paths (`core/crates/ffi/src/api/camera_server.rs`, `ndi_native.rs`).
- No structured error taxonomy reaches the UI; users see stringified exceptions or nothing.

### 3.4 Observability

- No logging framework in Rust (no `tracing`/`log`).
- No logger in Dart; zero `print`/`debugPrint` calls.
- No log levels, correlation IDs, or diagnostic bundle for support.
- Failures are effectively invisible in the field.

### 3.5 Duplication

- `app/lib/local_look_asset_store.dart` and `hub/lib/local_lut_asset_store.dart` are near-identical.
- QR URI construction is re-implemented in Dart with a comment admitting it mirrors the Rust
  `endpoint_qr_uri` (`hub/lib/hub_controller.dart`, `qrUriFor`).
- NDI sender logic exists in Kotlin, Swift/ObjC++, and Rust.
- Protocol concepts are mirrored in Dart models (`HubCamera`, `HubProfile`, etc.).

## 4. Platform and feature audit

Status uses the legend in the program index.

| Area | Status | Evidence |
| --- | --- | --- |
| Rust protocol / state / pairing / discovery | **Implemented** | Clean crates; e2e tests exist (but suite does not compile). |
| TLS WebSocket client/server | **Implemented** | `core/crates/server`, `client`; auth and reconnect logic present. |
| mDNS discovery | **Partial** | `mdns-sd` crate; on-device LAN verification deferred. |
| Secure credential storage | **Partial** | `SecureStore` trait + desktop `KeyringStore` in `core/crates/pairing/src/store.rs`; **no FFI/mobile/desktop wiring found**, so tokens live in memory (`HubCamera.token`). |
| Protocol compatibility (current + previous) | **Missing** | `core/crates/proto/src/lib.rs:214` accepts only exact `PROTOCOL_VERSION`. |
| Android camera controls | **Partial** | Large native implementation; no device runtime verification in repo. |
| iOS camera controls | **Partial** | 1,115-line `AppDelegate.swift`; not built on macOS, not device-tested. |
| LUT apply on phone | **Partial** | Android GPU path present; iOS Metal path present; reference-image verification outstanding. |
| NDI send (phone) | **Partial** | Android + iOS senders present; Studio Monitor interop unverified; no device test. |
| **NDI receive/send (hub)** | **Linux runtime-verified; Windows/macOS loader implementation underway** | Shared desktop NDI APIs and OS-specific dynamic loaders now compile into the Rust source for Linux, Windows, and macOS. Windows/macOS runtime libraries are not bundled here; native platform builds, runtime initialization, discovery, send/receive, and interoperability remain unverified. See [G2 evidence](evidence/G2/README.md). |
| **USB-C clean output** | **Stub** | iOS returns `supported: false, reason: "clean-output renderer is not integrated"` (`AppDelegate.swift:150–154`). Android `startUsbCleanOutput` only returns status (`MainActivity.kt:184–188`). |
| **Capture-card input** | **Missing** | Hub reports `{'supported': false, 'status': 'not-integrated'}` (`hub/lib/hub_controller.dart:2198`). |
| Controller pairing QR scan | **Missing** | Controller pairing is manual entry; no scanner dependency. |
| Hub switcher (buses, cut/mix/FTB) | **Partial** | Logic present in `HubController`; tests failing; no hardware qualification. |
| Hub program NDI output | **Partial (Linux runtime-verified; Windows/macOS unverified)** | Shared program sender now uses OS-specific NDI loaders. The localhost FFmpeg monitor is Linux-only and is bypassed on Windows/macOS. Windows/macOS runtime and output interoperability remain open under PW-2.1/PW-2.2. |
| Audio mix / AFV / delay | **Partial** | Implemented in Rust/hub; drift and device sync unverified. |
| Clock sync / timecode | **Partial** | Best-of-ten estimator present; LAN/Wi-Fi accuracy unverified. |
| Health telemetry | **Partial** | Present on both platforms; hub consumption exists; device tests missing. |
| Restart restore | **Partial** | Switcher state persisted via SharedPreferences; behavior unverified. |
| Profiles | **Partial** | Implemented; five-camera evidence missing. |
| Hotkeys | **Partial** | Present and collision-checked; device/focus verification missing. |
| Diagnostics | **Partial** | Status surfaces exist; no structured logs or support bundle. |

## 5. Security audit

| Finding | Severity | Detail |
| --- | --- | --- |
| Tokens not in secure storage | High | `HubCamera.token` is in memory; no mobile Keychain/Keystore wiring. Re-pair on restart. |
| Default dev token | **Resolved in current working tree** | The implicit fallback was removed from the controller/session path; unpaired cameras now require pairing or an explicit credential. Regression coverage verifies refusal without a credential. OS-backed credential persistence remains open under PW-2.4. |
| Pairing lockout | Implemented | 5 attempts / 60 s (`core/crates/pairing/src/lock.rs`). |
| TLS pinning | Partial | Fingerprint carried in discovery/QR; enforcement coverage needs review. |
| Raw FFI | High | 55 `unsafe` blocks in `ndi_native.rs` (dlopen/dlsym/transmute/raw frames). Memory-safety review required. |
| No telemetry | Good | Matches privacy posture. |
| Logs | Risk | No logging means no accidental media leakage, but also no incident evidence. |

## 6. What is salvageable vs. what must change

**Salvageable with targeted work**

- Rust crates: `proto`, `state`, `discovery`, `pairing`, `server`, `client`, `tools`.
- FRB bridge and generated bindings (keep generated code out of review noise; regenerate in CI).
- Camera native control logic (extract, don't rewrite).
- Hub switcher/audio domain logic (extract from the god object).
- Existing tests as intent documentation (repair, don't discard).

**Must be restructured or replaced**

- `HubController` god object → domain services.
- `app/lib/main.dart` and `hub/lib/main.dart` → screens/widgets/services.
- `ndi_receive_view.dart` → receive service + widgets.
- `ndi_native.rs` → `ndi` module tree with a Windows/macOS loader.
- `CameraForegroundService.kt` and `AppDelegate.swift` → camera/NDI/audio/health/display modules.
- State management → one documented pattern.
- Error handling and logging → standards, not ad-hoc.

**Must be built**

- Windows/macOS NDI (load, bundle, sign).
- USB-C clean output (or explicitly descope).
- Secure credential storage on all targets.
- CI, release pipelines, signing, installers.
- Protocol compatibility window.
- Capture-card input (or explicitly descope).
- QR scanning (or explicitly descope).

## 7. Do-not-ship list

Until these are resolved, no build should be presented as production-ready:

1. Broken `cargo test` / `flutter test` and absent CI.
2. Hub NDI on Windows/macOS missing.
3. USB-C output advertised but stubbed.
4. Tokens outside secure storage.
5. No logging/diagnostics.
6. No signed/notarized artifacts.
7. No tested-device support matrix.

## 8. Impact on the plan

- **G0 (Stabilize)** is mandatory and comes first.
- **G1 (Architecture)** must precede feature completion; otherwise every new feature lands in a
  god file.
- **G2 (Platform)** must start early because Windows/macOS NDI is the longest-lead engineering
  risk and a hard shipping dependency.
- Feature slices from the Build Roadmap are re-sequenced behind these gates in
  [`04-production-roadmap.md`](04-production-roadmap.md).

## 9. Reproduction commands

```sh
# Core
(cd core && cargo check --workspace)
(cd core && cargo test --workspace)   # currently fails to compile

# Apps
(cd app && flutter analyze && flutter test)
(cd hub && flutter analyze && flutter test)

# Bridge
(cd bridge && flutter analyze && flutter test)
```

Record the exact output with the date in the gate evidence folder when re-running.
