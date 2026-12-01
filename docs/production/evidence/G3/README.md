# G3 feature-completion evidence

Status: **in progress — PW-3.1 Android implementation partial**
Started: 2026-11-28
Predecessors: G1 and G2 remain open. The owner instructed work to continue through the roadmap; this
work-package spike does not close either predecessor or G3.

## PW-3.1 USB-C clean output

The Android camera service now has an external-display output path:

- It discovers displays that support Android presentations and opens a full-screen `Presentation`
  with a black background on the first compatible external display.
- The shared camera GPU renderer can target both the in-app preview and an external `SurfaceView`
  using EGL surfaces in the same GLES context. The secondary output renders the same camera texture
  and LUT result without CPU frame copies.
- The external viewport uses aspect-fit sizing and clears the remaining area to black.
- Display and surface lifecycle callbacks create and destroy the external EGL target on plug, unplug,
  presentation dismissal, and surface replacement. The camera's existing event channel asks the
  Flutter layer to refresh Hub output telemetry after those changes.
- Starting USB output before the camera service or an external display exists retains the requested
  state; the renderer attaches when capture and a compatible display become available.

This remains implementation evidence only. No phone-to-external-display HDMI/DisplayPort path was
available for the device check, so the work has not demonstrated external pixels, clean 1080p, color/orientation correctness,
thermal behavior, cable-cycle recovery, or compatibility across Android manufacturers. Android output
uses the selected camera preview format; selecting/forcing a validated 1080p output mode remains
open. iOS continues to report USB clean output as unsupported. PW-3.1 remains open pending its device
matrix and iOS implementation or an owner-recorded D-8 scope decision.

## Verification

| Command / check | Result |
| --- | --- |
| `cd app && flutter analyze` | **Pass**; no issues found. |
| `cd app && flutter test --reporter compact` | **Pass**; all 52 app tests passed. |
| `cd app && flutter build apk --debug` | **Pass**; Android debug APK built after EGL secondary-output integration. |
| `git diff --check` | **Pass** for the Android implementation and roadmap/evidence edits. |
| External-display device matrix | **Pending**; no Android DP Alt Mode device or HDMI display is available on this host. |

## 2026-11-29 Android build checkpoint

`cd app && flutter build apk --debug --target-platform android-arm64` passes after the USB request-session, presentation-dispatch, remote format, and support-bundle changes. The APK is 203,488,439 bytes with SHA-256 `c3dcd1053ee03ff718c9d680c5acb4c3dd2fe4595a91ce54bbb05dc7f2572f83`; its arm64 archive includes `libzynko_ffi.so`, `libzynko_ndi.so`, `libndi.so`, and `assets/libndi_licenses.txt`. Android Kotlin compilation and 90 JVM tests across 20 suites pass. This is package and orchestration evidence only; no new device-output claim is made.

An Android 34 x86_64 emulator run on 2026-11-30 opened the virtual-camera preview after the Rust storage-root fix. The same run recovered the Hub pairing listener and stable camera identity across app restart, as detailed in [G2 evidence](../G2/README.md). No NDI receiver, USB-C display, real camera sensor, or thermal endurance was exercised in the emulator, so PW-3.1 remains open.

The arm64-targeted debug APK after the storage-root startup adjustment builds; its size, checksum, and archive inspection are recorded in [G2 evidence](../G2/README.md). It has not been used for physical USB-C or NDI acceptance.

## 2026-11-30 USB output status follow-up

When an Android external display is present but its presentation cannot open, the presentation session now retains a safe failure reason and publishes a status refresh. Renderer-attachment failure likewise persists a safe reason until a new surface arrives or attachment succeeds. Closing the renderer or receiving a valid surface without one also publishes a status refresh. The USB status projector uses the safe failure reason when output was requested but no output is attached, so the operator does not see an indefinite “Preparing clean output” state after a known failure. It also leaves the mode unknown until the active preview supplies positive dimensions instead of advertising an unverified `1080p`. `:app:compileDebugKotlin --offline` and the native error-handling gate pass; no external display was attached for this change. The request still expresses desired output state, and PW-3.1 remains open for real pixel, recovery, and cable-cycle evidence.

The updated arm64-targeted debug APK builds after the status-refresh and mode corrections: 203,503,306 bytes, SHA-256 `eb123fe3efe938f995de924d9a89faa2c9b3baec4211b5ad81586e07203267e4`. Its archive includes the arm64 Rust FFI and NDI libraries plus `assets/libndi_licenses.txt`. It was not installed on a physical device.

## 2026-11-30 physical Android NDI and USB-C check

A vivo V2419 running Android API 36 was attached to the host with a USB-C cable for ADB. The Android display service enumerated only display 0, the phone's built-in screen. No secondary presentation display or HDMI/DisplayPort receiver was attached, so clean external pixels, cable-cycle recovery, and USB-C output support remain unverified. NDI discovery and media reception below used the LAN connection, not the USB cable.

The first physical NDI receiver run got 1920×1080 video but no audio frames after 15 seconds. Tracing the app showed that the NDI sender was started without calling the existing microphone capture API. `PigeonCameraShellPlatform` now starts microphone capture when the native NDI sender reports running, rolls back the sender if capture cannot start, and stops microphone capture when NDI stops. Android `CameraAudioManager` now releases a recorder after startup failure, releases resources when stopping, and is stopped during activity destruction.

The rebuilt arm64-targeted debug APK was installed in place on the phone. The first audio-enabled build yielded 106 video frames at 1920×1080 and 90 audio frames over a 15-second receiver sample. After an Android microphone-cleanup and PCM-gain follow-up, another 15-second receiver sample yielded 127 video frames at 1920×1080 and 66 audio frames. The receiver reported audio connected at 48 kHz with two output channels. These checks demonstrate a real media path on one device, but 1080p receiver frame counts were below a sustained 30 fps. Android now scales outgoing PCM by its gain setting and reports a measured peak in audio status; neither behavior was calibrated with a known input signal during this run.

The physical run also exposed that the GPU sender ignored the configured NDI resolution and always read back the full preview. It now draws the clean program into a viewport capped by the selected long edge, reads back that smaller frame, then redraws the full monitor preview before presenting it. The GPU-fix APK is 203,502,745 bytes with SHA-256 `d7fd5d62c1d20ece181f016c7a6759d0c2fd534fd73f688552e7af3c5422071d`. At the selected 1280 setting, the host received 1280×720 video, 159 frames in 15 seconds, and the phone displayed 28 fps on a separate spot check. At the selected 640 setting, the host received 640×480 video, 441 frames in 15 seconds, and the phone displayed about 30 fps. The phone's resolution preference was restored to its original 1920 setting after the comparison. These short samples reveal a strong resolution/throughput tradeoff but do not identify how much time is spent in GPU readback, NDI encoding, and LAN transport.

The Output settings page initially kept a one-time copy of the NDI size and fps while it was open. It now listens to the sender session. On the final installed APK (203,503,089 bytes, SHA-256 `9e55d76fb2c46d71c11cea56d8929277673eb30a09b4541495ccaf3027b2be63`), changing the resolution from 1920 to 640 updated the open page's live readout from 1920×1080 to 640×480. The saved preference was checked at 1920 after restoring it, and the app was stopped to release camera and microphone. App analysis and the Android APK build pass after this UI change. Audio/video drift, external USB microphone routing, thermal endurance, and the broader G3 device matrix remain open. PW-3.3 and G3 remain open.

## PW-3.7 anonymous per-link support status (partial)

`HubSupportLinkStatusProjector` now builds support-export rows with separate control, video, and audio states for camera and remembered NDI links. Rows use local slot numbers and exclude camera IDs, names, network addresses, NDI source names, and raw receiver errors. The Hub support bundle includes these rows in its configuration context, which the shared diagnostics service recursively redacts. A focused regression injects a camera identity, address, NDI source name, and private-path receiver error and checks they do not appear in the projected rows. Hub analysis is clean, the focused test passes after the final input-key filter, and the full Hub suite passes all 245 tests. Runtime telemetry freshness, broader support-bundle privacy review, and field export validation remain open; PW-3.7 and G3 remain open.
