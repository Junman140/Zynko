# G0 execution evidence

Status: **in progress; G0 is not closed**  
Run date: 2026-11-27  
Checkout HEAD: `3f77812299e84c2c9c5e97f0c27007b2cd61efc4`  
Environment: Linux x86_64; Rust 1.97.1; Flutter 3.47.6; Dart 3.13.5; Android SDK 36.0.0;
OpenJDK 17.0.21.1; Gradle 9.3.1; CMake 3.22.1; NDK 28.2.13676358.

The checkout contained extensive pre-existing modifications and untracked files during this run.
Results describe the current working tree, not a clean checkout. No files were committed.

## Owner directive to proceed with G1

On 2026-11-28, the project owner explicitly instructed this task to continue beyond G0 and not stop
at G0. This is recorded as the written waiver allowing G1 execution while G0 exit evidence is
incomplete. The waiver permits G1 work only; it does not mark G0 complete or waive the G0 exit
items below, and later gates remain ordered behind G1 unless separately waived in writing.

## Checks completed

| Work package | Command | Result |
| --- | --- | --- |
| PW-0.1 | `cd core && cargo fmt --all -- --check` | **Pass** |
| PW-0.1 | `cd core && cargo clippy --workspace -- -D warnings` | **Pass** |
| PW-0.1 | `cd core && cargo test --workspace` | **Pass**; all tests selected by the normal workspace run passed. The ignored NDI local sender/receiver test was run separately and passed (next row). |
| PW-0.1 NDI integration | `cd core && cargo test -p zynko_ffi receives_a_frame_from_a_local_ndi_test_sender -- --ignored --nocapture` | **Pass** on Linux x86_64 with the pinned Rust 1.97.1 toolchain; 1 ignored test executed and passed against the local NDI test sender. |
| PW-0.2 app | `cd app && dart format --output=none --set-exit-if-changed lib test && flutter analyze && flutter test` | **Pass**; formatting clean, analysis clean, 31 tests passed in the current working tree. |
| PW-0.2 hub | `cd hub && dart format --output=none --set-exit-if-changed lib test && flutter analyze && flutter test` | **Pass**; formatting clean, analysis clean, 174 tests passed in the current working tree. |
| PW-0.3 bridge | `cd bridge && flutter analyze && flutter test` | **Pass**; analysis clean, 3 tests passed. |
| PW-0.3 generated code | `cd bridge && flutter_rust_bridge_codegen generate`; `cd core && cargo fmt --all`; then `git diff --exit-code -- bridge/lib/src/rust core/crates/ffi/src/frb_generated.rs` | **Pass**; generated Rust is normalized with rustfmt before comparing outputs. |
| PW-0.3 branch protection | GitHub `main` branch protection | **Configured and re-verified 2026-11-27**; seven checks are now required, including `Dart error handling`; checks must be current, admins are included, and force pushes/deletion are disabled. No approval count is required because the repository currently lists only its owner as a collaborator. |
| PW-0.6 Dart inventory | [`dart-dependency-licenses.md`](dart-dependency-licenses.md) | **Captured**; 126 third-party non-SDK package versions have a license file in the resolved cache. The inventory now includes the first-party `zynko_shared` path package; package-provided SPDX identifiers are absent and policy review remains. |
| PW-0.6 Rust inventory | `cd core && cargo deny check` | **Pass**; advisory, ban, license, and source checks passed. It reports duplicate dependency-version warnings and `allo-isolate` has no manifest license field. |
| PW-0.5 Linux | `cd app && flutter build linux --debug` | **Pass**; produced `app/build/linux/x64/debug/bundle/camera_app`. |
| PW-0.5 Linux | `cd hub && flutter build linux --debug` | **Pass**; produced `hub/build/linux/x64/debug/bundle/control_hub`. |
| PW-0.5 Android | `cd app && flutter build apk --debug --target-platform android-arm64 --verbose` | **Pass**; Gradle 9.3.1 completed `assembleDebug` in 9m26s using API 36, Build Tools 36.0.0, NDK 28.2.13676358, and CMake 3.22.1. APK: `app/build/app/outputs/flutter-apk/app-debug.apk` (164 MB). The package contains `libzynko_ffi.so`, `libzynko_ndi.so`, NDI runtime libraries, and `assets/libndi_licenses.txt`; APK archive contains arm64-v8a, armeabi-v7a, and x86_64 native libraries. |
| Repository diff | `git diff --check` | **Pass** |

The five old NDI test call sites now pass the current audio-selection arguments. The remaining
Clippy findings were cleared without altering runtime behavior. The app and hub suites were
updated to their current UI flows; the hub pairing test now fixes the hub identity and scopes
actions to its camera row. Linux library discovery was moved out of generated FRB code into
`bridge/lib/src/rust_lib_loader.dart`, so binding regeneration preserves the runtime behavior.

The workflow in `.github/workflows/ci.yml` now runs the Rust checks, all three Flutter package
checks, the FRB regeneration diff check, and a secret scan. It pins Rust 1.97.1 and Flutter 3.47.6.
The app's Android Gradle configuration pins SDK API 36, Build Tools 36.0.0, NDK 28.2.13676358,
and CMake 3.22.1. The APK build confirmed these tools and native outputs. Local validation uses
OpenJDK 17.0.21.1 and Gradle 9.3.1; Xcode is unavailable
on this Linux host, so iOS/macOS toolchain validation remains for a macOS runner.
`flutter doctor -v` also found both the SDK's `platform-tools/adb` and `/usr/lib/android-sdk`'s
`adb`; Android CI should use the SDK-managed tools explicitly.

## Remaining G0 work

- Run the workflow on GitHub and prove the checks from a clean checkout.
- Add a second reviewer before enforcing the documented one-approval minimum; the current collaborator list contains only the owner.
- Finish repository hygiene and review the existing user changes before creating a clean commit.
- Validate iOS/macOS toolchains on a macOS runner.
- Review the Dart license texts, approve the accepted-license policy, and complete NDI notices; the package inventory is captured and Rust dependencies are checked by `core/deny.toml`.

## 2026-11-28 app validation follow-up

The controller pairing, request, and response-handling changes were validated with `cd app && flutter analyze && flutter test --reporter compact`: analysis clean and all 72 app tests passed. The Dart error-handling gate passed across 121 production Dart files, and `git diff --check` passed. This updates app validation evidence only; the clean-checkout, reviewer, macOS, and policy-review items above still prevent G0 closure.

## 2026-11-28 GitHub state check

Read-only GitHub API checks found no workflow runs in the repository yet. `main` currently requires the seven documented status checks (`core`, app, hub, bridge, generated bindings, secret scan, and Dart error handling), enforces them for administrators, and disallows force pushes and branch deletion. The collaborator list still contains only `Junman140`, so a required independent approval cannot be enabled without another reviewer. No external changes were made. G0 remains open pending a pushed workflow run from a clean checkout, an independent reviewer, remaining macOS and license/NDI notice work, and repository hygiene.

The 2026-11-28 controller UI error-handling follow-up was revalidated with app analysis and the full app suite: analysis clean and all 73 tests passed. The Dart error-handling gate passed across 121 production Dart files, and `git diff --check` passed.

The shared-store and native-policy follow-up was revalidated on 2026-11-28: `cargo fmt --all -- --check`, `cargo clippy --workspace -- -D warnings`, and `cargo test --workspace` pass; the normal Rust run leaves one NDI local-sender integration test ignored (its staged-SDK execution was recorded above). The app passes formatter, analysis, and 78 tests; Hub passes formatter, analysis, and 232 tests; `packages/zynko_shared` passes formatter, analysis, and 11 tests. These working-tree results do not close G0: the checkout is still dirty, a clean-checkout GitHub run and independent reviewer are outstanding, and macOS plus license/NDI notice review remain open.

The 2026-11-28 typed profile-result migration was revalidated with `cd hub && flutter analyze` and the complete Hub suite: analysis clean and all 236 tests passed. This is working-tree evidence only; the clean-checkout and review items above still keep G0 open.

The camera-monitor failure reporting changes were validated with app analysis and the full app suite: analysis clean and all 74 tests passed. The Dart error-handling gate passed across 122 production Dart files, and `git diff --check` passed.

The Hub pairing follow-up was validated with `cd hub && flutter analyze` and `cd hub && flutter test --reporter compact`: analysis clean and all 205 Hub tests passed. The Dart error-handling gate passed across 122 production Dart files, and `git diff --check` passed.

The typed Hub camera-control API migration was validated with `cd hub && flutter analyze` and the full Hub suite: analysis clean and all 205 tests passed. The Dart error-handling gate passed across 122 production Dart files, and `git diff --check` passed.

The Hub camera-format typed-result follow-up was validated with `cd hub && flutter analyze` and `cd hub && flutter test --reporter compact`: analysis clean and all 206 Hub tests passed. The Dart error-handling gate passed across 122 production Dart files, and `git diff --check` passed.

The typed Hub status-read migration was validated with `cd hub && flutter analyze` and the full Hub suite: analysis clean and all 207 tests passed. The Dart error-handling gate passed across 122 production Dart files, and `git diff --check` passed.

The 2026-11-28 validation pass also ran the current Rust CI commands locally: `cargo fmt --all -- --check`, `cargo clippy --workspace -- -D warnings`, and `cargo test --workspace` passed; the workspace run left the NDI SDK integration test ignored (the separate local run recorded above passed on 2026-11-27). `cargo deny check` exited successfully with license-metadata and duplicate-dependency warnings, so legal/license review and Dart/NDI notice approval remain open. Flutter analysis/tests passed for app (77), Hub (226), bridge (3), and `packages/zynko_shared` (8). Local checks do not replace the first clean GitHub workflow run, macOS runner validation, independent review, or repository-hygiene review; G0 remains open.

The 2026-11-28 attempt to mirror the Hub Linux release workflow locally stopped during CMake configuration because this host lacks `libsecret-1-dev`; `sudo` cannot authenticate in this session. The GitHub Linux job installs that dependency before building, so the runner remains the authoritative release-build check. No project files were changed by the failed local attempt.

## 2026-11-28 G0 external-state recheck

Read-only `gh run list --branch main` still returns no workflow runs. The collaborator list still
contains only `Junman140`. Branch protection remains active for administrators, requires the seven
checks (`core`, `flutter (app)`, `flutter (hub)`, `flutter (bridge)`, `bridge generated bindings`,
`secrets`, and `Dart error handling`), and disables force pushes and branch deletion; the required
approval count remains unset because no second reviewer is available. No GitHub state was changed.
G0 remains open for a clean-checkout workflow run, independent review, macOS validation, license/NDI
notice review, and repository hygiene.
