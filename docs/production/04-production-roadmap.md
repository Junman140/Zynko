# 04 — Production Roadmap

Status: Draft · Owner: Engineering + Product · Last updated: 30 Nov 2026

This roadmap replaces the "build everything, validate later" approach with gated delivery. It keeps
the feature slice IDs (C/M/H/S/O/R) from the Build Roadmap as references, and adds the production
gates and remediation work the prototype never had.

F00 remains open. The product review added D-11 (full/minimal/deferred phone controller) and D-12
(full phone-side LUT library vs receive/apply/restore only) to the decision register in
[`01-scope.md`](01-scope.md#8-blocking-open-decisions). Recommendations are recorded there for
owner review; they are not treated as approved scope changes. Until decided, G1 work should avoid
deepening controller-specific architecture and preserve only changes that improve shared boundaries.

## 1. Gate model

| Gate | Name | Question it answers | Exit evidence |
| --- | --- | --- | --- |
| **G0** | Stabilize | Can we trust the baseline? | Green CI on `main`, reproducible builds, clean tree policy. |
| **G1** | Architecture | Can we change the code safely? | God files split, one state pattern, typed errors/logging, test seams. |
| **G2** | Platform | Can it run on the shipping platforms? | Windows/macOS NDI, secure storage, packaging skeleton, compatibility. |
| **G3** | Feature complete | Is v1 scope actually implemented? | Every in-scope FR has passing acceptance evidence. |
| **G4** | Hardening | Is it fast, stable, and secure? | Performance budgets met, soak/fault/security results. |
| **G5** | Field validation | Does it work for real operators? | Device matrix verdicts, network impairment, beta event, runbook drill. |
| **G6** | Release | Can we ship and support it? | Signed artifacts, store approval, release checklist, rollback proven. |

**Rule:** a gate does not close until its evidence is committed under `docs/production/evidence/G<x>/`
(or an equivalent durable location) and reviewed. No later gate starts on an open predecessor
unless explicitly waived in writing.

## 2. Assumed team and estimates

Estimates are placeholders for planning, not commitments. Re-baseline at the end of G0.

- Assumed team: 1 tech lead, 2 mobile engineers (Android/iOS), 1 Rust/native engineer,
  1 Flutter/desktop engineer, 1 QA/DevOps (can be shared/part-time).
- Unit: engineer-weeks (EW), ranges.
- Calendar assumes the team works gates in the order shown with the parallelism noted.

## 3. G0 — Stabilize (2–3 weeks)

Goal: make the repository trustworthy before any structural or feature work.

| ID | Work package | Depends | Exit evidence | EW |
| --- | --- | --- | --- | --- |
| PW-0.1 | Fix core test compile (update NDI test call sites; no behavior change) | — | `cargo test --workspace` green | 0.5 |
| PW-0.2 | Repair or explicitly quarantine stale Flutter tests; no silently skipped tests | — | `flutter test` green in app and hub, or quarantined with tracked issues | 1.5 |
| PW-0.3 | CI pipeline: core (Linux), app/hub analyze+test, bridge, format/lint, generated-code check | PW-0.1, PW-0.2 | Required checks on PR; branch protection on `main` | 1.5 |
| PW-0.4 | Repository hygiene: commit current work, define branch/PR/review rules, generated-code policy, ignore artifacts | — | Clean `git status`; documented policy | 0.5 |
| PW-0.5 | Pin toolchains (Rust, Flutter, NDK, Xcode, CMake) and document clean-checkout build | PW-0.3 | Clean-runner build succeeds for core + app + hub | 1 |
| PW-0.6 | Dependency and license inventory baseline (cargo-deny, Dart licenses, NDI) | PW-0.3 | Report committed; blockers listed | 1 |

**G0 exit:** all checks green on a clean checkout; CI enforcing; no untracked prototype work.

## 4. G1 — Architecture (4–6 weeks)

Goal: make change safe. No new user-facing features during G1 except fixes required by G0/G1.

Latest PW-1.5 native decomposition: iOS NDI sender lifecycle/frame submission now lives in the Xcode-registered `CameraShellPluginNdi.swift`; iOS audio Pigeon host methods and legacy callback adapters now live in `CameraShellPluginAudio.swift`, while engine/tap ownership remains in `CameraAudioCapture.swift`; iOS device-health collection now lives in `CameraShellPluginHealth.swift`; camera capability discovery/inventory construction lives in `CameraShellPluginCapabilities.swift`; and normalized AVFoundation control application now lives in `CameraShellPluginControls.swift`, with external-display status and URL-opening helpers in `CameraShellPluginDisplayAndLinks.swift`, leaving the Pigeon adapter in `CameraShellPlugin.swift` (587 lines). Android NDI reader/thread ownership lives in `CameraNdiFrameReader.kt`; external-display discovery, presentation lifetime, and display-listener registration/event routing live in `UsbPresentationSession.kt`; the static foreground-service host bridge, pending camera configuration, and event API now live in `CameraForegroundServiceApi.kt`; foreground notification/channel ownership lives in `CameraForegroundNotification.kt`; validated LUT request parsing lives in `CameraGpuLutStateParser.kt`; desired LUT/flat-monitor state and renderer application/persistence now live in `CameraGpuLookState.kt` and `CameraGpuLookSession.kt`; external-display surface retention and GPU attachment lifecycle live in the tested `UsbOutputRendererSession.kt`; normalized camera-control mapping/request application/result projection lives in `Camera2ControlMapper.kt`; applied-control capture callbacks and projection now live in `Camera2AppliedControlsCapture.kt`; NDI output/session restoration and frame-reader lifecycle now live in `CameraNdiOutputSession.kt`; NDI sender startup plus Camera2 output configuration now use the rollback-tested `CameraNdiStartCoordinator.kt`; bounded reconnect backoff/callback ownership lives in `CameraReconnectScheduler.kt`; preview request construction/default restoration lives in `Camera2PreviewRequestFactory.kt`; CameraCaptureSession setup/repeating request submission lives in `Camera2PreviewSessionCoordinator.kt`; USB-output status projection lives in the tested pure `CameraUsbOutputStatusProjector`; USB request sequencing, rollback, and completion now live in `CameraUsbOutputRequestSession`; and requested/rear/first-camera selection lives in the tested `Camera2CameraSelectionPolicy`. NDI YUV output filtering and ranking now live in the tested `CameraNdiFormatSelector`; preview size selection, FPS preference, sensor/display rotation math, and reconfiguration input validation/selection now live in pure policies; `CameraForegroundService` is currently 936 lines. Control mapping accepts the preview session's target FPS so reconfiguration applies manual shutter durations against the new frame rate, rather than the prior session's rate. Manual shutter timing is tested against FPS and sensor limits; capture-result projection into applied-control state is isolated in the pure `Camera2AppliedControlsProjector` with JVM coverage for requested white balance and active preview metadata. `CameraGpuLookFailureMapper` maps LUT/preview renderer exceptions to stable codes and safe operator messages, and `CameraOperationFailureMapper` maps Camera2 control, reconfiguration, capability reads, NDI/USB output, camera open, audio, and app-navigation failures to stable codes and safe operator text; native exception details stay in Android warning logs. iOS camera start, control, capability, identify, and audio failures now use safe Pigeon messages while retaining diagnostic logs. Android compile/unit validation passes with 90 tests across twenty suites. iOS compilation remains pending macOS access. The service and iOS camera plugin still need additional responsibility extraction and platform validation. Device-level contract validation remains open.

Sequencing review (2026-11-28): the documentation contains a proposed built-in switcher decision and a proposed/deferred RTMP/SRT direction, while the production scope remains draft for approval and the open-question checklist is still unchecked. These are recommendations and draft scope statements, not a recorded owner approval; first supported phone models, controller/LUT scope, fractional frame rates, and distribution choices also remain open. No new user-facing scope is being added under G1. PW-1.3 Flutter file-size/ownership targets are met; remaining architecture work is concentrated in native composition, typed-result coverage, and platform validation. G0 and G1 remain open.

PW-1.6 native error-handling gate now scans production Android Kotlin and iOS Swift for empty/comment-only catch blocks and Kotlin catches that discard the exception; its five scanner tests pass. The Dart gate still checks all production Dart sources. Both checks run in CI. Android shutdown and reconfiguration cleanup paths now log caught Camera2/EGL failures instead of silently suppressing them. Typed-result migration remains open.

Android NDI frame status now carries a stable code and safe operator message; raw YUV/RGBA rejection details stay in native logs, and the Dart status view maps unknown native text to a generic safe message. NDI sender start/stop exceptions are converted to safe Pigeon failures. The GPU renderer uses a clean program pass for NDI and USB and a separate phone-preview pass when flat monitoring is enabled; YUV frames are not sent when the GPU path is active. Android compilation and 79 JVM tests pass; app analysis and 85 Flutter tests pass. Real Camera2, GPU, NDI, and external-display output still require device validation, so PW-1.5/PW-1.6 and G1 remain open.

The Android NDI output session now uses the active GPU renderer as its frame source when the GPU preview is ready, avoiding a second Camera2 YUV surface on devices with limited stream combinations. It returns `preview_not_ready` while that GPU preview is opening; the sender startup coordinator rolls the native sender back on this error. Direct preview retains the YUV-reader path. Android Kotlin compilation and 79 JVM tests pass across 18 suites; this is an orchestration check, with frame output and recovery still awaiting hardware validation.

USB-C startup now rolls back its requested-output state when Camera2 reconfiguration fails, so a failed USB attempt no longer leaves NDI blocked by a stale request. A revision guard prevents late callbacks from undoing a newer output command, and a superseded start returns a stable error. `CameraUsbOutputRequestSession` now owns request sequencing, rollback, and result delivery outside the foreground service. Android Kotlin compilation and 90 JVM tests pass across 20 suites. The real renderer session reports attachment failures through its notice callback, so request-session tests alone do not establish physical attachment recovery. Camera preview recovery after a failed native reconfiguration and physical USB/NDI switching still require device validation.

External-display show/dismiss work queued from a camera thread now rechecks the current USB request on the UI thread before acting. This prevents a delayed task from applying an obsolete output command. Android compilation and the 90-test JVM suite pass after the change; display hot-plug and presentation ordering still need device validation.

Unexpected synchronous presentation open/dismiss exceptions now complete the USB command with stable start/stop failure codes and restore the prior requested state. Two request-session regressions cover both directions. The presentation implementation itself handles some display and renderer exceptions through notices, so these JVM cases are limited to the injected request boundary; physical failure reporting remains open.

Hub camera-health projection now maps only recognized peer warning and network-quality values into operator state. Unknown warnings become a generic safe message; malformed battery percentages are discarded. A regression sends private-path values through a peer health payload and confirms they are absent from projected health. Hub analysis is clean and all 241 Flutter tests pass. PW-1.6 remains open for remaining native/transport boundaries.

The Hub selected-camera panel now builds its format and lens menus through pure model rules. Format options reject malformed, non-finite, fractional, and duplicate frame-rate entries; lens options reject duplicate or missing IDs and leave stale current selections unselected. This prevents malformed peer capability data from crashing the settings widget. Focused model and widget regressions pass, and the full Hub suite passes 243 tests. Fractional-rate product policy remains an F00 decision; this change does not claim support for it. G1 remains open.

The same panel now validates peer-advertised numeric ranges and control values before constructing its sliders, and falls back to a known mode when a control-mode field is malformed. Focused model and widget checks, Hub analysis, and all 244 Hub tests pass. This closes a separate malformed-state widget crash path; device-side control application still needs validation.

The camera's remote output handler now treats a standalone `ndi: off` command as a stop, applies stop requests before output starts, rejects NDI and USB-C being requested together, and serializes concurrent changes. Android's Pigeon host rejects starting either output while the other is active or requested. This enforces the v1 single-output boundary in the current camera app paths; device-level switching and failure recovery remain open.

The camera remote format command now rejects fractional, non-positive, non-numeric, and out-of-platform-range dimensions/FPS instead of silently truncating values such as 29.97 FPS to 29. App analysis, focused router regressions, and the full 86-test app suite pass. Fractional frame-rate support remains an F00 product decision and is not implied by this integer command path.

Hub NDI receiver diagnostics now publish stable failure codes and safe text to controllers. The controller formats those codes and falls back to safe text for older or unknown Hub payloads; it also bounds displayed camera status labels and frame counters. Hub analysis and all 240 Hub tests pass; app analysis and all 85 app tests pass. Native receiver failure and controller display behavior still need end-to-end device validation.

PW-1.6 Hub camera controls now retain typed state-refresh outcomes through the subsystem boundary. When a control or lock response omits changed fields and the follow-up state request fails, the operation returns `camera.control_state_refresh_failed` with safe text rather than silently returning success. The Hub suite and analysis pass; remaining operation boundaries still need review.

The Hub pairing dialog now consumes the typed pairing result directly, so identity-store failures that happen before camera state changes still reach the operator as safe text. The dashboard also retains the selected-camera state-refresh result and reports failures after the settings dialog closes. Hub analysis and all 229 tests pass; broader PW-1.6 migration remains open.

The paired-camera Connect action now also consumes its typed result. Phone-endpoint identity failures are now retained in the remote-server session's safe error state, so automatic startup and Settings both expose them; the Settings action consumes the typed result without duplicating an error already shown in the view. Safe-message regressions cover camera transport and endpoint identity failures. Hub analysis is clean and all 240 Hub tests pass; PW-1.6 remains open.

Execution has started under the project owner's written G0 waiver, recorded in the [G0 evidence](evidence/G0/README.md#owner-directive-to-proceed-with-g1). PW-1.1 acceptance is met: fake camera-platform and bridge seams, injected service/platform fakes, and characterization tests let the app and Hub UI/domain suites run without physical camera or NDI hardware. PW-1.2 has moved hub camera/switcher/profile models, profile persistence/catalog/application operations, switcher-state persistence and restoration, payload projection, tally policy, rights coordination, command/transition orchestration, audit history, camera state/health and response mapping, camera event routing, clock synchronization and session connect/pair/disconnect coordination, LUT transfer/application, control/status operations, remote command routing and endpoint lifecycle, audio settings and program-source routing, authorized program-output configuration and publication, remote NDI diagnostics publication, camera and NDI input catalog/coordinator logic, discovery polling, pairing, camera-link lifecycle, inventory lifecycle, and switcher bus state out of `HubController`; the camera bridge, service graph, and link orchestration are now composed in `hub_camera_subsystem.dart`, while switcher policy/state/publication and remote controller endpoint/command composition are in `hub_switcher_runtime.dart`; persistence scheduling and restore orchestration are composed by `hub_switcher_persistence_coordinator.dart`. `HubController` is now a 280-line composition root, with its camera, switcher, profile, and NDI/audio facade APIs grouped into four library part files while behavior remains in the tested services; PW-1.2 acceptance is met. The new inventory coordinator has direct tests for add/remove/restore side effects, including remote tally/disconnect and local audio, NDI, and bus cleanup. PW-1.3 also extracted NDI receiver-session, program-output lifecycle, frame-plan construction, thumbnail decoding/polling, audio-control state/dispatch ownership, safe NDI failure reporting, and the local Program monitor process launcher, plus source tile, monitor, mixer, and switcher dashboard widgets; NDI camera-name resolution is a pure tested helper, and `ndi_receive_view.dart` is now 590 lines. Remote camera command application, tally publication, identify timeout, format application, and LUT operations now live in `camera_remote_command_session.dart`. Saved-look control/LUT application and partial-failure reporting now live in `camera_look_application_session.dart`; preview orientation math is isolated in the pure, tested `camera_preview_rotation.dart` helper. `app/lib/main.dart is now 588 lines; saved-look actions, preview lifecycle, Hub connection actions, device-state handling, and LUT/monitor controls are grouped into six same-library modules under 120 lines each. Control-sheet capability defaults, format filtering, and native-result normalization now live in the tested `camera_control_draft.dart`; `camera_control_sheet.dart` is 485 lines. The physical main-file size target is met; the Hub selected-camera panel is now 549 lines with capability and health rules in a 61-line model and its telemetry refresh sequence in `CameraTelemetryRefreshButton`. The Hub dashboard state is 394 lines and delegates navigation/chrome to `HubDashboardShell` (98 lines), selected-camera modal composition to `HubCameraSettingsDialog` (56 lines), and hotkey editing to `HubHotkeyEditorDialog` (83 lines). PW-1.3 acceptance is now met: all handwritten Dart feature files are at most 600 lines, the camera-monitor state delegates rendering to `CameraMonitorView` and monitoring aids to `CameraMonitorOverlay`, and current camera-app widget/service tests plus analysis pass. PW-1.4 acceptance is met in `packages/zynko_shared`: both apps now use the same content-addressed asset-store implementation, `ZynkoResult` and failure DTOs, structured logger, bounded diagnostics, and redacted support-bundle types; app-specific LUT directories and `.cube` files remain unchanged, and the duplicate store wrappers were removed. `DiagnosticsService` now retains the bounded in-memory event ring and writes redacted JSONL records to rotating local support-directory logs, with persistence failures counted and observable; both app bootstraps initialize persistence before recording startup events. Both apps export schema-versioned recursively redacted support bundles; richer device and per-link telemetry remains G3 work. Typed-result migration now covers profile catalog operations with rollback, switcher-state restore failures, camera-capability loading with safe operator feedback, controller pairing, Hub requests, and response-envelope validation through `ControllerModePairingSession`, `ControllerModeRequestSession`, and `ControllerModeEventProjector`; interactive camera look and monitor controls now return safe typed failures through `CameraOperationFailureReporter`, Hub camera pairing returns stable safe failures while logging transport detail, and camera control/lock/output/identify/format and status-read APIs return typed results with profile and dashboard failure handling; broader migration remains open. The camera app also has role-selection, monitor-overlay, control-sheet, live-monitor, settings-route, remote-command routing/session, Hub connection lifecycle, saved-look/control-state and persistence, NDI sender lifecycle, camera capability/state-stream, LUT/look-settings, preview-lifecycle, remote-output, and remote-controller dashboard/connection-card modules. `ControllerModeEventProjector` decodes Hub lifecycle/state events and bounded thumbnails outside `ControllerModeScreen`; endpoint preference/vault access lives in `ControllerEndpointRepository` with typed failures, and `ControllerLinkSession` now owns the native handle and event-subscription lifecycle with typed connect/disconnect results. The screen is now 578 lines. PW-1.7 structure-only extraction is complete; details and validation are in the [G1 evidence](evidence/G1/README.md).

PW-1.5 now routes camera-shell requests and native events through versioned Pigeon APIs, with generated Dart/Kotlin/Swift sources and CI regeneration checks. The duplicate Android/iOS method dispatchers are removed, contract tests cover version negotiation and event decoding, and the iOS plugin, texture, audio, device-health, and capability-inventory responsibilities are split into Xcode-registered files. Android external-display surface attachment now lives in `UsbOutputRendererSession`, apart from the foreground camera service; JVM tests cover surface replacement, renderer recreation, invalid surfaces, and attach failures. Android compile and 48 unit tests pass, while physical USB-C plug/unplug, rotation, sustained-output, and renderer-recovery checks remain open. A real iOS compile, device verification, and further native responsibility decomposition remain open. iOS NDI resolution selection is explicitly unsupported pending native implementation. PW-1.6 typed failures now include switcher-state restore, native camera-capability loading, NDI source discovery, and LUT upload/application, with stable codes, structured exception logs, and safe UI feedback. Camera connect/pair/disconnect/unpair lifecycle results and cleanup, clock-sync sampling outcomes, stream, malformed state-sync, preview lifecycle, remote LUT status, Hub pairing, remote-controller endpoint, NDI source refresh/receiver and program-output startup, stop, audio, status, thumbnail, and monitor operations, focus-control, camera discovery, secure credential persistence, inventory removal/deletion, manual endpoint parsing, identify publication, and control-sheet failures now retain safe operator text while diagnostic logs keep failure context; broader typed-result migration remains open. `NdiReceiveView` is now 585 lines after extracting the local Program monitor launcher, receive-error reporting, and program-output view actions; the broader widget-ownership review remains open. See [G1 evidence](evidence/G1/README.md).

| ID | Work package | Depends | Exit evidence | EW |
| --- | --- | --- | --- | --- |
| PW-1.1 | Test seams: fake camera platform, fake bridge, service fakes, characterization tests | G0 | UI/domain tests run without hardware | 2 |
| PW-1.2 | Extract hub domain services from `HubController` (discovery, pairing, link, switcher, audio, profiles, persistence, authority) | PW-1.1 | `hub_controller.dart` deleted or < 300 lines; services unit-tested | 4 |
| PW-1.3 | Split Flutter UI: `app/lib/main.dart`, `hub/lib/main.dart`, `ndi_receive_view.dart` | PW-1.1 | No feature file > ~600 lines; widgets are dumb | 3 |
| PW-1.4 | Create `packages/zynko_shared`: DTOs, LUT store, Result, logging, diagnostics | PW-1.2, PW-1.3 | Duplication removed; both apps consume it | 2 |
| PW-1.5 | Native split + typed platform interface (Pigeon or typed channel) + contract tests | PW-1.1 | Android/iOS files split by concern; interface versioned | 3 |
| PW-1.6 | Error handling + logging standard applied (no empty catches; typed errors; structured logs) | PW-1.2, PW-1.3 | CI error-handling gate; typed-error migration; diagnostics export works | 2 |
| PW-1.7 | Split `ndi_native.rs` into `ndi/` module tree (structure only) | G0 | Linux behavior unchanged; tests green | 1.5 |

**G1 exit:** no god files, one state pattern, typed errors, structured logs, test seams in place.

## 5. G2 — Platform (5–8 weeks)

Goal: the shipping platforms actually work. Start the NDI work as early as G0 allows; it is the
longest-lead risk.

PW-2.1/PW-2.2 loader work has started while G1 remains open: the shared desktop NDI implementation
now has Unix and Windows dynamic-loader paths, runtime discovery locations, and Windows/macOS
cross-compile jobs. It now resolves NDI's versioned function table and discovers the installed Linux
6.3.2 runtime; the full Linux suite and live NDI sender/receiver loopback pass. Windows/macOS native
build and runtime/interoperability evidence remain open. See [G2 evidence](evidence/G2/README.md).

PW-2.3 now packages a Linux QA tarball, a per-user Windows Inno Setup installer, and a macOS DMG
from the Linux/Windows/macOS release-build matrix; the workflow uploads unsigned artifacts for
seven days. Native runner results, NDI runtime staging, and certificate-backed signing remain open.
PW-2.4 now stores client tokens in
the Flutter OS vault and server allow-lists as SHA-256 digests, restores camera and Hub ledgers after
restart, and preserves the camera TLS fingerprint. Rust restart/revocation tests and an Android APK
build pass; shipping-platform vault validation remains open. See [G2 evidence](evidence/G2/README.md).

An Android 34 emulator exposed a camera-endpoint startup failure because its app process did not
provide `HOME` or another desktop data-directory environment variable. The camera bootstrap now
passes its app-private support directory to the Rust token store. The rebuilt emulator app opened
the camera preview and Hub pairing listener, created its camera identity, and preserved that identity
across a force-stop/relaunch. A pinned host client then completed PAKE pairing, authenticated,
read camera capabilities/state, and reauthenticated with the saved token after another restart;
the app-private ledger contained the token digest without plaintext. The x86_64 APK and checks are
recorded in [G2 evidence](evidence/G2/README.md). Flutter Hub UI/vault integration, physical-device
pairing, and release validation remain open.

PW-2.5 now uses protocol v2 with v1 retained as the immediately previous compatible version.
Servers negotiate from the first request and preserve that version on replies/events; current Rust
clients retry authentication and pairing with v1 when a v1 peer rejects v2. Rust protocol, client,
pairing, and server version-skew tests pass. See [G2 evidence](evidence/G2/README.md).

The camera support bundle now receives its protocol version from the initialized Rust core instead
of recording a fixed v1 value. When core initialization fails, the optional field is omitted.
App analysis and all 86 Flutter tests pass after this correction.

| ID | Work package | Depends | Exit evidence | EW |
| --- | --- | --- | --- | --- |
| PW-2.1 | Windows NDI: loader (`LoadLibrary`/`GetProcAddress`), SDK bundling, send/receive | PW-1.7 | NDI send/receive verified with Studio Monitor/OBS/vMix on Windows | 3 |
| PW-2.2 | macOS NDI: loader (`dlopen`/framework), SDK bundling, send/receive | PW-1.7 | Same verification on macOS (Intel + Apple silicon) | 3 |
| PW-2.3 | Hub packaging skeleton: Windows installer, macOS app bundle, signing hooks | PW-2.1, PW-2.2 | Installable dev builds; signing pipeline documented | 2 |
| PW-2.4 | Secure credential storage: Android Keystore, iOS Keychain, Windows DPAPI/Credential Manager, macOS Keychain; wire `SecureStore` | PW-1.5 | Tokens survive restart; never in plaintext prefs | 2 |
| PW-2.5 | Protocol compatibility: accept current + previous version; version-skew tests | G0 | Old/new peer matrix passes | 1.5 |
| PW-2.6 | (Conditional, D-7) Capture-card input: Media Foundation (Windows), AVFoundation (macOS) | PW-2.1, PW-2.2 | Capture device enters input model; mapped/tallied | 4–6 |
| PW-2.7 | Remove `dev-token` and other prototype shortcuts | PW-2.4 | No production path uses a default token | 0.5 |

**G2 exit:** NDI works on Windows and macOS; credentials are secure; protocol tolerates one version
of skew; packaging path exists.

## 6. G3 — Feature complete (6–10 weeks)

Goal: every in-scope FR is genuinely implemented, not stubbed.

PW-3.1 Android implementation has started under the owner's instruction to continue through the
roadmap while predecessor work remains open. The Android camera service can render the live camera
frame to a full-screen secondary-display surface, preserve aspect ratio with black letterboxing,
and attach/detach that output as a compatible display is connected or removed. Flutter output
telemetry refreshes on those display/surface changes. Android debug APK build and app checks pass;
device-level 1080p and cable-cycle evidence is still open, and iOS remains a stub. This work does
not close G1, G2, or G3. See [G3 evidence](evidence/G3/README.md).

Android USB status now retains a safe presentation or renderer-attachment failure reason while a
connected display has no attached output. A new surface or successful attachment clears the reason,
and a presentation-open failure publishes a status refresh. Unknown preview dimensions no longer
advertise an unverified `1080p` mode. Kotlin compilation passes; the failure
path and recovery still need an external-display device run. See [G3 evidence](evidence/G3/README.md).

A 2026-11-30 physical Android run on a vivo V2419 confirmed LAN PIN pairing, pinned control
reconnect after app restart, and 1920×1080 NDI video reception. It also exposed that microphone
capture was never started with NDI; the app now couples the two lifecycles, and the final APK sent
48 kHz audio frames to the host receiver. Android's gain setting now scales transmitted PCM and
audio status includes a measured peak. Short Full NDI receiver samples delivered fewer frames than
the 30 fps target, so throughput needs controlled investigation. The USB-C cable gave ADB access, but Android enumerated
only its built-in display, so PW-3.1 clean-output acceptance is still open. The short media sample
does not close PW-3.3's gain calibration, external-input, or drift criteria. See [G2](evidence/G2/README.md)
and [G3](evidence/G3/README.md) evidence.

The same phone exposed that the GPU sender ignored the NDI resolution setting. The sender now
reads back at the selected long edge while redrawing the full monitor preview. In brief physical
receiver samples, 1280×720 delivered 159 frames in 15 seconds and 640×480 delivered 441 frames in
15 seconds; the phone's original 1920 setting was restored afterward. This is a useful bandwidth
option, while sustained frame rate and thermal acceptance remain open. The Output settings page now
listens to live sender status; the phone showed its size change while that page stayed open. See
[G3 evidence](evidence/G3/README.md).

PW-3.7 has an initial Hub support-export link snapshot: anonymous camera and NDI slots report
control, video, and audio connection states separately. The snapshot omits camera/source identities,
network addresses, and receiver error text. Hub analysis, the focused projection test, and all 245 Hub tests pass; field
telemetry and the full G3 acceptance review remain open.

| ID | Work package | Depends | Exit evidence | EW |
| --- | --- | --- | --- | --- |
| PW-3.1 | USB-C clean output on iOS and Android, or explicit descope (D-8) | G2 | Clean 1080p on tested devices; plug/unplug; or decision recorded | 3–5 |
| PW-3.2 | Controller QR scanning, or explicit descope | G1 | Scan → pair → resync works; or decision recorded | 1.5 |
| PW-3.3 | Audio completeness: external/USB input (D-9), gain/meter, drift | G2 | Device-lab audio evidence; or decision recorded | 3 |
| PW-3.4 | Health/lifecycle completion and warnings on both platforms | G1 | 2 h powered stream; warnings recover | 2 |
| PW-3.5 | Profiles/LUT completeness: five-camera apply, trims, results | G1 | Five-camera evidence; persistence/reapply | 2 |
| PW-3.6 | Switcher completion: buses, transitions, tally, recovery, dead-input policy | G2 | Hardware switcher evidence; failure scenarios | 3 |
| PW-3.7 | Diagnostics/support bundle and per-link status | G1 | Export bundle redacted; distinguishes control/video/audio | 1.5 |
| PW-3.8 | Accessibility, localization (if D-4), UX polish | G3 | Review sign-off; localization complete if in scope | 2–4 |

**G3 exit:** all in-scope FRs pass acceptance; deferred items have signed decisions.

## 7. G4 — Hardening (4–6 weeks)

Goal: prove performance, stability, and security under load and failure.

| ID | Work package | Depends | Exit evidence | EW |
| --- | --- | --- | --- | --- |
| PW-4.1 | Performance profiling and budgets (CPU/GPU/memory/bandwidth/latency) | G3 | Budgets met or waived; report committed | 2 |
| PW-4.2 | Soak/endurance harness: 4 h camera, 4 h five-input hub | G3 | Flat memory, no growing drops, no thermal shutdown | 2 |
| PW-4.3 | Fault injection: network loss, reconnects, lens/format changes, restart | G3 | Recovery matrix passes | 2 |
| PW-4.4 | Security review + penetration test of pairing/TLS/token storage/FFI | G2, G3 | Findings fixed or accepted; threat model committed | 2 |
| PW-4.5 | Fuzz/property tests: protocol, LUT, QR, TXT, JSON | G1 | No crashes/hangs on corpus; CI fuzz smoke | 1.5 |
| PW-4.6 | UX/accessibility review and polish | G3 | Sign-off | 1.5 |

**G4 exit:** NFR targets met or explicitly waived; no high-severity security finding open.

## 8. G5 — Field validation (4–6 weeks)

Goal: prove it works for real operators on real networks.

| ID | Work package | Depends | Exit evidence | EW |
| --- | --- | --- | --- | --- |
| PW-5.1 | Device matrix execution (supported phones, hub hardware) | G4 | Verdicts per device/feature; supported list published | 2 |
| PW-5.2 | Network impairment and router matrix | G4 | Client isolation/multicast/Wi-Fi loss results | 1.5 |
| PW-5.3 | Beta at a real event/service | G4 | Show completes; show-stoppers fixed | 2 |
| PW-5.4 | Incident/rollback runbook drill | G4 | Drill record; time-to-recover measured | 1 |

**G5 exit:** a complete production runs with the intended camera count; support list and runbook
are proven.

## 9. G6 — Release (3–4 weeks)

Goal: ship signed, compliant, supportable artifacts.

| ID | Work package | Depends | Exit evidence | EW |
| --- | --- | --- | --- | --- |
| PW-6.1 | Signing, notarization, installers (Windows/macOS), Android/iOS release builds | G5 | Signed artifacts install on clean machines/devices | 2 |
| PW-6.2 | Store submissions, privacy forms, third-party notices, NDI attribution | G5 | Approvals or documented status; notices shipped | 2 |
| PW-6.3 | Release candidate validation against the checklist | G5 | RC checklist signed | 1 |
| PW-6.4 | Launch, rollback plan, post-release monitoring | G6 | Release notes, rollback verified | 1 |

**G6 exit:** release gate signed; rollback proven; support process live.

## 10. Critical path and parallelism

```
G0 ──► G1 ──► G2 ──► G3 ──► G4 ──► G5 ──► G6
        │       │
        └───────┴──► (PW-1.7 NDI split can start during G1)
                 └──► PW-2.1/2.2 start as soon as PW-1.7 lands
```

- **Critical path:** G0 → G1 (hub/native extraction) → G2 (Windows/macOS NDI) → G3 → G4 → G5 → G6.
- **Longest-lead risk:** Windows/macOS NDI. Start the loader work in G1/G2, not G3.
- **Parallelizable:** Android and iOS feature work; hub feature work after domain extraction;
  documentation and device-lab prep during G1/G2.
- **Feature freeze:** no new features in G1; only remediation and fixes.

## 11. Milestones and demos

| Milestone | When | Demo |
| --- | --- | --- |
| M0 Baseline green | End G0 | CI dashboard; clean-checkout build |
| M1 Architecture | End G1 | Services/providers demo; diagnostics export |
| M2 Cross-platform NDI | End G2 | Windows and macOS hub switching a real NDI feed |
| M3 Feature complete | End G3 | Full v1 flow on supported devices |
| M4 Hardened | End G4 | Soak + fault + security results |
| M5 Field proven | End G5 | Beta event recording + runbook drill |
| M6 Shipped | End G6 | Signed artifacts + release notes |

## 12. Requirement traceability

Original slices remain the feature references; gates are the production wrapper.

| Requirement | Original slices | Production gates |
| --- | --- | --- |
| FR-1 lenses | M03, M04, M07, M08 | G1, G3 |
| FR-2 manual controls/locks | C02, M03–M07, M22, H02 | G1, G3 |
| FR-3 formats/fps | M03, M04, M08, M22 | G3 |
| FR-4 LUTs | C03, M09, M10, M20, M21, H03 | G3 |
| FR-5 monitoring aids | M11 | G3 |
| FR-6 NDI send | F01, F05, M14, M15, M20, S10 | G2, G3 |
| FR-7 USB-C clean output | F06, M16, M17, M20 | G3 (conditional D-8) |
| FR-8 audio | M12, M13, M14, M15, S11 | G3 (conditional D-9) |
| FR-9 discovery/pairing | C04, C05, C06, H01, M22 | G2, G3 |
| FR-10 remote settings | C02, C06, M22, H02 | G3 |
| FR-11 profiles | C03, M21, H03, O06 | G3 |
| FR-12 clock/tally/identify | H04, S10, O04, O05 | G3 |
| FR-13 health telemetry | M18, M19, H04, O08 | G3 |
| FR-14 long-running | M01, M02, M18, M19, R01, R02 | G4, G5 |
| FR-D1…D6 hub ops | H01–H04 | G1, G3 |
| FR-S1…S10 switcher | S01–S12 | G2, G3 |
| Controller (O01–O08) | O01–O08 | G3 |
| NFR-1…NFR-12 | F03, F05, C06, M01, M02, S09, R01, R02 | G4, G5, G6 |
| Distribution/compliance | R03, R04, R05 | G5, G6 |

## 13. Re-baseline rule

At the end of G0, replace the estimates in this document with measured ones based on:

- actual time to green CI,
- actual size of the refactor (file/line counts after extraction),
- NDI platform spike results,
- device availability.

If a gate slips, adjust scope (defer a conditional item) before extending the date. Do not silently
drop quality gates.
