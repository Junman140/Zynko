# G2 platform evidence

Status: **in progress**  
Started: 2026-11-27  
Predecessor gate: G1 remains open. Work on the NDI loader spike is authorized by the roadmap's
critical-path instruction to start Windows/macOS NDI as early as G0 permits. This does not close
G1 or G2.

PW-2.5 camera support-bundle version correction (2026-11-29): the camera bootstrap now reads `protocolVersion()` after Rust initialization and passes that value to the camera support export. The previous fixed `protocolVersion: 1` was stale after the Rust core moved to v2; failed core initialization leaves the optional field absent. `cd app && flutter analyze` reports no issues and the full app suite passes all 86 tests. This corrects the metadata path but does not replace a physical old/new peer compatibility run.

## 2026-11-30 Android camera endpoint startup

The Android 34 x86_64 emulator reached the camera preview, but enabling Hub pairing initially failed. Its app process had `ANDROID_DATA` but no `HOME`, `XDG_DATA_HOME`, or `LOCALAPPDATA`; the Rust token-store path required `HOME` on that path and failed before creating the camera identity. The Flutter bootstrap now configures the Rust store with the absolute application-support directory after Rust initialization. The FFI validates and creates that directory, then uses it for camera identity and token ledgers. A storage-root configuration failure is logged without preventing the camera preview from opening; pairing still reports its startup failure if persistence is unavailable.

After rebuilding and reinstalling the x86_64 debug APK **on the emulator**, the camera preview opened, the Hub pairing indicator became available, the app listened on port 9471, and the camera identity file appeared beneath the app-private support directory. Force-stopping and relaunching the app preserved that identity file byte-for-byte and reopened the listener. The tested APK is 203,503,035 bytes with SHA-256 `99fe96d88fd768de340326e7908c8d5d0f5bd0211ac96bfcf251887fa1bc1d6e`. A subsequent small bootstrap change isolated storage-root errors from the core-ready flag; it does not alter the successful path exercised by that APK. App analysis and the full 86-test suite pass after that change; FFI formatting and clippy pass. No personal phone was modified.

The same emulator was then used for an actual control exchange through an ADB port forward. A temporary host client pinned the camera's presented TLS certificate, completed six-digit-PIN PAKE pairing, authenticated with the issued token, and received object-valued `caps.get` and `state.get` replies. After force-stopping and relaunching the app, the presented TLS fingerprint was unchanged and the saved token authenticated again for both requests. Inspecting the app-private camera ledger through debug `run-as` confirmed the issued token's SHA-256 digest was present and the plaintext token was absent. PIN and token values were kept in private temporary files, were not written to the evidence, and were removed after the check. This verifies one Android emulator's endpoint, digest persistence, and protocol path. It does not establish the complete Flutter Hub UI/vault workflow, a physical phone, or shipping-platform acceptance.

An arm64-targeted debug APK after the storage-root bootstrap change also builds: 203,503,306 bytes, SHA-256 `65546bd22e28e7a2db64c10dfbd3857aa76e27b8aa804e2b9dabc963ccf3fff9`. Its archive contains arm64 `libzynko_ffi.so`, `libzynko_ndi.so`, `libndi.so`, and `assets/libndi_licenses.txt`. This package was inspected, not installed on a physical device. A later Android USB-status change has its own build checkpoint in [G3 evidence](../G3/README.md).

### Physical Android control link, 2026-11-30

A connected vivo V2419 (Android API 36, arm64) received an in-place debug APK update; app data was preserved. The camera preview opened on its physical camera and the pairing listener was reachable over the phone's LAN connection. A temporary host client pinned the phone's TLS identity, completed PIN-based PAKE pairing, authenticated with the issued token, and received object-valued `caps.get`, `state.get`, `health.get`, and `output.get` replies. After a forced app stop and restart, the same pinned identity and saved token authenticated again for all four requests. The app-private camera ledger contained the token's SHA-256 digest, omitted the plaintext token, and had file mode `600`. PIN, fingerprint, and token values were kept out of the evidence and removed from temporary host storage after validation. The USB-C cable provided ADB access; the pairing and control exchange used LAN. This is one physical Android control-link check, not the Flutter Hub UI/vault workflow or cross-device acceptance.

### Physical Android preview geometry, 2026-11-30

On the same vivo V2419, Zynko's rear-camera preview stretched a round fan to roughly three times its height, while the stock Camera app showed it nearly circular. Both apps used camera ID 0 and a 1280×720 preview stream. The Flutter Android texture already carried the sensor quarter-turn, so applying the full native sensor-to-display rotation projected the image into the wrong aspect. The monitor now subtracts the selected sensor orientation from the texture rotation and keeps the viewport at the stream aspect. An in-place debug APK install showed the fan nearly circular and window bars upright in the phone preview; Flutter analysis and the APK build completed successfully. The final APK installed on the phone has SHA-256 `5ea6c0ffaf2974496a0c48ff8e45893b9efa0891ad6ff4cac51b44dc358b5a40`. Tap-to-focus remains on the native sensor rotation and awaits a separate target-coordinate check. This verifies the physical rear preview on one Android phone; front-camera and NDI receiver geometry still need separate visual checks.

### Android autofocus follow-up, 2026-11-30

The Android Camera2 backend now chooses `CONTINUOUS_VIDEO` for preview when a lens advertises it, falling back to continuous picture, one-shot auto, or fixed focus according to the selected camera's modes. Tap-to-focus temporarily uses one-shot auto and an AF metering region. The service waits for a focused or unfocused lock result, then cancels the trigger and returns to the best supported preview AF mode; a three-second timeout also restores that mode if the device never reports a lock. Explicit focus lock and manual focus remain separate modes. Camera health now includes the Camera2 AF state, AF mode, and reported lens distance when available. This implements the existing M05 continuous-focus requirement on cameras that support a continuous AF mode without adding a model or an image-analysis stream.

The connected vivo V2419 advertised video AF and one AF region. After reconnecting it, the debug APK (SHA-256 `78e0091f7917c3f3b5042239bf74a5a110d99f99ee6a2129b47c232bf2b5ca1c`) installed in place, preserving app data. With the preview and NDI output active, Camera2 reported `CONTINUOUS_VIDEO` and `PASSIVE_FOCUSED`. An ADB preview tap changed the AF metering rectangle and the camera returned to `CONTINUOUS_VIDEO` with a passive focused state; NDI remained active at about 21 fps in the monitor. The recent device log contained no Zynko camera warning or fatal exception. Flutter analysis and the Android debug APK build completed successfully. Physical tap-target accuracy against a visible subject, near/far focus transitions, front-camera behavior, and sustained NDI performance remain open checks. An optional on-device subject detector can later select the AF region; its image-analysis cost and subject-selection behavior need device profiling before inclusion in the live camera path. [Camera2 AF behavior](https://developer.android.com/reference/android/hardware/camera2/CameraMetadata#CONTROL_AF_MODE_CONTINUOUS_VIDEO) and [ML Kit real-time guidance](https://developers.google.com/ml-kit/vision/face-detection/android#real-time_face_detection) are the implementation references.

## PW-2.1 / PW-2.2 desktop NDI loader (partial)

The shared desktop NDI implementation is conditionally compiled for Linux, Windows, and macOS. It
uses `dlopen`/`dlsym` on Unix and `LoadLibraryExW`/`GetProcAddress` on Windows, restricting Windows
dependency search to the loaded DLL's directory and standard system directories. The loader now
calls the vendor's versioned function-table entry point (`NDIlib_v6_3_load`, `NDIlib_v6_load`, or
`NDIlib_v5_load`) instead of incorrectly looking up each API call as a separately exported symbol.
Required function slots match the append-only prefix in the installed NDI SDK 6.3.2
`Processing.NDI.DynamicLoad.h`; the required receiver/sender structures were also checked against
the vendor headers. A 64-bit ABI test pins sizes and offsets for the find, sender, receiver, and
audio/video frame structures. The loaded handle remains in an RAII owner for the lifetime of the function
table. Runtime discovery checks explicit `NDI_LIB_PATH`, `NDI_SDK_ROOT`, and `NDI_RUNTIME_DIR_V6`
locations before standard paths. Linux discovery includes versioned `libndi.so.6` and
`libndi.so.6.x.y` names; Windows checks `NDI_RUNTIME_DIR_V6`, installed runtime directories, and
`PATH`; macOS checks `/usr/local/lib` and the SDK tree. Windows dependency search remains limited
to the loaded DLL's directory and standard system directories. The Linux-only FFmpeg localhost
monitor remains a development aid; Windows and macOS program output do not require it.

The Windows and macOS runtime libraries are not present in this checkout. The loader work therefore
does not claim SDK bundling, runtime initialization, or send/receive verification on those platforms.
NDI's official guidance describes dynamic loading and the installed Windows runtime and macOS
`/usr/local/lib` location in its [dynamic-loading guide](https://docs.ndi.video/all/developing-with-ndi/sdk/dynamic-loading-of-ndi-libraries). Its [software distribution guide](https://docs.ndi.video/all/developing-with-ndi/sdk/software-distribution) identifies `NDI_RUNTIME_DIR_V6` as the Windows runtime location environment variable.

## Verification

| Command / check | Result |
| --- | --- |
| `cd core && cargo fmt --all -- --check` | **Pass**. |
| `cd core && cargo clippy --workspace -- -D warnings` | **Pass**. |
| `cd core && cargo test --workspace --quiet` | **Pass** across all Rust workspace crates; one local-network NDI loopback remains ignored in the ordinary suite and is run separately below. |
| `cd core && cargo fmt --all -- --check && cargo clippy --workspace -- -D warnings && cargo test --workspace` after switching to the official function table | **Pass**; formatting, lint, all workspace tests, and doc tests pass. One local-network NDI loopback remains ignored by default. |
| `cd core && cargo clippy -p zynko_ffi -- -D warnings` | **Pass**. |
| `cd core && cargo test -p zynko_ffi` | **Pass** on Linux x86_64; 21 unit tests and 6 integration tests passed, 1 local-network NDI loopback test ignored. |
| `cd core && cargo test -p zynko_ffi` after switching to the official function table | **Pass**; 30 unit tests and 6 integration tests passed, with the live loopback ignored in the ordinary suite. |
| `cd core && cargo test -p zynko_ffi receives_a_frame_from_a_local_ndi_test_sender -- --ignored --nocapture` after switching to the official function table | **Pass** against NDI SDK/runtime 6.3.2; local NDI sender/receiver loopback succeeded. |
| Same live loopback with `NDI_LIB_PATH` forced to a nonexistent file and `NDI_SDK_ROOT` / `NDI_RUNTIME_DIR_V6` unset | **Pass**; the loader fell through to its staged versioned Linux SDK library path. |
| `cd core && cargo check -p zynko_ffi --target x86_64-pc-windows-gnu` | **Blocked before compiling `zynko_ffi`**: `dart-sys` needs `x86_64-w64-mingw32-gcc`, which is not installed on this Linux host. The Windows x64 compile job is configured on a native Windows runner. |
| `cd core && cargo check -p zynko_ffi --target x86_64-apple-darwin` | **Blocked before compiling `zynko_ffi`**: this Linux host has no Apple SDK/toolchain; native C dependencies reject the Apple target flags. macOS compile jobs are configured on native macOS runners. |
| Windows loader API metadata smoke check | **Pass** for `x86_64-pc-windows-gnu`; the target Rust standard library accepted the `LoadLibraryExW`/`GetProcAddress` declarations and `OsStrExt` path conversion. This does not compile the whole FFI crate or link/run Windows code. |
| `.github/workflows/ci.yml` NDI compile matrix | Configured for Windows x64, macOS ARM64, and macOS x64. Remote runs are not yet available as evidence. macOS-26 labels are used because GitHub retired macOS-14 runners in November 2026. |

## Remaining acceptance evidence

- Native Windows, macOS Apple silicon, and macOS Intel builds must pass on their configured runners.
- Run with licensed NDI runtimes installed; verify SDK availability, discovery, receive, send, audio,
  and shutdown on each platform.
- Verify the output against Studio Monitor, OBS, or vMix and record a device/runtime matrix.
- Establish the supported redistribution method and package the approved runtime or provide a
  documented installer prerequisite. No Windows/macOS NDI binaries have been added to this repo.

PW-2.1 and PW-2.2 remain open until these runtime and interoperability checks pass.

## PW-2.3 Hub desktop packaging (partial)

The CI workflow builds Linux, Windows, and macOS release bundles, then packages them as a Linux
QA tarball, a per-user Windows installer, and a macOS drag-and-drop DMG. Windows uses the checked-in
Inno Setup definition at `hub/windows/installer.iss`; it installs under the user's local Programs
directory and creates Start menu and optional desktop shortcuts. The macOS image contains the app
and an Applications link. Each runner uploads its unsigned package as a seven-day GitHub Actions
artifact and fails if the expected package is missing. Native runner executions and artifact
inspection are still pending. These are unsigned QA packages, not signed or redistributable
releases. Code-signing certificates, notarization credentials, NDI runtime staging, and clean
machine installation remain open acceptance work. Each package is accompanied by a SHA-256 checksum
manifest for transfer integrity. Optional signing is wired into CI: the Windows job signs the Hub
executable and installer when `WINDOWS_SIGNING_ENABLED=true`; the macOS job signs with the hardened
runtime, submits the DMG to Apple notarization, and staples the ticket when
`MACOS_SIGNING_ENABLED=true`. Secret names and owner-controlled setup are documented in
[release operations](../../06-release-operations.md). No signing variables or credentials are
configured in this checkout, so the workflow will produce unsigned QA packages until provisioned.

| Command / check | Result |
| --- | --- |
| Parse `.github/workflows/ci.yml` with Python PyYAML | **Pass**; workflow YAML parses with all three package steps. |
| `git diff --check` on the workflow, installer definition, and G2 evidence | **Pass**; no whitespace errors. |
| `cd hub && flutter build linux --debug` | **Blocked by host prerequisite**: `libsecret-1>=0.18.4` is not installed; native Windows/macOS builds require their configured runners. |
| Windows installer compile and macOS DMG creation | Pending native GitHub runner execution; Inno Setup and `hdiutil` are unavailable on this Linux host. |


## PW-2.7 default-token removal (acceptance met)

The implicit `dev-token` fallback has been removed from `HubController`, `HubCameraSubsystem`, and `HubCameraSessionCoordinator`. A camera with no stored or explicitly supplied credential stays disconnected and receives a clear pairing prompt in its link error. Paired credentials and explicit credentials continue through the existing bridge. Regression coverage verifies that the bridge is never called without a credential and that the paired path still connects. This closes PW-2.7's stated acceptance criterion; it does not provide persistent secure storage, which remains PW-2.4.

| Command / check | Result |
| --- | --- |
| `cd hub && flutter analyze` | **Pass**; no issues found. |
| `cd hub && flutter test` | **Pass**; all 199 tests passed, including paired manual endpoint restore through the credential vault. |
| `rg -n "dev-token" app/lib hub/lib core/crates/pairing` | **Pass**; no production code references remain. |
| `python3 scripts/check_dart_error_handling.py app/lib hub/lib packages/zynko_shared/lib` | **Pass**; all 104 production Dart files checked after adding both credential-store and controller-platform modules. |


## PW-2.4 secure credential storage (partial)

`hub/lib/hub_credential_store.dart` defines an injectable credential-store contract and a platform-vault adapter. Pairing writes the issued camera token to the vault before marking the camera paired; startup reads saved tokens to reconnect persisted paired cameras; unpair and camera removal delete the vault entry. Switcher persistence records the paired flag for manual endpoints but excludes their tokens. A restart-style Hub test now saves a paired endpoint, constructs a fresh controller with the same repository and credential store, and verifies it retrieves the token and reconnects. `app/lib/controller_credential_store.dart` stores the controller token separately from SharedPreferences, scoped to the Hub TLS fingerprint. `ControllerModeScreen` writes the token after pairing and reconnects from the vault on startup; its pairing and restart behavior use an injectable platform seam in `controller_mode_platform.dart`. Both Flutter apps use `flutter_secure_storage` 11.2.0, whose package documentation lists Android, iOS, macOS, Windows, and Linux support. The Hub's macOS adapter selects the legacy Keychain path so it does not require Keychain Sharing entitlements. The package documents platform credential protection, including Keychain on Apple platforms and DPAPI/Credential Manager on Windows. The Rust Hub and camera servers now persist only SHA-256 digests of random pairing tokens in restricted app-data files; the plaintext token remains in the client OS vault. The camera server also restores its TLS identity so the fingerprint remains stable across restarts. Pairing refuses to issue a token if its digest snapshot cannot be saved, and revocation is persisted before the in-memory ledger changes.

This is implementation progress, not platform acceptance: iOS device persistence and Windows/macOS Hub vault behavior have not been exercised on those platforms. Rust tests verify Hub controller-ledger restoration and revocation, camera-ledger restoration, stable camera TLS identity, and a real camera server restart where a saved token reconnects and later revocation survives another restart. The Android debug APK has now rebuilt after the Rust persistence changes across the four configured Rust Android targets. Hardware/runtime checks, OS-vault validation on every shipping target, and Windows/macOS packaging validation remain open. On a client-vault write failure after pairing, the new link is closed and the camera is not shown as paired. Vault deletion failures are surfaced in the camera link error. Linux desktop builds also require the system package `libsecret-1-dev` for this plugin backend.

| Command / check | Result |
| --- | --- |
| `cd hub && flutter analyze` | **Pass**; no issues found after credential-store integration. |
| `cd hub && flutter test` | **Pass**; all 199 tests passed, including paired endpoint persistence, token exclusion from preferences, and reconnect after controller reconstruction. |
| `cd app && flutter analyze` | **Pass**; no issues found after adding controller credential persistence and a testable link platform. |
| `cd app && flutter test` | **Pass**; all 52 tests passed, including fingerprint-scoped storage, pair-to-vault writes, and startup reconnect. |
| `cd app && flutter build apk --debug` | **Pass**; Android debug APK built with the secure-storage plugin. |
| Focused Hub camera session, bridge, inventory, credential-store, and switcher-state restoration tests | **Pass**; the full suite also passes with the new restart-style reconnect case. |
| Controller credential-store and startup-reconnect widget tests | **Pass**; verifies fingerprint scoping and restored-token connection through a fake platform. |
| `cd core && cargo test --workspace --quiet` | **Pass**; all workspace tests passed, one local-network NDI test remains ignored. |
| `cd core && cargo clippy --workspace -- -D warnings` | **Pass** after adding digest-backed server token persistence. |
| FFI camera restart integration test | **Pass**; paired token reconnects after restart with a stable TLS fingerprint; unpair remains revoked after a second restart. |
| `cd app && flutter build apk --debug` after Rust persistence changes | **Pass**; CargoKit compiled the FFI for ARMv7, ARM64, x86, and x86_64 Android targets and Gradle assembled the APK. |
| Hub controller token-ledger restart test | **Pass**; token validation and controller identity recover from the persisted digest snapshot, and revocation survives reload. |
| `cd hub && flutter build linux --debug` | **Blocked by host prerequisite**: CMake could not find `libsecret-1>=0.18.4`; `sudo` requires interactive authentication on this host, so the native dependency could not be installed here. |


## PW-2.5 protocol compatibility (acceptance met)

The wire protocol is now v2 and supports v1 as the immediately previous version. A server selects
the version from the first valid request, requires subsequent requests to use that version, and
tags replies, events, and pairing responses with the negotiated version. Current Rust control and
pairing clients start with v2 and retry with v1 only when the peer explicitly returns
`UnsupportedVersion`; unrelated authorization, pairing, or transport failures do not trigger a
downgrade. A client also rejects a peer that changes protocol version during an established session.

| Command / check | Result |
| --- | --- |
| `cd core && cargo test --workspace` | **Pass**; all Rust workspace unit, integration, and doc tests passed. One local-network NDI loopback test remains ignored. |
| `cd core && cargo test -p zynko-client --test compatibility -- --nocapture` | **Pass**; v2 control authentication and PAKE pairing both fall back to a strict v1 peer, and subsequent control requests stay on v1. |
| `cd core && cargo test -p zynko-server --test ws` | **Pass** in the workspace run; v1 interoperability and future-version rejection are covered. |
| `cd hub && flutter test` | **Pass**; all 199 tests passed, including current/previous-version compatibility checks. |
| `cd hub && flutter analyze` | **Pass**; no issues found after adding protocol-version replacement to the camera model copy operation. |

This demonstrates one-version skew in Rust control and pairing flows, server acceptance of a v1
peer, and Hub-side compatibility classification for current and previous camera versions. It does
not provide an old released Hub binary run or compatibility beyond the documented v1/v2 window.
