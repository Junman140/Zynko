# Zynko Build Roadmap

*Execution plan for [Mobile Broadcast Camera Ecosystem Technical Documentation](Mobile%20Broadcast%20Camera%20Ecosystem%20Technical%20Documentation.md) · Draft · 28 October 2026*

This roadmap decomposes the proposed product into small increments that each leave something testable or demonstrable. The technical document is the source of product scope, architecture and detailed platform guidance; this file is the source for sequencing and slice-level acceptance.

## How to use this roadmap

- Work top to bottom through the dependency graph. A slice can be pulled forward only when its listed dependencies are satisfied and its assumptions are checked.
- Every slice should end in a reviewable artifact: working software, a measured prototype, or an approved decision. Attach test output, a screen recording, benchmark, or device-matrix entry as evidence.
- Where a slice contains several control families or integration stages, implement and review those as ordered sub-slices; do not wait for the entire row to finish before merging demonstrable progress.
- Keep the first release bounded to the v1 scope in Part 1.3 of the technical document. The explicit v1.x candidates are listed at the end here.
- Do not estimate the entire roadmap from the phase estimates in Part 15.1. Refine slice estimates after the feasibility work, when the major platform and licensing unknowns have evidence.
- Slice IDs are stable references for issues, pull requests and release notes. “Depends on” names hard prerequisites; independent work can proceed in parallel.

### Definition of done for every slice

1. Acceptance checks in the slice pass on the named target(s), with limitations recorded rather than silently hidden.
2. Errors and unsupported capabilities are visible and recoverable; no UI reports success until the device's actual state is known.
3. Automated tests are added at the appropriate layer, or the slice records why a hardware/manual check is the only meaningful test.
4. Logs/diagnostics identify failures without recording video, audio or unnecessary personal data.
5. User-facing behavior and the device/support matrix are updated when the slice changes setup, compatibility or operation.

## Build sequence at a glance

| Wave | Outcome | Slices |
| --- | --- | --- |
| 0. Resolve risk | Product decisions and measured feasibility for camera, outputs and switcher | F00–F08 |
| 1. Shared foundation | Buildable monorepo, one protocol/state model, secure device communication, fake camera | C01–C07 |
| 2. Phone camera | Working iOS and Android camera, controls, looks, audio and outputs | M01–M22 |
| 3. Camera operations | Desktop discovery, remote controls, profiles and health | H01–H04 |
| 4. Live switcher | Inputs, multiview, transitions, program output, audio and recovery | S01–S12 |
| 5. Multi-camera operation | Controller, clock/frame alignment and production profiles | O01–O08 |
| 6. Ship and support | Performance, field validation, operator documentation and distribution | R01–R05 |

Waves are ordering guidance, not a promise that each wave must finish before parallel work starts. In particular, the fake camera enables hub work while physical camera features are in progress.

## Wave 0 — Resolve product and technical risk

These are short, evidence-producing spikes. Do not build full features against an unresolved license or unproven video pipeline.

**Current feasibility status (1 November 2026):** The owner confirms the existing commercial NDI license covers Android and iOS. Standard NDI SDK v6.3.2.0 is staged locally (ignored by Git); High Bandwidth-only remains the v1 choice and HX is deferred. Android now has a native sender using the processed GPU preview frames and active microphone capture. The iOS sender path is wired to the SDK's static library and capture/audio callbacks, but has not yet been built on macOS or tested on an iPhone. F05/F07 still require Studio Monitor/receiver tests, representative phones and hub hardware measurements. Clean USB output remains unsupported.

**Deferred-environment note (owner directive, 2 November 2026):** macOS/Xcode compilation and iPhone testing are deferred until Mac access exists; do not treat them as blockers for other waves. All iOS-dependent verification is parked and tracked here, while development continues on Linux-buildable slices (hub NDI ingest, switcher state, controller/sync work in the Rust core and Flutter hub).

| ID | Build slice | Depends on | Acceptance / evidence |
| --- | --- | --- | --- |
| F00 | Lock the v1 product decisions: first supported phone models, regional frame-rate defaults, 29.97/59.94 support, initial languages, price/distribution, and whether v1 includes an OBS/vMix bridge or direct phone RTMP/SRT. Confirm the single-switcher direction in ADR-007, plus the v1 scope of the second-phone controller and phone-side LUT library. | — | Product decisions are recorded; in/out-of-scope list and owner for any deferred decision are agreed. The built-in switcher remains the planned v1 path unless this decision explicitly changes. Controller role and phone-side LUT library are explicitly decided, including any v1.x deferral. |
| F01 | Resolve NDI SDK, mobile distribution and branding terms; verify whether mobile HX send is available under the intended license. | — | Owner confirmed the existing commercial license covers Android and iOS; Standard High Bandwidth-only is recorded for v1, HX remains deferred, and NDI attribution/linkage is in the camera UI. Release-level end-user terms and codec obligations remain in R04. |
| F02 | Create the monorepo and prove the Flutter↔Rust↔native bridge on a real Android phone, a real iPhone and desktop. Add repeatable local build instructions and CI build checks for the selected targets, including a macOS runner for iOS. | F00 | A button calls Rust, reaches Kotlin/Swift as applicable, returns the real device model, and succeeds in CI/build validation. Toolchain versions and generated bindings are reproducible. |
| F03 | Prove a minimal native live preview and one manual exposure change on representative Android and iOS devices. Record format, startup time, frame rate and device capability gaps. | F02 | Both platforms capture and display a stable preview, apply a manual exposure value where supported, and report actual capability/value. Unsupported devices fail clearly. |
| F04 | Prove the native GPU frame path and .cube LUT application on both platforms, without sending frames through Flutter or Rust. | F03 | A reference image passes through the LUT on each platform; measured image difference, frame rate, memory and heat are recorded; UI overlays can be shown on preview without entering the clean output path. |
| F05 | Build NDI sample senders for mobile and measure full-NDI feasibility; verify HX path against F01. Measure 1080p30/60 load on representative phones. | F01, F03 | Studio Monitor receives a correctly timed image (and a test audio stream if SDK path permits); CPU, heat, bitrate, dropped frames and SDK constraints are documented. ADR-006 is settled. |
| F06 | Prove clean external-display output and hot plug/unplug recovery on iPhone 15+ and at least one Android DP Alt Mode phone. Test multiple adapter/display modes and at least two adapter brands. | F03, F04 | HDMI capture receives clean 1080p with no UI; absent display, mode selection, unplug and replug are handled; verified model/adapter combinations are recorded. |
| F07 | Prototype the desktop switcher’s riskiest path: evaluate the GPU, NDI, capture-card, audio and thumbnail library choices, then receive five NDI streams, show a multiview, switch one program feed and send it as NDI at 1080p30. | F01, F02, F05 | Repeatable benchmark records CPU/GPU/network, frame drops and latency on a representative mid-range computer. Selected and rejected library options are recorded; ADR-007 is confirmed or revised and minimum hub hardware is evidence-based. |
| F08 | Assemble the test kit in Part 3.6 and establish baseline metrics and the first device matrix. Measure startup, control latency, glass-to-glass latency, heat/battery and network load for the feasibility prototypes. | F03–F07 | Kit includes the planned older/newer iPhones, Android flagship/mid/low-end/DP Alt Mode devices, multiple adapters, powered HDMI/Ethernet hub, transmitter/receiver, capture card, Wi-Fi 6 router, gigabit switch, tripods and cooling clips. Repeatable procedures and device rows are marked Tested or To test; prototype targets and deviations are documented. |

## Wave 1 — Shared foundation

Implement the source of truth once in Rust. Keep the mobile video frames native/GPU-resident; the shared core owns control, state, profiles, discovery and timing.

**Wave 1 status:** C01–C07 complete. All shared-foundation slices are implemented in [`core/crates`](core/crates) with passing Rust tests (`cargo test --workspace`, clippy/fmt clean); C07's fake camera lives in [`core/crates/tools`](core/crates/tools) and is documented in [`tools/README.md`](tools/README.md). On-device verification (real phone, mDNS on a physical LAN) is deferred to the end of the build per the current working directive; hub work (Wave 3, H01) can now proceed in parallel with the phone-camera slices (Wave 2).

| ID | Build slice | Depends on | Acceptance / evidence |
| --- | --- | --- | --- |
| C01 | Define versioned protocol envelope, request/reply/event types, error codes and serialization fixtures. | F02, F00 | Rust tests cover valid/invalid messages, unsupported versions, IDs and error payloads; sample JSON matches Part 6.3 and can be decoded by Dart/Kotlin/Swift bindings. |
| C02 | Define capability, camera state, validated absolute-value commands (with explicitly named focus/zoom nudges as the only relative operations), backend interface and state-diff events. | C01 | Unit tests cover unsupported/out-of-range values, device rounding, last-writer metadata and state diffs. Repeating an absolute command is harmless; a fake backend proves commands update one authoritative state model. |
| C03 | Define versioned profile and LUT metadata formats: partial-apply fields, SHA-256 identity, intensity, compatibility and per-field apply results. | C02 | Fixture profiles round-trip; invalid versions/hashes and missing assets return actionable errors; capabilities determine skipped fields without failing unrelated fields. |
| C04 | Implement mDNS advertise/browse for camera and hub plus manual-IP and QR/manual-address fallback. Include iOS Bonjour/local-network declarations and Android network/multicast permissions and multicast lock. | C01 | Camera/hub discover each other on a normal LAN; permissions are declared/requested correctly; discovery denial, multicast filtering and client isolation have a usable fallback and setup guidance. |
| C05 | Implement six-digit-PIN PAKE pairing, token issue/revocation, pinned TLS identity and secure credential-storage interfaces. | C01, C04 | Correct PIN pairs; wrong PIN is never transmitted as plaintext; five failures lock for 60 seconds; unpair revokes access; tokens use OS secure storage on each target. Security review of the protocol is recorded. |
| C06 | Implement authenticated WebSocket `/v1` client/server, command responses, event streams, ping/pong, bounded slider updates, binary thumbnail/LUT transfers, reconnect backoff and resynchronization. | C01, C02, C05 | Integration tests verify authorization, latest-value slider throttle (at most 30 updates/second), 2-second heartbeat/6-second offline threshold, 1/2/4…10-second retry and `state.get` recovery; control round trip is measured on the LAN against the 100 ms target. |
| C07 | Build the fake camera and protocol test client with configurable capabilities, health, LUT/output states and a visible animated test pattern. | C02, C04, C05, C06 | Hub can discover, pair with and control multiple simulated cameras; disconnect/reconnect and unsupported-control scenarios are repeatable without phones. |

## Wave 2 — Phone camera app

The mobile UI may be shared, but camera capture, GPU work, audio and outputs remain native. Deliver the same capability-aware behavior on iOS and Android while recording platform-specific limitations.

**Wave 2 status:** M01–M19 are implemented across Android/iOS (camera shell, controls, LUT, overlays, audio, output scaffolds, health/lifecycle). Android Standard NDI video/audio sending is integrated: video uses the processed GPU preview readback, and active `AudioRecord` capture is sent as NDI audio. The iOS sender path links the Standard static SDK and uses processed camera frames plus active `AVAudioEngine` input. Both send synthesized NDI timecodes, identify themselves with NDI product connection metadata, and echo receiver tally changes. Remote PTZ/control messages remain unimplemented; Studio Monitor interoperability is unverified. iOS still needs a macOS build and device test. Android checks pass (`flutter analyze`, `flutter test`, arm64 debug APK build); the APK includes the NDI runtime and third-party notices. No Android device was attached for runtime stream testing. M20 provides exclusive NDI/USB output selection, editable source name and native status reporting; clean external-display rendering remains unsupported. M21 adds offline looks, SHA-256-addressed persistent `.cube` assets, LUT restoration after restart and per-field apply results. M22 now starts a TLS camera endpoint in the Rust core, advertises secure discovery metadata, performs PAKE pairing with a separately displayed PIN and fingerprint-bearing QR, streams remote settings/lock/tally/format/output/identify commands to the native camera adapter, and publishes actual state/health/output/format events back to hubs. Rust end-to-end pairing/control is verified; physical Android/iOS discovery and control remain device-lab checks. Reference-image/performance measurements also remain follow-ups.

| ID | Build slice | Depends on | Acceptance / evidence |
| --- | --- | --- | --- |
| M01 | Android camera shell: permissions rationale, foreground camera/microphone service, dedicated camera thread, start/stop and preview texture. | F02, F03 | Android 9+ supported test device starts preview from foreground in under five seconds; stop releases camera resources; permission denial is recoverable; service notification and screen/wake behavior are correct. |
| M02 | iOS camera shell: permission rationale, AVCaptureSession queue, preview texture, interruption handling and foreground operation. | F02, F03 | iOS 16+ test device starts preview in under five seconds, recovers from a supported interruption, releases session cleanly, and keeps the display awake while streaming. |
| M03 | Android capability inventory for lenses, camera2 level, manual ranges, format/fps, zoom and supported outputs. | M01, C02 | Capabilities match Camera2 characteristics on at least three Android tiers; physical/logical lens caveats and missing controls are recorded; results serialize through C02. |
| M04 | iOS capability inventory for lenses, formats/fps, exposure/focus/WB ranges, zoom and supported outputs. | M02, C02 | Capability data matches AVFoundation on older and USB-C iPhones; unavailable controls/formats are not advertised. |
| M05 | Android camera backend, built in sub-slices: auto/manual exposure, EV/lock, ISO and shutter with frame-duration constraints; auto/continuous/manual focus, position, tap-to-focus; auto/preset/locked WB then calibrated Kelvin/tint where supported; zoom/stabilization. | M03, C02 | Each control family is independently reviewed and changes the image, then reports the hardware-applied value. Unsupported/out-of-range values are handled. Kelvin/tint accuracy limits and per-device calibration are recorded; presets/lock remain available where manual Kelvin is not reliable. |
| M06 | iOS camera backend, built in sub-slices: auto/manual exposure, EV/lock and ISO/shutter; auto/continuous/manual focus, position and tap-to-focus; auto/locked WB with Kelvin/tint; zoom/stabilization. | M04, C02 | Each control family is independently reviewed and changes the image, then reports the actual value; transitions do not leak or leave the camera in an invalid mode. |
| M07 | Build the shared Flutter camera monitor and control sheets using Riverpod and Rust state streams: landscape camera mode, texture preview, status bar (format/fps/output/battery/temperature), lens/zoom, exposure, focus/tap-to-focus, WB, locks, capability-aware controls, flicker-free shutter helper, tally border, flat-monitor option and safe Stop action. | M01, M02, M03, M04, M05, M06 | One UI drives both native backends; controls disappear/disable based on reported capabilities; actual state updates arrive from local and remote changes; flicker helper offers 1/50 or 1/100 for 50 Hz and 1/60 or 1/120 for 60 Hz; flat monitoring does not remove the LUT from output; touch targets and stop confirmation are usable on-device. |
| M08 | Add resolution/frame-rate selection and safe lens/format session reconfiguration on both platforms. | M03, M04, M07 | Only device-supported 720p/1080p/4K and 24/25/30/50/60 fps combinations (plus any F00-approved fractional rates) appear; exact constant fps is used; a format change is refused while on program unless explicitly forced; repeated lens/format switching does not crash or leak the camera. |
| M09 | Implement Android .cube parsing, GPU 3D LUT application and intensity/on/off controls. | F04, M01, M07 | Valid 17/33/65 LUTs load; malformed files get useful errors; LUT-on/off and intensity match reference output; no frame copies through Flutter/Rust. |
| M10 | Implement the corresponding iOS .cube/Metal LUT path and intensity/on/off controls. | F04, M02, M07 | Same acceptance as M09, with documented color tolerance and stable frame pacing on the test iPhone. |
| M11 | Add monitor-only zebra, focus peaking, grid and histogram overlays. | M09, M10 | Each aid can be toggled and is visible on the phone monitor only; captured NDI and external-display frames remain clean. |
| M12 | Android audio input at 48 kHz, USB microphone/interface selection, gain and meter; timestamp audio on the video timeline. | M01, C02 | Built-in and available USB inputs can be selected; levels respond; timestamps align to the chosen camera clock; route changes/errors are surfaced. Prefer unprocessed capture where supported and document fallback behavior. |
| M13 | iOS audio input at 48 kHz, USB microphone/interface selection, gain and meter; interruption recovery and common video/audio timestamps. | M02, C02 | Built-in and available external inputs can be selected; levels respond; calls/interruption stop and recover cleanly; one-hour sync check has no growing drift. |
| M14 | Android NDI sender: source naming, full/HX mode supported by F01, timestamps, metadata/control integration and audio. | F01, F05, M09, M12, C02 | Source is visible in NDI Studio Monitor; stream uses requested supported format, carries audio/tally/control metadata as licensed; metadata names/capabilities are confirmed against the shipped SDK and a compatible receiver can change a camera setting; reconnect/stop works; measured performance is added to device matrix. |
| M15 | iOS NDI sender with equivalent source naming, modes, timestamps, metadata/control and audio. | F01, F05, M10, M13, C02 | Same acceptance as M14 on supported iPhones; asynchronous buffer lifetime and interruption behavior are verified. |
| M16 | Android USB-C clean output: display detection, mode selection, clean render, letterboxing and unplug/replug recovery. | F06, M09 | Verified DP Alt Mode device feeds clean 1080p; no-display state is explained; output returns after reconnect; tested device/adapter combinations are recorded. |
| M17 | iOS USB-C clean output scene for supported iPhone 15+ devices, with clean render, mode selection and lifecycle recovery. | F06, M10 | Same acceptance as M16; external scene never mirrors controls/overlays; adapter/transmitter mode behavior is documented. |
| M18 | Android operational health/lifecycle: battery, charging, thermal state, network quality/free storage, warnings, and long-running foreground behavior. | M01, M12, C06 | Health events reach the hub; warn at 20%/10% battery when unplugged; MODERATE reduces preview/overlay work, SEVERE reduces bitrate or frame rate, and CRITICAL gives a prominent warning; a 2-hour powered stream completes without OS killing the camera. |
| M19 | iOS operational health/lifecycle: battery, charging, thermal state, Low Power Mode, network quality/storage where available, interruptions and user guidance. | M02, M13, C06 | Health/warnings reach the hub; warn at 20%/10% when unplugged and about Low Power Mode; foreground/Guided Access guidance is clear; thermal and incoming-call paths recover or stop cleanly; 2-hour test completes on powered hardware. |
| M20 | Camera output control and status UI: select exactly one v1 path, configure NDI name/mode, show USB display status, handle start/stop and explain unsupported output. | M14, M15, M16, M17, M18, M19 | Output transitions are explicit and recoverable; simultaneous NDI+USB is not accidentally enabled in v1; status reflects the native sender/display, not just the requested setting. |
| M21 | Local Looks library: import LUT, save/load camera settings as profiles, apply selected profile and show missing/unsupported fields. | C03, M09, M10, M07 | Profiles work offline; LUT assets resolve by hash; partial apply and capability skips are visible; imported LUT persists after restart. |
| M22 | Connect phone camera role to Rust discovery, secure pairing, remote commands/events and hub handoff on both platforms; show the six-digit pairing PIN and QR code on the phone. | C04, C05, C06, M03–M06, M18, M19 | A paired hub can read capabilities/state and change every supported setting; phone UI reflects actual remote updates; unpair and reconnect work on iOS and Android; QR/manual pairing carries the address and PIN without exposing the PIN in plaintext transport. |

## Wave 3 — Desktop camera operations

**Wave 3 status:** H01–H04 are implemented in the hub UI/controller: discovery plus manual/secure-QR fallback, token-authenticated TLS pairing, resyncing camera state/capabilities, capability-aware controls including format/output, remote event ingestion, live health/output telemetry, warning recovery, remote identify flash and switcher tally attribution. H03 includes editable hub profiles, selectable fields, parallel per-camera application, on-program confirmation, capability/error results, and persistent SHA-256 LUT assets uploaded over the authenticated binary channel and applied by the phone with a completion event. Phone endpoint/client, hash verification and binary transfer are covered by Rust end-to-end and Flutter tests; physical phone verification and Windows/macOS desktop packaging remain device/toolchain checks.

| ID | Build slice | Depends on | Acceptance / evidence |
| --- | --- | --- | --- |
| H01 | Build Windows/macOS Flutter hub shell with discovery, pairing, camera list, manual IP add, identity/model/status and protocol-version messages. | C04, C05, C06, C07, F02 | Fake and real phones appear; pair/unpair and discovery fallback work; incompatible protocol versions name the device and required action. |
| H02 | Add a selected-camera detail panel with capabilities/current state and remote controls for every supported camera setting, format and output. | H01, M22 | A setting changed in the hub is applied by a phone and reflected back with actual value; unsupported controls are unavailable; reconnect resynchronizes. |
| H03 | Add hub profile library, create/edit, choose partial-apply fields, upload missing LUTs, apply to one/group/all cameras and show per-camera result. | C03, H02, M21 | Profile hash, upload, capability skips, busy/error results and partial success are handled; apply-to-all is parallel and confirms before changing an on-program camera. |
| H04 | Add operator dashboard health, battery/thermal/network warnings, output status, identify action, per-camera tally and state-change attribution. | H01, H02, M18, M19 | Health updates and warnings are visible/actionable; identify flashes the selected phone; tally agrees with switcher state once S10 lands; warnings clear on recovery. |

## Wave 4 — Built-in live switcher

Keep the output format fixed for a production. Prove each path with both the fake camera and physical sources before expanding input count.

**Wave 4 status (2 November 2026):** S08's operator hotkeys are editable, collision-checked, persisted, and ignored while text fields have focus. Defaults remain 1–9 program, Shift+1–9 preview, Space CUT, Enter MIX, and B fade-to-black. S01/S02 discover and receive NDI sources through the Standard SDK; the hub manages up to five receiver sessions and displays a Rust-downscaled multiview with explicit `NO SIGNAL` status. S04 provides a rational-rate monotonic program clock (missed ticks are skipped), per-input queues bounded to eight frames and a 48 MiB byte budget, and shared delayed-tick selection with repeat/early/drop/frame-age metadata. Queue timestamps still use local receive-arrival time pending synchronized capture timestamps. HubCamera and NDI inputs now share S06's switcher bus IDs: Direct takes to Program, Preview/Mix select Preview, CUT swaps the previous Program to Preview, and tally changes reach connected phone cameras and NDI tile overlays. S07 models 200–2000 ms Mix, commits buses at completion, aborts on target loss/cancel, and sends tick-synchronized NDI-to-NDI dissolve frames through the CPU reference compositor; the hub shows a local progress bar. Fade-to-black and fade-in now animate the NDI program output over the selected transition duration. S09 sends the selected NDI Program bus at fixed 1080p30 through the stable `Zynko Hub Program` source, with configurable playout delay and CPU fit-scaling for mismatched input geometry. The Switcher tab starts/stops the sender and keeps it alive while navigating between tabs; a live local NDI loopback discovers and receives program frames. Source-to-camera mapping, capture-card input, GPU rendering, external texture/zero-copy delivery, NDI reconnect UX, five real concurrent streams/load, Studio Monitor/OBS/vMix interoperability, restart identity checks and measured output performance remain. Rust workspace tests, Clippy, bridge/hub analysis and Flutter tests pass. The Linux Flutter desktop package could not be built in this environment because CMake and GTK development packages are absent. Mobile licensing is confirmed by the owner; iOS verification remains noted in Wave 2 and is deferred per owner direction.

**S05 telemetry overlay build progress:** NDI multiview tiles now show audio peak, and a mapped NDI-to-phone input displays that camera's battery/thermal status and receives the shared tally. The HubCamera list remains the telemetry source; capture-card telemetry/mapping is still pending.

**S07/S09 loopback evidence (2 November 2026):** With the staged Linux NDI SDK, an in-process test sender was received, selected on the program tick, emitted as the `Zynko Program loopback` NDI source, and received again. The test exercised the two-input dissolve path and confirmed a 50% fade-to-black output was darker than the un-faded frame. Loopback resolution is 64×48 at 30 fps; 1080p30 output is selectable in the hub but still needs receiver interoperability and performance qualification.

**S10 tally/mapping build progress (2 November 2026):** An NDI input can be mapped to a paired phone camera. Program/Preview/Mix changes update the NDI bus snapshot and send the corresponding `camera.tally` to the mapped phone; mappings persist with switcher settings. Capture-card discovery and capture-device-to-camera mapping remain for S03.

**S11 audio build progress (2 November 2026):** The NDI receiver now captures audio, resamples to 48 kHz stereo, buffers it on the same monotonic receive timeline, and exposes per-input audio activity/peak. Input gain, mute, and ±500 ms delay trim feed the program sender; AFV can follow the selected video bus or use a separately selected NDI audio input, NDI-to-NDI Mix crossfades audio with video, and master gain/mute plus source controls persist with switcher state. Independent USB/capture-card audio inputs and extended drift/sync measurements remain. The S11 additions await the consolidated test pass, deferred per owner instruction until build work is complete.

**S12 recovery build progress (2 November 2026):** Program output holds a selected last frame for up to two seconds, then emits opaque black and reports `signalLost`; if one side of a transition is lost, it keeps the remaining live side and raises the loss status. The hub persists Program/Preview IDs, switcher mode, output identity/format, fade state, master/input audio controls, manual endpoint definitions, active NDI source names, and whether output should resume. Startup restores bus state, reopens remembered NDI receivers, and resumes the stable-name output when its selected input is available. This is a local persistence/recovery prototype; restart, disconnect/reconnect, and long-duration failure behavior still need the roadmap verification suite. These S12 additions are awaiting the consolidated test run until the build work is complete, per owner instruction.

**Validation hold:** The recorded Wave 4 test/Clippy pass predates the current S11/S12 and O01 build additions. Per owner instruction, no test or analysis commands are being run until the build work is complete.

| ID | Build slice | Depends on | Acceptance / evidence |
| --- | --- | --- | --- |
| S01 | Ingest and display one NDI source in the desktop hub through a Flutter video texture. | F07, F02, H01 | One camera source is found, decoded and displayed without blocking control/UI; reconnect and source disappearance are represented. |
| S02 | Add NDI input registry and receive up to five concurrent sources, designed for ten; expose source names, formats and online/offline state. | S01, F08 | Five streams run simultaneously in the prototype hardware envelope; adding/removing/renaming a source updates inputs without restarting the hub. |
| S03 | Add Media Foundation/AVFoundation capture-card input and map each capture device to its associated network camera. | S01, H01 | Capture-card image/audio enters the same input model; mapping persists across restart; mapped phone remains remotely controllable/tallied; unmap is possible. |
| S04 | Implement fixed-rate program clock, per-input buffers, timestamp-aware frame selection, repeat/drop behavior and GPU scaling/compositing primitives. | S02, F07 | Mismatched size/rates render at the selected program format; late/early frames are repeated/dropped rather than stalling; input-to-program delay is measured and stable. |
| S05 | Build always-visible multiview for every input with thumbnail video, name, online status, battery/heat/audio meter, tally outline and selected preview/program indication. | S02, S03, S04, H04 | Five-input multiview remains responsive while program runs; labels/status overlay video rather than being burned into it; missing input clearly says NO SIGNAL. |
| S06 | Implement switcher state and program/preview buses: select preview, cut, direct cut, confirmation/block for dead input and next-frame state changes. | S04, S05 | Program and preview are distinct; cuts happen on program frame; direct mode behaves as configured; unsafe cut to dead source is confirmed/blocked; state broadcasts to hub UI. |
| S07 | Add dissolve MIX (0.2–2 seconds, 0.5-second default), configurable duration, transition state and fade-to-black. | S06 | Video transition timing is measured; program/preview/tally state remains correct during and after mix; fade-to-black can fade out/in. |
| S08 | Add default keyboard/numpad controls and remappable hotkeys: 1–9 select input, Shift+1–9 select preview, Space CUT, Enter MIX and B FTB; show current direct/preview mode. | S06, S07 | Controls work without mouse focus hazards; collisions are rejected or explained; selected input/state is visible; mappings persist after restart. |
| S09 | Publish the fixed-format program video as one named NDI source; establish the source identity and output path before adding the full audio mix in S11. | S04, S06, F05 | Hub Program video is visible in NDI Studio Monitor, OBS and vMix at the selected format; cut/mix and hub restart do not change source identity; output latency/drop rate are measured. S11 completes the v1 video-and-audio output requirement. |
| S10 | Make switcher the tally source of truth and send program/preview/mix state to NDI inputs, mapped camera WebSocket clients, hub tiles and controllers. | S06, S07, H04, M14, M15 | Program is red, preview green, both mix sources red during transition; all surfaces converge on switch state; tally continues after reconnect. |
| S11 | Add per-input audio meters/fader/mute, audio-follows-video, persistent master audio source (including a hub USB audio interface), 48 kHz stereo program mix and per-input/master delay controls. | S02, S03, S04, S09, M12, M13 | AFV follows cuts; master remains constant across cuts; phone, capture-card and USB audio-interface sources can be selected; delay can correct lip-sync; level/mute/delay behavior and hour-long drift are tested. |
| S12 | Implement loss and restart behavior: hold last frame for two seconds, alarm/fallback/black policy, dead-input safeguards, restore project/input/program state and stable NDI source identity. | S06, S09, S10 | Each documented failure scenario is exercised; hub restart restores last state; cameras remain available for direct OBS/vMix bypass; no silent cut to a dead input. |

## Wave 5 — Controller, sync and coordinated production

**Wave 5 status (2 November 2026):** O04 is implemented in the hub: each live camera gets ten four-timestamp `time.sync` samples, the lowest-RTT sample becomes the stored offset estimate, and the hub refreshes it every 10 seconds. Offset and RTT are shown in the selected-camera panel. The fake camera and phone camera service answer `time.sync`; formula, best-of-ten, and Rust end-to-end tests passed before the current build-only period. Accuracy/drift still needs LAN and Wi-Fi device measurement. O01 server/authority, O02 subscribed-thumbnail transport, O03 controller-mode foundations, and O07 action arbitration/attribution are in the current build; O05 timestamp propagation and O06 profile behavior are built, with validation deferred; O08 diagnostics are being built.

**O01 controller endpoint build progress:** The Hub exposes a TLS WebSocket endpoint with a `/v1/pair` PAKE flow, a distinct controller token/principal, mDNS advertisement, and state/command APIs. Switch commands are checked against the owner ID, read-only mode and lockout; one pending controller request can be approved/denied in the Hub UI, ownership can be released, and action/audit state is broadcast. The endpoint displays its PIN and secure URI. Its certificate/key are stored in a private per-user file so the TLS fingerprint remains stable across Hub restarts. Authenticated command transport is built, but the mobile-side QR scan, pairing/reconnect threat validation, and device tests remain.

**O02 thumbnail transport build progress:** Paired controllers can opt into 320×180 JPEG multiview updates. The hub samples at 150 ms intervals, caps each JPEG at 15 KiB, and sends tagged binary frames only to subscribed controller tokens; an unpaired or unsubscribed controller receives no thumbnail payload. Bandwidth and frame-rate measurements remain.

**O03 controller UI build progress:** The app now offers Camera or Controller role at first launch and in its mode menu. Controller mode supports secure manual Hub pairing, live state resync, opt-in JPEG thumbnails, responsive input/status tiles, preview/program selection, CUT/MIX/FTB, a local arm lock, haptics, and measured control RTT. Network-loss and real-LAN workflow verification remain deferred with the consolidated test pass.

**O05 timestamp build progress:** The Hub now sends its measured camera-minus-Hub clock offset to paired cameras. Android uses the `SurfaceTexture` capture timestamp and `AudioRecord` monotonic audio timestamps; iOS uses the camera presentation timestamp and `AVAudioTime` host timestamp. Both native NDI senders convert capture time to Hub epoch time and stamp video/audio timecode; the Hub receiver maps received NDI timestamps back to its monotonic program queues, and program NDI output now stamps emitted video/audio. Existing program delay and per-input audio trim can therefore select against capture time instead of receive-arrival time. LAN/device alignment, clock-jump and drift measurement, and audio/video verification remain deferred.

**O06 profile build progress:** Saved profiles now persist per-camera EV and white-balance trims, apply those offsets to profile values within each camera's capability ranges, and retain the existing hash-addressed LUT upload and capability-aware partial-apply behavior. Single-camera and multi-camera profile application now confirm before changing an on-program camera; cancelling no longer falls through to applying to non-program cameras. Results are recorded per camera with skipped fields. Five-camera evidence and persistence/reapply verification remain deferred.

**O07 arbitration build progress:** Hub keyboard actions are now attributed as `keyboard`, controller commands retain their controller actor, and timer-completed MIX/FTB transitions retain the initiating actor. Switcher broadcasts distinguish the event source from the actual last action, and Hub/Controller surfaces display the last actor. A second controller request cannot replace a different pending request. Simultaneous keyboard/controller device checks remain deferred.

**O08 diagnostics build progress:** Controller state now distinguishes camera control-link status, camera output status and reported network quality; NDI input state includes video connection/format/frame count, independent audio connection/format/frame count, and last receiver error. Controller tiles also show Hub-thumbnail age, control RTT and the explicit unavailable capture-card status. Hub NDI tiles show stream format/audio state and expose receiver errors. Device/network impairment and reconnect checks remain deferred.

| ID | Build slice | Depends on | Acceptance / evidence |
| --- | --- | --- | --- |
| O01 | Add controller role and authenticated pairing to the hub, read-only mode, one switching-rights holder, approval/lockout and ownership state. | C05, C06, H01, S06 | Unauthorized clients cannot switch; one controller holds switching rights at a time; hub can lock controllers out; ownership changes are broadcast and audited in UI. |
| O02 | Add on-demand multiview thumbnails from hub to controller as bounded-size/rate JPEG binary messages. | O01, S05 | Subscribed controller receives roughly 320×180 thumbnails at configured 5–8 fps; unsubscribed clients receive none; transfer stays within expected network budget and never delays program. |
| O03 | Build Flutter controller mode, selectable alongside Camera mode at first launch and in settings: portrait/landscape layouts, thumbnails, large preview/program source buttons, CUT/MIX/FTB, arm lock, haptics and connection quality. | O01, O02, S07, S08 | Controller runs a show over LAN; arm prevents accidental switching; action is reflected with next-frame status; loss of Wi-Fi leaves program unchanged and reconnect resynchronizes. |
| O04 | Implement four-timestamp clock sync with hub as time reference, best-of-ten sample, offset/RTT estimate and 10-second refresh. | C01, C06, C07 | Unit tests validate offset/delay math; fake and physical peers report stable offsets; measured LAN accuracy and Wi-Fi variance are logged. |
| O05 | Stamp native camera frames/audio against the synchronized clock, carry timecode through NDI, and add adjustable hub sync delay/input audio trim. | O04, M14, M15, S04, S11 | Recorded multi-camera test aligns frames within the measured target (aim for about one frame); delay trades latency for jitter tolerance; audio stays aligned to its video. |
| O06 | Complete production profile behavior: per-camera trim, hash-based LUT upload, capability-aware partial apply, on-program safety confirmation and result summary across selected cameras. | H03, S10, O05 | Applying to five cameras gives a result for each; unsupported fields are skipped and reported; non-program-first option works; per-camera trim persists and can be reapplied. |
| O07 | Add controller/hub authority and simultaneous-input conflict behavior, including clear last-action attribution for keyboard and controller. | O01, O03, S08 | Concurrent keyboard/controller actions never deadlock; last action wins as specified and every surface shows who made it. |
| O08 | Add end-to-end status/reconnect diagnostics for controller, camera, NDI and capture-card inputs; expose control/video/network quality separately. | H04, O03, S02, S03, S10 | Disconnects identify the affected link, reconnect without losing program state, and diagnostics distinguish video loss from control loss. |

## Wave 6 — Verification, operating readiness and release

**Wave 6 build progress (2 November 2026):** The operator setup/troubleshooting guide in [`docs/operator-setup.md`](docs/operator-setup.md) now covers Hub/Controller pairing, switching rights, profile trims, NDI diagnostics and the Hub-failure bypass. [`docs/release-readiness.md`](docs/release-readiness.md) inventories package metadata, permissions, NDI notices and owner/account inputs still needed for R04. Field rehearsal, verified device/router matrix, endurance measurements, signed distribution artifacts and beta release remain.

| ID | Build slice | Depends on | Acceptance / evidence |
| --- | --- | --- | --- |
| R01 | Performance and endurance qualification for phone outputs and five-input hub; profile CPU/GPU, memory, bandwidth, dropped frames, heat and battery. | M14–M20, S02–S12, O05 | Four-hour powered camera streams and four-hour, five-input hub soak complete with flat memory, no growing dropped-frame rate and no thermal shutdown; limits and any 10-input ceiling are published. |
| R02 | Complete device lab, network impairment and failure suite: permissions, wrong PIN, lens/format/output changes, Wi-Fi loss, call/interruption, low battery, thermal, hub/controller restart and two-operator switching. | C07, M01–M22, H01–H04, S01–S12, O01–O08 | Part 13 core test cases pass or have tracked release-blocking exceptions; device matrix has verdicts and tested adapter/router details; glass-to-glass and control latency measurements are published internally. |
| R03 | Write operator setup and troubleshooting guide from Part 12: dedicated Wi-Fi 6/5 GHz router, clean 80 MHz channel, client isolation off, mDNS/multicast enabled, hub wired, camera bandwidth planning, line-of-sight placement, Ethernet/power hubs, setup-day check, cooling/power, discovery fallback, OBS/vMix bypass and tested-device list. | F08, R02 | A volunteer can set up a supported two-camera system using only the guide; discovery fallback, 10-minute pre-show test and hub-failure bypass are exercised in a field rehearsal. |
| R04 | Complete licensing/compliance/distribution: NDI attribution and notices, third-party notices, privacy forms, permission text, app-store declarations, signed Windows installer, signed/notarized macOS app, update policy and mobile beta/release tracks. | F00, F01, R02 | Release artifacts install on clean supported machines/devices; current store requirements, developer accounts and NDI terms are checked; no update installs during a show; privacy statements match actual behavior; third-party licenses are compatible with distribution. |
| R05 | Run beta at a real service/event, fix show-stopping issues, validate protocol compatibility (current and previous version), rollback and publish v1 release notes/support policy. | R01, R02, R03, R04 | A complete production runs with the intended number of cameras and controller; incompatible peers receive a clear update message; incident/fallback procedure is proven; release gate is signed off and rollback is available. |

## Requirement coverage map

This map makes it possible to check that every functional requirement in Part 3 has an implementation slice and a verification owner.

| Requirement | Planned slices |
| --- | --- |
| Camera FR-1 lenses | M03, M04, M07, M08 |
| Camera FR-2 manual controls and locks | C02, M03–M07, M22, H02 |
| Camera FR-3 resolution/frame rate | M03, M04, M08, M22 |
| Camera FR-4 LUT load/intensity/on/off | C03, M09, M10, M20, M21, H03 |
| Camera FR-5 monitoring aids | M11 |
| Camera FR-6 NDI full/HX, source name, tally and remote metadata | F01, F05, M14, M15, M20, S10 |
| Camera FR-7 USB-C clean video | F06, M16, M17, M20 |
| Camera FR-8 audio inputs/gain/meter/NDI | M12, M13, M14, M15, S11 |
| Camera FR-9 discovery and secure pairing | C04, C05, C06, H01, M22 |
| Camera FR-10 remote setting changes | C02, C06, M22, H02 |
| Camera FR-11 profiles | C03, M21, H03, O06 |
| Camera FR-12 clock/timecode/tally/identify | H04, S10, O04, O05 |
| Camera FR-13 health telemetry | M18, M19, H04, O08 |
| Camera FR-14 long-running operation and warnings | M01, M02, M18, M19, R01, R02 |
| Hub FR-D1 camera inventory | H01 |
| Hub FR-D2 previews | S01, S05 |
| Hub FR-D3 individual/group remote settings | H02, H03 |
| Hub FR-D4 create/push profiles | H03, O06 |
| Hub FR-D5 tally and health | H04, S10 |
| Hub FR-D6 warnings | H04, O08 |
| Switcher FR-S1 multiview/status/audio/tally/program/preview | S05, S10, S11 |
| Switcher FR-S2 NDI/capture-card inputs, 5 minimum/10 design | F07, S02, S03, R01 |
| Switcher FR-S3 program/preview, CUT/MIX/direct mode | S06, S07 |
| Switcher FR-S4 fixed-format NDI program output | S09 |
| Switcher FR-S5 keyboard/remappable hotkeys | S08 |
| Switcher FR-S6 authenticated phone controller/thumbnails/switch rights | O01–O03 |
| Switcher FR-S7 tally source of truth | S10 |
| Switcher FR-S8 AFV/master audio/per-input delay | S11 |
| Switcher FR-S9 dead input, hold/fallback/restart recovery | S06, S12, O08 |
| Switcher FR-S10 virtual camera/second display (v1.x) | Deferred backlog |
| NFR: <100 ms control, <150 ms wired NDI latency, startup <5 s | F03, F05, C06, M01, M02, S09, R01, R02 |
| NFR: 4-hour endurance, 5-camera v1 / 10-camera design | F07, F08, S02, R01 |
| NFR: LAN-only privacy, stability and reconnect | C04–C06, M18, M19, S12, O08, R02, R04 |

## Explicit v1.x backlog

Do not pull these into v1 without a product decision and an updated acceptance plan:

- Simultaneous NDI and USB-C output from one phone.
- Direct RTMP or SRT phone streaming, and on-device recording.
- Switcher picture-in-picture, titles/graphics, keying, replay and recording.
- Virtual camera and full-screen program on a second desktop display.
- Gray-card/reference-based automatic camera matching (v1 uses manual per-camera trim).
- OBS/vMix API bridge if not selected for v1; otherwise it is explicitly a v1 deliverable from F00.

## Open decisions to close before commitment

The open questions in Part 15.3 are represented by F00. Keep those decisions visible in the project backlog, and update the scope and slices if any answer changes: product/brand and commercial model, supported phone list, frame rates/regions, languages, external switcher bridge, and direct RTMP/SRT. F01 also gates all NDI-dependent production work; F07 gates commitment to the built-in switcher hardware target.
