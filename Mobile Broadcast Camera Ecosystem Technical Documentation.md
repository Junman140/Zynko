# Cross-Platform Mobile Broadcast Camera Ecosystem

*Technical documentation · Version 0.1 (draft) · 27 October 2026 · Status: Proposed*

This document explains how to build a professional camera app for iOS and Android, plus a desktop control hub, that turns phones into broadcast cameras for church services, events and small productions. It starts from the basics and ends with a build plan. Desktop color grading is out of scope.

**Build planning:** [Build Roadmap](Build%20Roadmap.md) turns the requirements below into dependency-ordered, demonstrable slices, with acceptance checks and a requirement coverage map. Use it as the execution backlog; this document remains the product and technical reference.

## How to read this document

- **Product owners:** Parts 1 and 15.
- **Mobile engineers:** Parts 2 to 5, 7 and 8.
- **Rust core and desktop engineers:** Parts 4, 6, 9, 10 and 11.
- **Operators and QA:** Parts 12 to 14.

## Part 1: Product overview

### 1.1 What we are building

Three deliverables that work together:

1. **Camera app (iOS and Android).** Manual camera controls (exposure, ISO, shutter, white balance, focus, zoom), resolution and frame-rate selection, on-device LUTs (color looks), and two ways to send video out.
2. **Control hub (desktop, Windows and macOS).** Finds every camera app on the network, shows previews, changes settings remotely, pushes saved looks (profiles) to all phones, shows tally and device health, and works as the live switcher: it merges all cameras into one program output that OBS or vMix imports as a single source.
3. **Shared core library (Rust).** Discovery, pairing, the control protocol, clock sync and profile logic. Written once, used by the camera apps and the hub.

### 1.2 Who it is for

| User | Typical setup | What they need most |
| --- | --- | --- |
| Church and event streamers | 2 to 5 phones on tripods, a volunteer operator, OBS or vMix | Setup in minutes, cameras that match, no surprises mid-service |
| Small production crews | 3 to 8 cameras, wireless transmitters, a switcher | Clean HDMI output, remote control, tally, sync |
| Solo creators | 1 phone, a laptop | Pro manual controls, simple wireless link to OBS |

### 1.3 Scope

**In scope (v1):** both platforms, manual controls, on-device LUTs, NDI output, USB-C clean video output, discovery, remote control, camera profiles, multi-camera sync (timecode, tally), health telemetry, and a built-in switcher on the hub (multiview, cut and mix, keyboard control, phone controller).

**Out of scope:** desktop color grading (OBS and vMix already apply LUTs), cloud services.

**Deferred (candidates for v1.x):** direct RTMP or SRT streaming from the phone, on-device recording, running NDI and USB-C output at the same time, and switcher extras (picture-in-picture, titles and graphics, keying, replay, recording).

### 1.4 The two output paths

These are two separate jobs, not two versions of the same one.

|  | Path A: NDI | Path B: USB-C to HDMI to transmitter |
| --- | --- | --- |
| Use it when | You want to go wireless (Wi-Fi) or wired over Ethernet to a computer | A wireless transmitter (Hollyland, Teradek or similar) or a capture card does the transmitting |
| What the phone does | Captures, applies the look, encodes, sends over the network | Captures, applies the look, draws a clean picture on an external display |
| Who encodes | The phone | The transmitter or capture card |
| Phone load | High (encoding plus network) | Lower (no encoder, no network) |
| Receiver | OBS, vMix, NDI Tools, the hub's switcher | HDMI input on a switcher, or a capture card or transmitter receiver (the hub's switcher can ingest a capture card) |
| Main risk | Network quality, heat | Phone and adapter must support video out |

## Part 2: The concepts, from the basics

### 2.1 The journey of one video frame

1. **Sensor.** The camera chip measures light and produces raw data.
2. **ISP (image signal processor).** Chip hardware that turns raw data into a usable picture and applies auto exposure, auto white balance and autofocus unless we override them.
3. **Frame buffer.** The picture arrives in our app as a block of memory, usually in YUV format (brightness plus color difference, which is how video is stored), not RGB.
4. **GPU processing.** Our app applies the LUT and draws overlays such as zebra or focus peaking on the monitor image only (never on the output).
5. **Output.** Either the frame is **encoded** (compressed) and sent over the network (NDI), or it is drawn to an **external display** surface (USB-C video).

Terms: **resolution** is pixel count (1920x1080 is 1080p). **Frame rate** is frames per second (fps). **Bitrate** is data per second after compression. **Latency** is the delay from light hitting the sensor to the picture appearing at the receiver. **Codec** is the compression method.

### 2.2 NDI (Network Device Interface)

NDI is a standard for sending video, audio and metadata over an ordinary IP network. Software like OBS (with the DistroAV plugin), vMix and NDI Tools can see NDI sources automatically.

- **Full NDI** uses a light compression that keeps quality high and latency low, at roughly 100 to 150 Mbps per 1080p stream. That suits wired gigabit Ethernet and is heavy for Wi-Fi.
- **NDI HX** uses H.264 or H.265, roughly 8 to 20 Mbps per stream, so it is the practical choice for Wi-Fi, with slightly higher latency.
- NDI also carries **metadata** (used for tally and PTZ-style remote control) and discovery.

### 2.3 USB-C video output

A USB-C port is only a connector. Which signals it carries depends on the hardware behind it. To send video it must support **DisplayPort Alternate Mode (DP Alt Mode)**, where the port carries a DisplayPort signal. A cheap USB-C to HDMI adapter then converts DisplayPort to HDMI. The phone sees the adapter as a second screen. Our app draws the clean picture onto that second screen. HDMI cables then feed a transmitter or capture card.

### 2.4 Discovery (mDNS)

mDNS (multicast DNS, also called Bonjour or Zeroconf) lets devices announce themselves on a local network without a server. Each camera announces a service such as the camera name, address and port. The hub listens and builds a device list.

### 2.5 WebSocket

A WebSocket is a long-lived two-way connection between two programs. We use it for custom control messages ('set ISO to 400', 'apply this profile') and for live events from the phone (battery, temperature, state changes).

### 2.6 LUT (look-up table)

A LUT is a table that maps each input color to an output color. Applying one gives a color look or converts a flat log image to a normal one. A 3D LUT usually ships as a .cube file with a grid size such as 17, 33 or 65 points per axis. On a GPU, we upload it as a 3D texture and look up every pixel in a shader. It costs almost nothing in processing.

### 2.7 Tally

Tally is the red light that tells talent and operators which camera is live (**program**) and which is next (**preview**). The switcher knows this, and with NDI it tells the camera, so the phone can show a red or green border and the hub can show it on each tile.

### 2.8 Timecode, clock sync and genlock

**Timecode** is a running time label on each frame. **Genlock** forces every camera to capture at the exact same instant, which needs special hardware and is not possible on phones. Instead we **synchronise clocks** between phones and the hub (Part 11) so frames can be aligned within about a frame or better, and receivers buffer to line them up.

### 2.9 Camera APIs

- **Android: Camera2** (the low-level camera API in android.hardware.camera2). It exposes manual sensor, lens and white balance controls, but **which controls exist differs per phone**, so we always read the device's capabilities first.
- **iOS: AVFoundation** (AVCaptureSession and AVCaptureDevice). It exposes custom exposure, locked focus and locked white balance gains on all supported iPhones, with small differences by model.

## Part 3: Requirements

### 3.1 Functional requirements: camera app

| ID | Requirement |
| --- | --- |
| FR-1 | List every available lens (wide, ultra-wide, telephoto, front) and let the user choose one |
| FR-2 | Manual controls: ISO, shutter speed, exposure compensation, white balance (Kelvin and tint), focus (auto, manual, locked), zoom, and locks for exposure, focus and white balance |
| FR-3 | Formats: 720p, 1080p and 4K where supported, at 24, 25, 30, 50 and 60 fps, filtered by what the device really supports |
| FR-4 | On-device LUT: load .cube files (17, 33, 65), adjustable intensity, on and off |
| FR-5 | Monitoring aids: zebra, focus peaking, grid, histogram (shown on the phone screen only) |
| FR-6 | NDI output with a custom source name, full and HX modes, tally input, and PTZ-style remote control metadata |
| FR-7 | USB-C clean output: detect an external display, output 1080p without any UI, handle plug and unplug |
| FR-8 | Audio: built-in, wired or USB microphone, gain, level meter, sent with NDI |
| FR-9 | Discovery and secure pairing with the hub |
| FR-10 | Accept remote changes to every manual setting |
| FR-11 | Save, load and receive camera profiles |
| FR-12 | Multi-camera sync: clock sync, timecode stamping, tally display, an identify action (flash the screen) |
| FR-13 | Report battery, temperature, thermal state, storage and network quality |
| FR-14 | Stay alive for hours: screen kept on, foreground service on Android, low-battery and overheating warnings |

### 3.2 Functional requirements: control hub and switcher

| ID | Requirement |
| --- | --- |
| FR-D1 | Show all cameras found on the network with name, model, status and battery |
| FR-D2 | Show a preview per camera (low-resolution proxy, or the NDI source) |
| FR-D3 | Change any camera setting remotely, one camera or a group |
| FR-D4 | Create profiles and push them to all cameras in one action |
| FR-D5 | Show tally and health per camera |
| FR-D6 | Warn about overheating, low battery or weak network |
| FR-S1 | Multiview: an always-visible grid of every input with name, tally color, audio meter and status; program and preview are highlighted |
| FR-S2 | Inputs: NDI sources (Path A) and capture cards (Path B); at least 5 inputs in v1, designed for 10 |
| FR-S3 | Program and preview buses with CUT and MIX (dissolve, 0.2 to 2 s), plus a direct-cut mode where one key goes straight to program |
| FR-S4 | Program output: one NDI source (video and audio) at a fixed resolution and frame rate, so OBS or vMix imports a single feed |
| FR-S5 | Keyboard control with default and customizable hotkeys |
| FR-S6 | Phone or tablet controller on the same network: drives preview, program, CUT and MIX, with a live thumbnail view of all inputs; paired and authenticated; one controller holds switching rights at a time |
| FR-S7 | Tally: the switcher is the source of truth and tells every camera and controller which input is on program and preview |
| FR-S8 | Audio: audio follows video by default, or one master audio source (a phone mic or USB audio interface) stays constant across cuts; per-input delay for lip-sync |
| FR-S9 | Failure handling: hold the last frame when an input drops, show a clear warning, block or confirm a cut to a dead input, restore state after a restart |
| FR-S10 | Extra outputs (v1.x): virtual camera, and full-screen program on a second display |

### 3.3 Non-functional requirements (targets, to be validated in the prototype)

| Area | Target |
| --- | --- |
| Control latency | Under 100 ms round trip on the same LAN |
| Video latency, NDI wired | Under about 150 ms glass to glass |
| Endurance | 4 hours continuous with external power |
| Scale | 5 cameras per hub in v1, designed for 10 |
| Startup | Camera live in under 5 seconds from app launch |
| Privacy | LAN only, no cloud, no account required |
| Stability | No crash on lens switch, plug or unplug, or network loss; auto reconnect |

### 3.4 Device requirements

|  | iOS | Android |
| --- | --- | --- |
| OS | iOS 16 or later | Android 9 (API 28) or later |
| Hardware | iPhone XR or newer recommended | Camera2 hardware level FULL recommended; LIMITED works with fewer manual controls; MANUAL\_SENSOR capability needed for ISO and shutter |
| RAM | n/a | 4 GB or more recommended |
| USB-C output | iPhone 15 and later | Phones whose USB-C port supports DisplayPort Alt Mode |
| Wired network | USB-C Ethernet adapter (iPhone 15+) | USB-C Ethernet adapter, if the phone supports USB host mode |

### 3.5 Development environment

- **A Mac with Xcode** is required for iOS builds. There is no way around this.
- **Android Studio**, Android SDK and NDK.
- **Rust** (stable) with these targets: aarch64-linux-android, aarch64-apple-ios, aarch64-apple-ios-sim, aarch64-apple-darwin, x86\_64-pc-windows-msvc. Tools: cargo-ndk, UniFFI, flutter\_rust\_bridge.
- **Flutter SDK** (stable), with desktop support enabled for Windows and macOS.
- **NDI SDK 6.3.2.0**, with Android and iOS libraries staged locally under `app/third_party/ndi` (ignored by Git; see [`app/NDI_SDK_SETUP.md`](app/NDI_SDK_SETUP.md)).
- **OBS Studio** with the DistroAV plugin, **vMix** (Windows only), and **NDI Tools** for testing.

### 3.6 Test hardware kit

- At least 2 iPhones (one older, one iPhone 15 or newer) and 3 to 4 Android phones: one flagship, one mid-range, one low-end, one with confirmed DP Alt Mode.
- USB-C to HDMI adapters (at least two brands), a USB-C hub with HDMI, Ethernet and power pass-through, and a USB-C to Ethernet adapter.
- One wireless HDMI transmitter and receiver, one HDMI capture card.
- A Wi-Fi 6 router (not a mesh system) and a gigabit switch, tripods, phone cooling clips.

### 3.7 Accounts and licenses

- Apple Developer Program (US$99 per year) and Google Play Console (one-time US$25).
- NDI SDK license: the owner confirms the existing commercial agreement covers Android and iOS. Keep the signed terms with release records, preserve SDK notices, and complete end-user license/codec review before shipping (see ADR-006 and R04).

## Part 4: System architecture

### 4.1 Overview

```
                 +-----------------------------------+
                 |  CONTROL HUB (Flutter desktop)    |
                 |  device list, controls, profiles  |
                 |  Rust core (discovery, protocol)  |
                 +-----------+-----------+-----------+
                             |  mDNS + WebSocket (control)
          +------------------+------------------+
          |                  |                  |
   +------+-------+  +-------+------+   +-------+------+
   | Phone A      |  | Phone B      |   | Phone C      |
   | iOS or       |  | Android      |   | ...          |
   | Android      |  |              |   |              |
   +--+-------+---+  +--+-------+---+   +--------------+
      |       |         |       |
   NDI (A)  USB-C (B) NDI (A)  USB-C (B)
      |       |         |       |
   OBS/vMix  HDMI -> transmitter -> receiver -> switcher
```

Control traffic (settings, tally, health) always goes over the network between the hub and each phone. Video goes by Path A or Path B. The hub also receives that video, switches between cameras and sends one program output downstream (Part 10).

### 4.2 Inside a camera app

```
  Flutter UI (screens, preview texture, settings panels)
        |  Dart <-> Rust (flutter_rust_bridge)   Dart <-> native (Pigeon)
  +-----+-------------------------------------------------+
  | Rust core: control server, discovery, pairing, clock,   |
  | profiles, state model                                   |
  +-----+-------------------------------+-------------------+
        | UniFFI                        | UniFFI
  Native platform layer (Kotlin / Swift)
   - camera capture and manual controls
   - GPU pipeline (LUT, overlays)
   - encoder and NDI sender
   - external display output
   - audio capture, thermal and battery
```

### 4.3 Who owns what

| Layer | Language | Owns | Why |
| --- | --- | --- | --- |
| Camera and GPU | Kotlin (Camera2, OpenGL ES) and Swift (AVFoundation, Metal) | Capture, manual controls, LUT, encode, external display | These APIs are platform-specific and performance-critical |
| Core | Rust | Protocol, discovery, pairing, state, clock sync, profile format | One implementation for both phones and the desktop, so the protocol cannot drift |
| UI | Flutter (Dart) | Screens, settings, device list | One UI codebase for four targets (iOS, Android, Windows, macOS) |

### 4.4 Rules that keep the design healthy

1. **Video frames never pass through Flutter or Rust.** Frames stay in native memory and on the GPU. Flutter only displays a preview texture. Copying frames across language boundaries would waste CPU and add delay.
2. **The capability model comes first.** On startup, the native layer reports exactly what the phone can do (lenses, ranges for ISO and shutter, supported formats, DP output). The UI shows only what exists.
3. **The state model lives in Rust.** Every setting is a field in one state object. The UI, remote hub and profiles all read and write that same object.
4. **Output must never be affected by UI.** Overlays and zebra are drawn on the phone screen only. USB-C and NDI always carry the clean image.

## Part 5: Architecture decisions

### ADR-001: Native capture, Rust core, Flutter UI

**Status:** Proposed · **Date:** 27 October 2026 · **Deciders:** Lead developer, product owner

**Context.** We need full manual camera control, GPU video processing, NDI and external display output on two phones, plus desktop apps, with a small team.

**Decision.** Native capture and output (Kotlin with Camera2, Swift with AVFoundation), a shared Rust core, and a Flutter UI shell.

| Option | Complexity | Camera quality and control | Code reuse | Team familiarity |
| --- | --- | --- | --- | --- |
| A. Fully native twice (Kotlin and Swift) plus desktop app | High (3 UIs) | Best | Low | Medium |
| B. Flutter with the camera plugin only | Low | Poor: no manual controls, no NDI, no external display | High | High |
| C. Native capture plus Rust core plus Flutter UI (chosen) | Medium to high | Best | High for protocol and UI | High for Flutter and Rust |

**Trade-offs.** C keeps professional camera control while sharing the protocol and UI. The cost is three languages and two bridges (UniFFI, flutter\_rust\_bridge), which need a disciplined build setup.

**Consequences.** Easier: one protocol, one UI, desktop hub reuses code. Harder: build tooling, debugging across layers. Revisit: if the bridge overhead hurts, move the hub's networking to Dart.

**Actions.**

- [ ] Create a monorepo with /core (Rust), /android, /ios, /app (Flutter), /desktop.
- [ ] Prove the toolchain with a 'hello' call from Flutter to Rust to Kotlin and Swift.

### ADR-002: Two independent output paths

**Status:** Proposed.

**Decision.** Build NDI (Path A) and USB-C clean output (Path B) as separate output modules that both consume the same processed frame. In v1 the user picks one at a time. Running both together is deferred until thermal tests pass.

**Why.** Each path serves a different job (Part 1.4). Sharing the processed frame means a LUT or setting change affects both identically.

**Consequences.** Easier: clear mental model for users. Harder: the frame pipeline must fan out cleanly later. Revisit after the dual-output prototype.

### ADR-003: USB-C video output on both platforms

**Status:** Proposed.

**Context.** USB-C video output is a required feature on both platforms.

**Decision.** Implement it on both and treat it as first-class.

- **iOS:** all iPhone 15 and later models have USB-C with DisplayPort output. Apple controls the hardware, so behavior is uniform. The app opens a scene on the external display and renders the clean image into it.
- **Android:** the OS supports secondary displays on all devices (DisplayManager and Presentation or a secondary-display activity). Whether a given phone can drive one over USB-C depends on whether the manufacturer wired the port for DP Alt Mode. Many flagships do (for example Samsung Galaxy S series and Pixel 8 and later). Many mid-range and older phones do not. Verify each model.

The app code is the same wherever the hardware allows it. The difference between platforms is hardware availability, not software capability.

**Consequences.** We must (1) detect an external display at runtime and show a clear message when none is present, (2) publish a tested-device list, and (3) test with several adapters and transmitters, because EDID handling differs.

**Actions.**

- [ ] Build the display detection and clean-output module first (Part 7, step 9; Part 8, step 9).
- [ ] Fill in the device matrix (Part 13).

### ADR-004: Control protocol is custom WebSocket plus NDI metadata

**Status:** Proposed.

**Decision.** Two control channels:

1. **NDI metadata (PTZ-style):** so vMix, OBS and other NDI receivers can control zoom, focus, white balance and exposure natively, and send tally.
2. **Custom WebSocket protocol over mDNS discovery:** for everything NDI cannot express (profiles, LUTs, formats, health, pairing) and for Path B cameras that have no NDI link.

| Option | Reach | Features | Effort |
| --- | --- | --- | --- |
| NDI metadata only | Works in every NDI tool | Limited; no use on Path B | Low |
| Custom WebSocket only | Only our hub | Complete | Medium |
| Both (chosen) | Both worlds | Complete | Medium to high |

**Consequences.** Both channels must write to the same state model so they never disagree. Details in Part 6.

### ADR-005: LUTs are applied on the phone GPU

**Status:** Proposed.

**Decision.** The camera applies the LUT in a GPU shader before both outputs. The desktop does not grade. This keeps every phone matching in OBS and vMix and keeps desktop load low.

**Consequences.** LUT files must be pushed to phones (profiles carry them). The phone's monitor view and the output both show the look, with an option to monitor flat.

### ADR-006: NDI mode (full vs HX) and licensing

**Status:** Standard NDI SDK v6.3.2.0 / High Bandwidth-only selected for v1. The product owner confirms the existing commercial license covers both Android and iOS. Android sender code is integrated; the iOS sender path is integrated but still needs a macOS build and physical-device verification. HX is deferred.

**Context.** Full NDI needs roughly 100 to 150 Mbps per stream and software encoding on the phone. HX needs less than 20 Mbps and can use the phone's hardware encoder, but the way to send HX from an app is tied to the NDI SDK edition and license terms.

**Research update (31 October–1 November 2026).** The official sources conflict on Standard SDK commercial use: the licensing page calls it royalty-free subject to terms and lists commercial software integration, while the SDK comparison FAQ says Standard is for non-commercial purposes. The downloaded Standard SDK agreement excludes Android/iOS products under its general terms unless covered by a commercial license. The owner confirms an existing commercial agreement covers both mobile targets. Official Android and Apple packages are staged locally as SDK 6.3.2.0; their bundled agreement repeats the mobile exclusion, so the commercial agreement is the basis for mobile use. Standard lists High Bandwidth sending but not HX. The app now provides the required NDI website link and Vizrt NDI AB trademark attribution, and includes the SDK's third-party notices in the Android and iOS bundles. Release EULA/codec obligations remain in R04. Sources: [Standard SDK licensing](https://docs.ndi.video/all/developing-with-ndi/sdk/licensing), [Standard SDK license agreement](https://downloads.ndi.tv/SDK/NDI_SDK/NDI%20License%20Agreement.pdf), [SDK comparison FAQ](https://docs.ndi.video/all/faq/sdk/what-are-the-differences-between-the-ndi-sdk-and-the-ndi-advanced-sdk), [SDK feature overview](https://ndi.video/for-developers/ndi-sdk/), [Advanced SDK licensing](https://docs.ndi.video/all/developing-with-ndi/advanced-sdk/licensing), and [platform considerations](https://docs.ndi.video/all/developing-with-ndi/sdk/platform-considerations).

**Decision.** Use the Standard SDK for Full/High Bandwidth NDI on Android and iOS under the owner's existing commercial license, which the owner confirms covers both mobile platforms. HX remains out of v1 scope. Bundled NDI runtimes and third-party notices stay out of source control and are staged locally as described in [`app/NDI_SDK_SETUP.md`](app/NDI_SDK_SETUP.md). The app provides the `https://ndi.video/` link and “NDI® is a registered trademark of Vizrt NDI AB” attribution beside the output controls. Complete end-user license and any codec-specific review before release. Full-bandwidth NDI is not assumed reliable over venue Wi-Fi; revisit the Wi-Fi path after measurements.

**Current action.** The owner confirmed that its commercial license covers Android and iOS. Official Android and Apple SDK 6.3.2.0 packages have been downloaded from owner-provided links and staged locally. Android sender integration builds; the iOS sender is wired but awaits macOS/Xcode compilation and device testing. Preserve the documented EULA/FAQ discrepancy in release compliance. If HX is later required, revisit Advanced licensing.

**Actions.**

- [x] Product owner confirms the existing commercial license covers Android and iOS; Standard SDK 6.3.2.0 packages are staged locally, and the NDI link/trademark notice is present in the app UI.
- [ ] Run the Android and iOS Standard SDK High Bandwidth sample senders; measure heat, CPU and bitrate.
- [ ] Measure CPU, heat and bitrate of full NDI at 1080p30 and 1080p60 on three phones.

### ADR-007: The control hub is also the live switcher

**Status:** Proposed · **Date:** 28 October 2026 · **Deciders:** Lead developer, product owner

**Context.** Operators should import one program feed into OBS or vMix, not every camera. Switching should happen in our hub (keyboard) or from a phone controller run by one person, with a multiview of all inputs always on screen.

**Decision.** Build a real-time switcher into the hub. It ingests every camera (NDI or capture card), shows a multiview, and outputs one program NDI source. A phone controller drives it over the same WebSocket protocol. Version 1 covers cut and mix only.

| Option | Complexity | Delivers the one-feed goal | Dependency |
| --- | --- | --- | --- |
| A. OBS or vMix stays the only switcher | Low | No | OBS or vMix |
| B. Hub has its own switcher (chosen) | High: a real-time multi-input video engine | Yes | NDI runtime only |
| C. Hub remote-controls OBS or vMix through their APIs | Medium | Partly: OBS or vMix must still run and own the program | obs-websocket, vMix API |

**Trade-offs.** B is the largest engineering block in the project: frame sync across inputs, GPU compositing, audio handling. It also makes the hub PC a single point of failure for the show. C is cheaper and lets users keep titles and graphics in OBS or vMix. It can be added later as a bridge that reuses the same controller screens.

**Consequences.** Easier: one program feed, one tally source of truth, simple setup for volunteers. Harder: hub PC requirements, failure handling, audio sync, load testing. Revisit: if five full-quality NDI inputs are too heavy for a mid-range laptop, use HX inputs or fall back to option C.

**Actions.**

- [ ] Prototype: receive 5 NDI streams, draw a multiview and one program output at 1080p30 on a mid-range laptop, and record CPU, GPU and network load.
- [ ] Set the hub PC minimum specification from those measurements.
- [ ] Decide on an OBS and vMix bridge (option C) after v1 ships.

## Part 6: Control protocol

Three kinds of device talk to each other: **cameras** (phones), the **hub** (desktop, also the switcher) and **controllers** (a phone or tablet in controller mode). All three use the same Rust core, so they speak the same protocol.

### 6.1 Discovery with mDNS

Each device announces itself on the local network. Nothing has to be typed in.

| Service name | Announced by | TXT records (small key-value details) |
| --- | --- | --- |
| `_bcam._tcp.local.` | Every camera | id (UUID made at first launch), name, platform (ios or android), model, proto (protocol version, 1), caps (for example ndi,ndihx,usbout,lut), ndi (the NDI source name), paired (0 or 1) |
| `_bhub._tcp.local.` | The hub | id, name, proto |

The port is chosen at runtime and announced in the SRV record, so nothing is hard-coded.

**Setup each platform needs:**

- **iOS:** add NSLocalNetworkUsageDescription to Info.plist, and list `_bcam._tcp`, `_bhub._tcp` and `_ndi._tcp` under NSBonjourServices. iOS asks the user for Local Network permission on first use. Without these entries discovery fails silently.
- **Android:** declare INTERNET, ACCESS\_WIFI\_STATE, CHANGE\_WIFI\_MULTICAST\_STATE and, on Android 13 and later, NEARBY\_WIFI\_DEVICES. Hold a WifiManager MulticastLock while discovering, because many phones drop multicast packets to save battery.
- **Windows and macOS hub:** allow the app through the firewall (mDNS uses UDP port 5353) and accept the macOS Local Network prompt.

**Fallback.** Guest Wi-Fi and some routers block device-to-device traffic (client isolation, or multicast filtering). Always offer two manual options: add a device by IP address, and scan a QR code shown on the phone that holds its address and pairing code.

### 6.2 Pairing and security

A church or venue network has many devices. Only the operator's hub and controller may control the cameras.

1. The camera shows a 6-digit PIN (and a QR code with the same PIN and its address).
2. The hub or controller connects and enters the PIN. The PIN is never sent as plain text: both sides run a password-authenticated key exchange (SPAKE2) and arrive at a shared secret.
3. Using that secret, the camera hands over a long random device token and its self-signed TLS certificate fingerprint.
4. The hub stores the token in the operating system's secure storage (Keychain on iOS and macOS, Keystore on Android, Credential Manager on Windows).
5. From then on, connections use `wss://` (encrypted WebSocket) with the certificate pinned to that fingerprint, and the token proves who is connecting.
6. After 5 wrong PIN attempts the camera locks pairing for 60 seconds. Either side can unpair, which deletes the token.

The pre-authentication exchange runs on a separate WebSocket endpoint at `/v1/pair`, using the normal versioned message envelope (`pairing.hello` followed by `pairing.share`). The authenticated control endpoint remains `/v1`; pairing credentials are only returned inside the PAKE-encrypted finish message.

### 6.3 Transport and message format

A WebSocket at path `/v1`. Text frames carry JSON. Binary frames are used only for thumbnails sent to controllers (Part 10) and LUT uploads.

Every message has the same envelope:

```json
{
  "v": 1,
  "id": "c1f2",
  "type": "cmd",
  "name": "camera.set",
  "ts": 1761640000123,
  "payload": { "iso": 400, "shutter_us": 8333, "wb_kelvin": 5600 }
}
```

| Field | Meaning |
| --- | --- |
| v | Protocol version. A device that does not know it replies with an unsupported\_version error |
| id | Chosen by the sender; the reply repeats it |
| type | cmd (request), res (reply), evt (unrequested event), ping or pong |
| name | What it is, such as camera.set |
| ts | Sender time in milliseconds (used by clock sync, Part 11) |
| payload | The details |

A reply either succeeds or carries an error with a code the UI can explain:

```json
{ "v": 1, "id": "c1f2", "type": "res", "name": "camera.set", "ok": false,
  "error": { "code": "out_of_range", "field": "iso", "min": 50, "max": 3200 } }
```

Error codes: unauthorized, unsupported (the device lacks that control), out\_of\_range, busy, bad\_state, unsupported\_version.

### 6.4 Capabilities: ask first, then show only what exists

When a connection opens, the hub sends `caps.get`. The camera replies from what the phone really reports (Camera2 characteristics on Android, AVCaptureDevice formats on iOS):

```json
{
  "lenses": [ { "id": "back-wide", "facing": "back", "zoom": [1.0, 10.0] } ],
  "iso": [50, 3200], "shutter_us": [125, 1000000], "ev": [-3.0, 3.0, 0.33],
  "wb_kelvin": [2500, 10000], "manual_focus": true,
  "formats": [ { "w": 1920, "h": 1080, "fps": [24, 25, 30, 50, 60] } ],
  "outputs": { "ndi": true, "ndi_hx": true, "usb_video": false }
}
```

The UI hides or greys any control that is missing. This is how the same app works on a flagship and on a budget phone.

### 6.5 Messages

**Commands (hub or controller to camera):**

| Name | Does |
| --- | --- |
| caps.get, state.get | Read capabilities and the full current settings |
| camera.set | Change any of: lens, zoom, iso, shutter\_us, ev, wb\_kelvin, tint, focus\_mode, focus\_pos |
| camera.lock | Lock or unlock exposure, focus or white balance |
| format.set | Resolution and frame rate (restarts the stream, so it is rejected during a live program unless forced) |
| profile.list, profile.apply, profile.save, profile.delete | Camera profiles (Part 11) |
| lut.upload | Send a .cube file in binary chunks, then reference it in a profile |
| output.set | NDI on or off, NDI name, full or HX mode; USB-C output on or off |
| tally.set | Program or preview state, for the border and light |
| identify | Flash the phone screen so the operator can find it |
| clock.ping | Clock sync round trip |

**Events (camera to hub):** state.changed (only the fields that changed), health (battery percent, charging, temperature, thermal state of nominal, fair, serious or critical, network quality, free storage), output.changed, warning.

### 6.6 Rules that prevent bugs

1. **Absolute values.** Send iso 400, not 'add 100'. Repeating a command is harmless. (Zoom and focus nudges are the one exception, and are named nudge so they are clear.)
2. **The camera owns the truth.** After a change it emits state.changed with the real value, because the phone may round to what the hardware allows.
3. **Last writer wins**, and each state.changed carries who changed it, so the UI can show it.
4. **Throttle sliders.** The sender sends at most 30 messages per second and the receiver keeps only the newest.
5. **Reconnect and resync.** On any drop, retry with growing delays (1, 2, 4, up to 10 seconds), then call state.get to resynchronise.
6. **Heartbeat.** Ping every 2 seconds; after 6 seconds of silence mark the device offline.

### 6.7 NDI metadata (PTZ-style control)

NDI senders can advertise that they accept remote control, and NDI receivers such as vMix or the OBS plugin then send control messages back through the same NDI connection. The native NDI layer on each phone translates these into the same state changes that the WebSocket protocol makes, so there is one state model (ADR-004).

| NDI control | Our state field |
| --- | --- |
| Zoom | zoom |
| Focus (auto, manual, position) | focus\_mode, focus\_pos |
| White balance (auto, manual) | wb\_kelvin |
| Exposure (auto, manual) | iso, shutter\_us, ev |
| Tally (program and preview) | tally |

NDI uses normalised values, so the native layer maps them onto the real ranges from the capability model. The exact message names and the capability flags come from the NDI SDK documentation and sample code. Confirm them against the SDK version we ship (Part 14).

## Part 7: Building the Android camera app, step by step

Language: Kotlin. Camera API: Camera2. Graphics: OpenGL ES 3.0. Read Part 2 first if any term is new.

### Step 1: Create the project

1. Create an Android Studio project with minSdk 28 and the target SDK that Google Play currently requires.
2. Add the Flutter module as a dependency (the Flutter UI hosts the screens; Kotlin owns the camera).
3. Add the Rust core as a native library: build it with cargo-ndk for arm64-v8a (and armeabi-v7a only if you decide to support 32-bit phones), copy the .so files into jniLibs, and generate the Kotlin bindings with UniFFI.
4. Stage the authorized NDI SDK Android libraries using [`app/NDI_SDK_SETUP.md`](app/NDI_SDK_SETUP.md); the Android sender uses the linked `libndi.so` for video and audio.

### Step 2: Permissions and the foreground service

A camera that must keep streaming with the screen dimmed needs a **foreground service**, which is a service with a visible notification that tells Android the app is doing important work.

- Manifest permissions: CAMERA, RECORD\_AUDIO, INTERNET, ACCESS\_WIFI\_STATE, CHANGE\_WIFI\_MULTICAST\_STATE, NEARBY\_WIFI\_DEVICES (Android 13+), POST\_NOTIFICATIONS (Android 13+), FOREGROUND\_SERVICE, FOREGROUND\_SERVICE\_CAMERA and FOREGROUND\_SERVICE\_MICROPHONE (Android 14+), WAKE\_LOCK.
- Declare the service with `foregroundServiceType="camera|microphone"`.
- Request CAMERA and RECORD\_AUDIO at runtime with a short explanation screen. Start the service while the app is visible, because Android blocks starting camera services from the background.
- Keep the screen on while streaming (FLAG\_KEEP\_SCREEN\_ON) and hold a PARTIAL\_WAKE\_LOCK.

### Step 3: Read what the phone can do

Call `CameraManager.cameraIdList`, then read `CameraCharacteristics` for each id. Build the capability model from Part 6.4.

| What you need | Camera2 key |
| --- | --- |
| Front or back | LENS\_FACING |
| How capable the camera is | INFO\_SUPPORTED\_HARDWARE\_LEVEL (LEGACY, LIMITED, FULL, LEVEL\_3) |
| Manual ISO and shutter allowed | REQUEST\_AVAILABLE\_CAPABILITIES contains MANUAL\_SENSOR |
| ISO range | SENSOR\_INFO\_SENSITIVITY\_RANGE |
| Shutter range (nanoseconds) | SENSOR\_INFO\_EXPOSURE\_TIME\_RANGE |
| Manual focus | LENS\_INFO\_MINIMUM\_FOCUS\_DISTANCE (0 means fixed focus) |
| Exposure compensation | CONTROL\_AE\_COMPENSATION\_RANGE and CONTROL\_AE\_COMPENSATION\_STEP |
| Zoom | CONTROL\_ZOOM\_RATIO\_RANGE (Android 11+); older: SCALER\_AVAILABLE\_MAX\_DIGITAL\_ZOOM |
| Frame rates | CONTROL\_AE\_AVAILABLE\_TARGET\_FPS\_RANGES |
| Resolutions | SCALER\_STREAM\_CONFIGURATION\_MAP, then getOutputSizes for SurfaceTexture |
| Lenses grouped in one logical camera | REQUEST\_AVAILABLE\_CAPABILITIES contains LOGICAL\_MULTI\_CAMERA, then getPhysicalCameraIds |

Known limits you cannot fix in code: some phones hide their ultra-wide or telephoto lens from third-party apps, and many mid-range phones are LIMITED level with fewer manual controls. Record these in the device matrix (Part 13).

### Step 4: Open the camera and start a session

1. Run all camera calls on a dedicated HandlerThread, never the UI thread.
2. `openCamera(id, callback, handler)`, then `createCaptureSession` with a `SessionConfiguration` that lists your output surfaces (Step 7 explains which).
3. Start a repeating request with `setRepeatingRequest`. This tells the camera to keep producing frames using the settings in that request.
4. Close everything in the correct order on stop: session, device, surfaces. Camera2 leaks are the top cause of 'camera in use' bugs.

### Step 5: Manual controls

Every control is a key set on the repeating `CaptureRequest.Builder`. Changing a value means updating the builder and calling `setRepeatingRequest` again.

| Control | How |
| --- | --- |
| Manual exposure | CONTROL\_AE\_MODE = OFF, then SENSOR\_EXPOSURE\_TIME (ns), SENSOR\_SENSITIVITY (ISO), SENSOR\_FRAME\_DURATION. The exposure time cannot exceed the frame duration, so at 30 fps the slowest shutter is about 1/30 s |
| Auto exposure plus compensation | CONTROL\_AE\_MODE = ON, CONTROL\_AE\_EXPOSURE\_COMPENSATION |
| Exposure lock | CONTROL\_AE\_LOCK |
| Manual focus | CONTROL\_AF\_MODE = OFF, LENS\_FOCUS\_DISTANCE in diopters (0 = infinity, the minimum focus distance value = closest) |
| Continuous focus | CONTROL\_AF\_MODE = CONTINUOUS\_VIDEO; tap to focus uses CONTROL\_AF\_REGIONS plus a trigger |
| White balance presets | CONTROL\_AWB\_MODE (DAYLIGHT, CLOUDY\_DAYLIGHT, INCANDESCENT, FLUORESCENT and others) |
| White balance lock | CONTROL\_AWB\_LOCK after it has settled |
| Manual white balance | CONTROL\_AWB\_MODE = OFF, COLOR\_CORRECTION\_MODE = TRANSFORM\_MATRIX, then COLOR\_CORRECTION\_GAINS |
| Zoom | CONTROL\_ZOOM\_RATIO (or SCALER\_CROP\_REGION before Android 11) |
| Stabilization | LENS\_OPTICAL\_STABILIZATION\_MODE preferred; video stabilization adds crop and delay |

**Honest risk: Kelvin white balance.** Android does not offer a 'set 5600 K' key. Manual white balance means computing red, green and blue gains from a color model and the phone's calibration data. Accuracy varies by device. Plan for presets plus lock first, then a calibrated Kelvin slider as an improvement, and a per-device calibration file for phones you officially support.

**Practical shutter rule for lights.** Under artificial lights the shutter must match the mains frequency or the picture bands or flickers. Use 1/50 or 1/100 s in 50 Hz regions and 1/60 or 1/120 s in 60 Hz regions, and offer a Flicker-free helper that picks it for the user.

### Step 6: Resolution and frame rate

1. Offer only sizes from the stream configuration map and fps ranges from CONTROL\_AE\_AVAILABLE\_TARGET\_FPS\_RANGES.
2. For a steady frame rate set the range to exactly \[fps, fps\] in CONTROL\_AE\_TARGET\_FPS\_RANGE. NDI and switchers need a constant rate.
3. Match the venue's rate: 25 and 50 fps for 50 Hz regions, 30 and 60 (or 29.97 and 59.94) for 60 Hz regions. A mismatch causes stutter.
4. Changing format means closing and recreating the session. Block it while the camera is live on program.

### Step 7: The GPU pipeline

One OpenGL ES thread owns the processed picture and feeds every output.

1. Create a `SurfaceTexture` bound to a `GL_TEXTURE_EXTERNAL_OES` texture and give its `Surface` to Camera2 as the output.
2. Write a fragment shader that reads the camera texture (samplerExternalOES) and then applies the **3D LUT** from a `GL_TEXTURE_3D` (Part 2.6), and writes the result.
3. Load .cube files: parse the header (LUT\_3D\_SIZE) and values, upload as a 3D texture, and blend with the original by an intensity slider.
4. Draw the same result to several targets using EGL window surfaces: (a) the Flutter preview texture, (b) the NDI readback buffer (Step 8), (c) the encoder input surface if HX is used (Step 8), (d) the external display (Step 9).
5. Draw monitoring aids (zebra, focus peaking, grid, histogram) in an extra pass **for the preview target only**. The output targets never get them.
6. For the Flutter preview, create a texture entry from Flutter's TextureRegistry, take its SurfaceTexture, and make it target (a).

### Step 8: NDI output

**Full NDI.**

1. Draw the final frame into an offscreen buffer at the output size.
2. Convert to UYVY on the GPU in the same pass if you can. UYVY needs 2 bytes per pixel and RGBA needs 4, so the readback is half the size.
3. Read back asynchronously with pixel buffer objects (double-buffered) so the GPU never waits.
4. Create the NDI sender with the source name, then call the asynchronous send function with the buffer, resolution and the exact frame rate as a fraction (30000/1001 for 29.97, 25/1 for 25).
5. Send audio frames in the same sender (NDI audio is 32-bit float).

**NDI HX.**

1. Create a MediaCodec H.264 or H.265 encoder with an input surface, constant bitrate, no B-frames, a keyframe every 1 to 2 seconds, and low-latency mode where the device supports it. Make the encoder's surface target (c).
2. Pass the encoded frames to NDI as pre-encoded video. This depends on the SDK edition and license (ADR-006), so confirm it before building this path.

Start with full NDI on wired Ethernet for the prototype. It has the fewest unknowns.

### Step 9: USB-C clean video output

This is Path B. The phone sends a clean picture to an external display and an HDMI transmitter or capture card does the rest.

1. Register a `DisplayManager.DisplayListener` so you are told when a display is added, changed or removed.
2. Find external screens with `getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)`. If none exists, show 'Connect a USB-C to HDMI adapter' and the tested-device list link.
3. When a display appears, read `display.supportedModes`. The adapter and transmitter report what they accept. Usually the phone picks the preferred mode, often 1080p at 60 Hz.
4. Create a `Presentation` (or launch an Activity on that display with `ActivityOptions.setLaunchDisplayId`) that holds a SurfaceView. Make its Surface target (d).
5. Render the clean frame, letterboxed with black bars if the aspect ratio differs. No buttons, text or overlays.
6. If the display runs at 60 Hz and the camera at 30 fps, show each camera frame twice. If the rates are not exact multiples (25 fps into 60 Hz), expect uneven frame timing and prefer matching the camera rate to the display mode.
7. On display removal stop rendering and release the surface. On reconnection start again automatically.
8. Keep the phone's own screen on the monitoring UI. The phone screen and the external display show different things.
9. Test with Samsung DeX and other desktop modes. They treat external displays differently and may need a documented setting to give a clean feed.

Whether the phone can output video at all depends on its USB-C port (ADR-003). The code is the same everywhere the hardware allows it.

### Step 10: Audio

1. Use `AudioRecord` at 48 kHz. Prefer `AudioSource.UNPROCESSED` where supported, so the phone does not apply its own noise reduction or gain, and fall back to MIC.
2. USB microphones and audio interfaces appear as `AudioDeviceInfo` of type TYPE\_USB\_DEVICE. Let the user pick the input and call `setPreferredDevice`.
3. Show a level meter and a gain control.
4. **Lip-sync:** time-stamp audio and video from the same clock. Camera frames carry SENSOR\_INFO\_TIMESTAMP\_SOURCE (REALTIME means the same clock as elapsedRealtimeNanos, UNKNOWN means the sensor's own clock, which you align by measuring the offset at start). Convert both to one timeline before sending.

### Step 11: Heat and battery

1. Listen with `PowerManager.addThermalStatusListener` (Android 10+). On MODERATE hide overlays and lower preview rate; on SEVERE reduce bitrate or frame rate; on CRITICAL warn the operator loudly before Android shuts the camera.
2. Read the battery from `ACTION_BATTERY_CHANGED`. Warn at 20 percent and 10 percent when not charging.
3. Send both to the hub as `health` events (Part 6.5).
4. Tell users to power the phone through a hub with power pass-through and to use a cooling clip for services longer than 30 minutes.

### Step 12: Connect to the Rust core

1. In Rust, define a `CameraBackend` interface: set\_iso, set\_shutter, set\_focus, set\_wb, set\_zoom, apply\_format, start\_ndi, stop\_ndi, start\_usb\_output and so on.
2. UniFFI generates a Kotlin interface from it. Kotlin implements it with the Camera2 code above.
3. When a command arrives over the WebSocket, Rust validates it against the capability model, calls Kotlin, and emits state.changed with the real result.
4. The Flutter UI uses the same Rust state, so a slider moved on the phone and one moved from the hub change the same field.

### Step 13: Check each step before moving on

- Steps 4 to 6: every control moves the picture on three different phones, and unsupported controls are hidden.
- Step 7: the LUT matches a reference image from the desktop within a small tolerance.
- Step 8: NDI appears in NDI Studio Monitor with correct frame rate, picture and audio, and runs 30 minutes without frame drops.
- Step 9: the HDMI capture card shows a clean 1080p picture; unplug and replug recovers by itself.
- Steps 10 and 11: no audio drift after 1 hour; thermal warnings appear before shutdown.

## Part 8: Building the iOS camera app, step by step

Language: Swift. Camera API: AVFoundation. Graphics: Metal. The structure matches Part 7, so each step names its Android twin. The build needs a Mac with Xcode.

### Step 1: Create the project

1. Create an Xcode project with a minimum of iOS 16.
2. Add the Flutter module.
3. Build the Rust core for aarch64-apple-ios and aarch64-apple-ios-sim, combine them into an XCFramework, and generate the Swift bindings with UniFFI.
4. Stage the authorized NDI SDK iOS static library using [`app/NDI_SDK_SETUP.md`](app/NDI_SDK_SETUP.md); the camera texture and microphone callbacks feed the native sender.

### Step 2: Permissions and staying alive

- Info.plist keys: NSCameraUsageDescription, NSMicrophoneUsageDescription, NSLocalNetworkUsageDescription, and NSBonjourServices with `_bcam._tcp`, `_bhub._tcp`, `_ndi._tcp` (Part 6.1).
- **iOS stops the camera when the app leaves the foreground or the phone locks.** There is no foreground service equivalent. The app must stay open and in front.
- Set `UIApplication.shared.isIdleTimerDisabled = true` so the screen never auto-locks.
- Tell operators to use **Guided Access** (an iOS accessibility feature that locks the phone to one app) so a volunteer cannot swipe away by accident. Also recommend Do Not Disturb so calls and notifications do not interrupt.

### Step 3: Read what the phone can do

1. Use `AVCaptureDevice.DiscoverySession` with the device types wide, ultra-wide and telephoto (and the front camera) to list lenses.
2. For each device read `formats`. Every `AVCaptureDevice.Format` gives the dimensions, the supported frame rate ranges, and whether HDR is available. Also read `minISO`, `maxISO`, `minExposureDuration`, `maxExposureDuration`, `maxAvailableVideoZoomFactor`, and `isLockingFocusWithCustomLensPositionSupported`.
3. Build the same capability model as Part 6.4.

### Step 4: Create the session

1. Build an `AVCaptureSession` on its own serial queue. Add an `AVCaptureDeviceInput` for the chosen lens.
2. Add `AVCaptureVideoDataOutput` with a pixel format such as 420YpCbCr8BiPlanarVideoRange, `alwaysDiscardsLateVideoFrames = true`, and a delegate on a dedicated queue. Each frame arrives as a `CMSampleBuffer` holding a `CVPixelBuffer`.
3. Add `AVCaptureAudioDataOutput` to the same session (Step 10).
4. Wrap changes in `beginConfiguration()` and `commitConfiguration()`. Wrap device changes in `lockForConfiguration()` and `unlockForConfiguration()`.

### Step 5: Manual controls

iOS makes these simpler than Android because the API takes real units.

| Control | How |
| --- | --- |
| Manual exposure | `setExposureModeCustom(duration:iso:)` |
| Auto exposure plus compensation | `exposureMode = .continuousAutoExposure` and `setExposureTargetBias` |
| Exposure lock | `exposureMode = .locked` |
| Manual focus | `setFocusModeLocked(lensPosition:)`, 0.0 (closest) to 1.0 (farthest) |
| Continuous focus | `focusMode = .continuousAutoFocus`, tap to focus with `focusPointOfInterest` |
| White balance | `temperatureAndTintValues(for:)` and `deviceWhiteBalanceGains(for:)` convert Kelvin and tint to gains, then `setWhiteBalanceModeLocked(with:)` |
| Zoom | `videoZoomFactor`, or `ramp(toVideoZoomFactor:withRate:)` for smooth zoom |
| Stabilization | `preferredVideoStabilizationMode` on the connection |

The shutter and lights rule from Part 7 Step 5 applies the same way.

### Step 6: Resolution and frame rate

1. Choose the matching `AVCaptureDevice.Format`, then set it as `activeFormat`.
2. Set `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` to the same `CMTime`. For 30 fps use `CMTime(value: 1, timescale: 30)`, for 29.97 use `CMTime(value: 1001, timescale: 30000)`.
3. Block format changes while the camera is on program.

### Step 7: The GPU pipeline

1. Convert each `CVPixelBuffer` to Metal textures without copying, using `CVMetalTextureCache`.
2. A Metal shader converts YUV to RGB and applies the 3D LUT from an `MTLTexture` of type 3D (same .cube loading as Android).
3. Render the result to multiple targets: the Flutter preview, the NDI buffer, the encoder, and the external display (Step 9).
4. For the Flutter preview, implement Flutter's `FlutterTexture` protocol, return the latest rendered `CVPixelBuffer`, and tell Flutter a new frame is available.
5. Overlays (zebra, peaking, grid, histogram) are drawn for the preview target only.

### Step 8: NDI output

**Full NDI.** Render into a `CVPixelBuffer` in UYVY (`kCVPixelFormatType_422YpCbCr8`) or BGRA, lock its base address, and pass it to the NDI asynchronous send with the exact frame rate fraction. Keep each buffer untouched until the next send call, because the asynchronous send still reads it. Send audio in the same sender.

**NDI HX.** Use `VTCompressionSession` for H.264 or HEVC with real-time mode on, frame reordering off, a set average bitrate and a keyframe every 1 to 2 seconds. Convert the output to the format NDI expects (Annex B) and pass it on, subject to ADR-006.

### Step 9: USB-C clean video output (iPhone 15 and later)

By default iOS **mirrors** the phone screen to an external display. To show a clean picture instead, the app must provide its own external display scene.

1. Declare a scene configuration for the external display role in Info.plist (the role is named `UIWindowSceneSessionRoleExternalDisplayNonInteractive` in current iOS versions; confirm the constant name in Apple's documentation for the Xcode version you use).
2. Implement a scene delegate for that role. When it connects, create a `UIWindow` with a view controller whose layer is a `CAMetalLayer`.
3. Render the clean frame (Step 7) into that layer. No buttons or overlays.
4. Observe `UIScene.willConnectNotification` and `UIScene.didDisconnectNotification` to start and stop automatically when the adapter is plugged or unplugged.
5. Read `windowScene.screen.availableModes` and set `currentMode` to a 1920x1080 mode that matches the project frame rate, when the sink offers one.
6. Letterbox with black bars if the aspect ratio differs.
7. Show 'Connect a USB-C to HDMI adapter' in the monitoring UI while nothing is connected.
8. Test with several adapters and at least one wireless transmitter, because each reports its modes differently.

Phones before the iPhone 15 use Lightning and Apple's digital AV adapter. v1 officially supports USB-C output on iPhone 15 and later.

### Step 10: Audio

1. Configure `AVAudioSession` with category playAndRecord and a mode that avoids processing (measurement mode turns off most automatic gain and filtering). Choose the input with `setPreferredInput`, which includes USB microphones and interfaces.
2. Take audio from `AVCaptureAudioDataOutput` on the same capture session. Its time stamps share the clock of the video frames, which makes lip-sync simple.
3. Convert to 32-bit float planar audio for NDI. Show a level meter and gain control.
4. Handle `AVAudioSession.interruptionNotification` (a phone call, for example) by stopping cleanly and recovering when it ends.

### Step 11: Heat and battery

1. Observe `ProcessInfo.thermalState` and its change notification: fair, serious and critical map to the same actions as Android (Part 7 Step 11).
2. Enable `UIDevice.isBatteryMonitoringEnabled` and read level and state. Warn at 20 and 10 percent when unplugged.
3. Warn when Low Power Mode is on, because it can throttle performance.
4. Send `health` events to the hub.

### Step 12: Connect to the Rust core

UniFFI generates a Swift protocol from the Rust `CameraBackend` interface. Swift implements it using the AVFoundation code above. Commands from the WebSocket flow through Rust, validate against the capability model, call Swift, and return state.changed with the actual values.

### Step 13: Check each step

Use the same checks as Part 7 Step 13, plus: the app survives an incoming call and a Control Center swipe; Guided Access keeps it in front; the external display shows a clean picture and recovers after replugging.

## Part 9: The shared Rust core and the Flutter shell

### 9.1 Repository layout

One repository (a monorepo) keeps the protocol, the apps and the hub in step.

```
/core        Rust workspace
  /proto       message types, protocol version, error codes (serde)
  /discovery   mDNS announce and browse (mdns-sd)
  /pairing     SPAKE2 exchange, token storage interface, certificate pinning
  /server      WebSocket server, runs inside each camera
  /client      WebSocket client, used by the hub and controllers
  /state       state model, capability model, profile format
  /clock       clock sync
  /ffi         UniFFI (Kotlin, Swift) and flutter_rust_bridge (Dart) bindings
/android     Kotlin shell and Camera2 backend (Part 7)
/ios         Swift shell and AVFoundation backend (Part 8)
/app         Flutter UI for phones: camera mode and controller mode
/hub         Flutter desktop UI plus the Rust switcher engine (Part 10)
/tools       fake camera for testing, protocol test client
```

### 9.2 Main Rust libraries

| Job | Library |
| --- | --- |
| Async runtime | tokio |
| WebSocket and TLS | tokio-tungstenite with rustls |
| mDNS | mdns-sd |
| JSON | serde and serde\_json |
| Pairing | spake2 |
| Self-signed certificate | rcgen |
| Secure storage on desktop | keyring (on phones, Kotlin and Swift provide Keystore and Keychain through a callback interface) |
| Bindings to Kotlin and Swift | uniffi |
| Bindings to Dart | flutter\_rust\_bridge |
| Logging | tracing |

### 9.3 Core principles

1. **One state object.** Every setting is a field in one struct in /state. Commands, NDI metadata, the UI and profiles all change it through the same validated function.
2. **Backends are interfaces.** The core calls a `CameraBackend` interface. Android and iOS implement it. A fake implementation in /tools lets you test the hub with no phones.
3. **No video in Rust on the phone.** Frames never leave the native GPU pipeline (Part 4.4). The core handles control only.
4. **The core never blocks.** All network and timing work runs on the async runtime.

### 9.4 Build steps

1. Install Rust stable and add the targets: aarch64-linux-android, aarch64-apple-ios, aarch64-apple-ios-sim, aarch64-apple-darwin, x86\_64-pc-windows-msvc.
2. Install cargo-ndk (Android builds), and the UniFFI and flutter\_rust\_bridge code generators.
3. Build the **hello test** first: a Flutter button that calls Rust, which calls Kotlin or Swift, which returns the device model. Do not continue until this works on a real Android phone, a real iPhone and the desktop.
4. Write /proto and /state with unit tests (range validation, profile apply, state diffs).
5. Write /discovery, /pairing, /server and /client, and test camera to hub with the fake camera on a laptop.
6. Put the build in continuous integration so every commit builds the Android .so, the iOS XCFramework and the desktop library.

### 9.5 The Flutter phone app

One app with two modes, chosen at first launch and changeable in settings: **Camera mode** and **Controller mode** (Part 10).

**Screens (camera mode):**

| Screen | Content |
| --- | --- |
| Welcome and permissions | Explains why camera, microphone and local network access are needed, then asks |
| Monitor | Live preview, status bar (resolution, fps, output, battery, temperature), control strips, histogram and aids, tally border |
| Controls sheets | Exposure (ISO, shutter, EV), focus, white balance, zoom and lens, each with a lock |
| Output | Choose NDI or USB-C, NDI name and mode, USB-C status |
| Format | Resolution and frame rate, only supported ones |
| Audio | Input source, gain, meter |
| Pairing and hub | PIN and QR code, connected hub, unpair |
| Looks | Profiles and LUTs |

**Design rules:** landscape only in camera mode, large touch targets (volunteers use it under stress), a clear red border when on program, and a single clearly marked Stop button with a confirmation.

**Technical choices:**

- State management with Riverpod, fed by Rust state streams.
- The preview is a Flutter `Texture` widget showing the native texture (Part 7 Step 7, Part 8 Step 7).
- Pigeon generates typed calls for things not in Rust, such as permissions and texture creation.

### 9.6 Testing the core without phones

The fake camera in /tools advertises itself over mDNS, accepts pairing, reports a made-up capability model and animates a test pattern. With it the hub and the switcher can be built and tested before the mobile apps are finished.

## Part 10: The control hub and built-in switcher

The hub is the one place the operator works. Every camera feeds into it, the operator switches there, and the hub sends **one program feed** downstream. OBS or vMix imports that single source and adds titles and streaming. The cameras stay visible as NDI sources too, so OBS or vMix can still bypass the hub in an emergency.

### 10.1 What the operator sees

```
+--------------------------------------------------------------+
| MULTIVIEW (always visible, can pop out full-screen)          |
|  [Cam 1]  [Cam 2]  [Cam 3]  [Cam 4]  [Cam 5]                |
|  each tile: name, tally border, audio meter, battery, heat   |
|                                                              |
|  +-------------+   +-------------+     [CUT]  [MIX]  [FTB]   |
|  |  PREVIEW    |   |  PROGRAM    |                           |
|  +-------------+   +-------------+                           |
|  PVW row:  1  2  3  4  5      PGM row:  1  2  3  4  5        |
+--------------------------------------------------------------+
| Selected camera: ISO, shutter, white balance, focus, zoom     |
| Looks: [Apply profile to all cameras]                         |
+--------------------------------------------------------------+
```

The multiview is a grid showing every input at once, like the wall of small screens in a control room. It never hides.

### 10.2 Signal flow

```
 Phone cameras (NDI) ---+
                        +--> RECEIVE -> DECODE -> FRAME SYNC -> GPU COMPOSITOR --+--> PROGRAM OUT: NDI [Hub Program] --> OBS or vMix
 Capture cards (HDMI) --+     (per input)        (to program clock)             |
                                                                                 +--> MULTIVIEW --> hub window + thumbnails to controllers
                                                                                 +--> later: virtual camera, full-screen output
 Audio: each input --> AUDIO MIXER (follow video, or one master source) ----------> PROGRAM OUT audio
 Control: keyboard, phone controller (later MIDI, Stream Deck) --> SWITCHER STATE --> tally back to cameras and controllers
```

### 10.3 Inputs

| Input type | How it arrives | Notes |
| --- | --- | --- |
| NDI source (Path A) | Found with the NDI finder, received at full quality | The hub decodes frames. For Wi-Fi cameras use HX |
| Capture card (Path B) | Appears as an operating-system video device: Media Foundation on Windows, AVFoundation on macOS | This is how a transmitter's HDMI receiver output enters the hub |

**Input mapping.** A capture card carries only picture and sound. It has no control link. So each input is mapped to a camera in the hub: 'Input 3 is the capture card named X, and it shows camera Cam 3'. The phone is still on the network, so settings and tally for it travel over the WebSocket.

### 10.4 Program format and frame sync

1. The operator picks one **program format** per project, for example 1080p at 25, 30, 50 or 60 fps. It never changes during the show.
2. Cameras may arrive slightly early, late or at slightly different rates. The hub gives each input a small frame buffer and runs a program clock at the program frame rate.
3. On every tick, the compositor takes the newest frame of each input. It repeats a frame if the input is late and drops one if the input is early. This is called **frame sync**.
4. Inputs of other sizes (720p, 4K) are scaled on the GPU to the program size.
5. The switcher adds about 1 to 2 frames of delay. This is the price of clean cuts between unsynchronised phones.

### 10.5 Switching

| Action | Result |
| --- | --- |
| Select preview | Chooses the next source without changing program |
| CUT | Swaps preview and program on the next program frame |
| MIX | Dissolves from program to preview over a set time (0.2 to 2 s, default 0.5 s), then swaps |
| Direct mode | One press sends an input straight to program (a 'hot punch'), with no preview step |
| FTB (fade to black) | Fades the program to black and back |

**Tally.** The switcher is the single source of truth. Program inputs get red, preview inputs get green. During a mix both inputs are red. The hub tells each camera (NDI tally plus WebSocket `tally.set`) and every controller.

### 10.6 Keyboard control

| Key | Preview mode | Direct mode |
| --- | --- | --- |
| 1 to 9 | Select that input as preview | Cut straight to that input |
| Shift and 1 to 9 | Select preview | Select preview |
| Space | CUT | CUT |
| Enter | MIX | MIX |
| B | Fade to black on or off | Fade to black on or off |

All keys can be remapped. A cheap **USB numpad** works as a hardware switcher with no extra code, because it just sends number keys.

### 10.7 The phone controller

One person with a phone or tablet on the same network can run the show.

1. The mobile app in **Controller mode** discovers the hub (`_bhub._tcp`), pairs with a PIN (Part 6.2) and opens a WebSocket.
2. The controller sends switching commands. The hub applies them on the next frame and broadcasts the new state to every controller and the hub screen.
3. **Thumbnails.** The controller needs a mini multiview, but not the real video. The hub draws each tile as a small JPEG (about 320 by 180 pixels, 5 to 8 frames per second) and sends them as binary WebSocket frames, only to controllers that asked. This costs roughly half a megabyte per second for five inputs, which Wi-Fi handles easily.
4. **Layout.** Portrait: thumbnail grid on top, the preview and program rows with large source buttons in the middle, CUT and MIX at the bottom. Landscape: preview and program side by side. Buttons give haptic feedback. An **Arm** switch locks the screen so an accidental touch cannot cut.
5. **Who can switch.** By default the hub keyboard and one controller can both switch. The most recent action wins and the screen shows who made it. The hub can lock controllers out. Extra controllers are view-only until approved.
6. **Targets.** Tap to cut in under 100 ms plus the next frame. The controller shows connection quality. If the controller loses Wi-Fi, nothing changes on program, the controller shows Reconnecting, and it resynchronises with the hub when it returns.

**Switching messages:**

| Name | Direction | Does |
| --- | --- | --- |
| switch.state | hub to all (event) | Full state: program, preview, transition, FTB, inputs with name, status and mapped camera |
| switch.preview, switch.cut, switch.mix, switch.direct, switch.ftb | controller to hub | The actions in 10.5 |
| switch.control | controller to hub | Request or release switching rights |
| thumb.subscribe | controller to hub | Start thumbnails with a chosen size and frame rate |

### 10.8 Audio

Churches and events usually take sound from a mixing desk, not from phone microphones, so the hub treats audio as its own decision.

- **Audio follows video (AFV):** the sound of the program input plays. Simple, suits solo creators.
- **Master source:** one chosen audio input (a USB audio interface from the sound desk, or one phone) stays on across every cut. This is the usual choice for services.
- Per input: fader, mute and meter. Program audio is 48 kHz stereo.
- **Program audio delay.** Video passes through the phone, the network and the switcher, so it arrives 100 to 250 ms after the sound desk's audio. A delay slider on the master audio lines them up. Show the measured video delay to help set it.

### 10.9 Program outputs

| Output | Version | Notes |
| --- | --- | --- |
| NDI source named Hub Program (name editable), video and audio | v1 | What OBS and vMix import as one source |
| Virtual camera | v1.x | Needs a signed driver on Windows and a camera extension on macOS, which is extra work and review |
| Full-screen program on a second display | v1.x | For local projection or an HDMI feed from the computer |

### 10.10 How the engine is built

- **Threads.** One receiver thread per input, one GPU thread, one audio thread, one async task group for control.
- **GPU.** The Rust crate `wgpu` runs on Direct3D 12 on Windows and Metal on macOS. Decoded frames upload as textures, and a shader converts UYVY to RGB.
- **Compositor.** A shader samples one or two input textures and a mix factor, and writes the program texture. A second pass converts it to UYVY, reads it back asynchronously and sends it with the NDI asynchronous send.
- **Multiview.** A second pass draws the input tiles into one 1280 by 720 texture. Flutter shows it through an external texture (D3D11 shared texture or pixel buffer on Windows, IOSurface on macOS). **The texture contains video only.** Names, tally borders, meters and warnings are Flutter widgets drawn on top, which keeps text rendering out of the GPU code.
- **Program clock.** A monotonic timer at the program frame rate drives every tick. Drift is corrected by repeating or dropping a frame, never by changing the clock.
- **Thumbnails.** The tiles are downscaled and compressed to JPEG on a separate thread so they cannot delay program.
- **Libraries to evaluate:** wgpu; NDI SDK bindings generated from its headers (or a community crate, after checking it is maintained); cpal for audio devices; nokhwa or direct Media Foundation and AVFoundation calls for capture cards; turbojpeg for thumbnails.

### 10.11 Computer requirements for the hub (starting estimates, to be set by the ADR-007 prototype)

| Item | Starting point |
| --- | --- |
| Operating system | Windows 10 or 11 (64-bit), or macOS 12 or later (Apple silicon recommended) |
| CPU and memory | 6 or more cores, 16 GB RAM |
| GPU | A recent integrated GPU (Intel Iris Xe or Apple M series) for 5 inputs at 1080p30; a discrete GPU beyond that |
| Network | Wired gigabit Ethernet on the same switch as the cameras; 2.5 GbE preferred with five full-quality NDI inputs |
| Software | NDI runtime installed |

### 10.12 What happens when something fails

| Event | Behavior |
| --- | --- |
| A non-program input drops | Its tile shows NO SIGNAL in red. Cutting to it asks for confirmation |
| The program input drops | The hub holds the last frame for 2 seconds, raises an alarm, then cuts to the fallback input if one is set, otherwise shows the last frame or black as configured |
| A camera overheats | Tile warning; the hub suggests a different camera on program |
| The controller loses Wi-Fi | Program is unchanged. The hub keyboard still works |
| The hub app crashes | The cameras keep sending NDI. The operator can switch OBS or vMix to a camera directly. The hub restarts, restores the last state, and the Hub Program source returns under the same name |
| Two operators press at once | The last action wins and both screens show it |

### 10.13 Build steps for the hub

1. **Shell.** A Flutter desktop app that discovers and pairs cameras using the core. Test with the fake camera.
2. **One input end to end.** Find one NDI source, receive it, upload to the GPU and show it in a Flutter texture.
3. **Many inputs.** Add frame sync and the multiview grid for five inputs.
4. **Compositor.** Cut first, then mix, then fade to black.
5. **Program output.** Send Hub Program as NDI. Confirm it in NDI Studio Monitor, then OBS and vMix.
6. **Tally.** Send program and preview state to the cameras and show it on the tiles.
7. **Keyboard and numpad.**
8. **Audio.** Meters, faders, master source, and the delay slider.
9. **Phone controller.** Switching messages, thumbnails, and the controller screens.
10. **Capture card inputs and input mapping.**
11. **Failure handling and a 4-hour test** with five inputs, watching memory growth, dropped frames and temperature.
12. **Camera control panel.** Per-camera controls and Apply profile to all (Part 11).

## Part 11: Multi-camera sync and camera profiles

### 11.1 The problem

Five phones each have their own clock and their own network delay. Without correction, a cut between two cameras can jump in time, and the sound can drift from the picture. Phones cannot be genlocked (Part 2.8), so the goal is to keep every camera within about one frame of the others and keep audio locked to its own video.

### 11.2 Clock sync

The hub is the time reference. It measures each camera's clock offset with four timestamps, the same idea as NTP:

1. The hub sends `clock.ping` and records its send time t0.
2. The camera records the arrival time t1 and its reply time t2, and returns both.
3. The hub records the reply arrival time t3.
4. Offset = ((t1 - t0) + (t2 - t3)) / 2. Round trip delay = (t3 - t0) - (t2 - t1).

The hub repeats this about 10 times, keeps the sample with the smallest delay (the cleanest one), and refreshes every 10 seconds. Expect a few milliseconds of accuracy on wired networks and more on Wi-Fi. Measure it in the prototype and record the real numbers.

### 11.3 Timecode and aligning cameras

1. Each camera stamps every frame with its capture time converted to hub time, and puts it in the NDI timecode and timestamp fields.
2. The hub runs a **sync delay** D (for example 3 frames, adjustable). On every program tick T, each input supplies the frame captured closest to T minus D.
3. D absorbs network jitter. A larger D gives smoother, better aligned cuts at the cost of more delay.
4. Because phones capture at random moments inside each frame period, the remaining difference between cameras is up to one frame. This is normal for unlocked cameras and is not visible in a cut.

### 11.4 Audio and picture

- On the camera, audio and video use one time base (Part 7 Step 10, Part 8 Step 10).
- The hub aligns each input's audio to its video using the same stamps.
- Each input has a manual audio delay for fine correction, and the program has the master audio delay (Part 10.8).

### 11.5 Tally and identify

Tally comes from the switcher (Part 10.5). **Identify** makes one phone flash its screen so the operator can match the tile on the hub to the phone on the tripod.

### 11.6 Camera profiles

A profile is a saved look and set of camera settings. The hub keeps the library. Each camera keeps its own copy so it still works if the hub is off.

```json
{
  "profile_version": 1,
  "name": "Sunday service, warm",
  "apply": ["exposure", "wb", "lut"],
  "exposure": { "mode": "manual", "iso": 400, "shutter_us": 10000, "ev": 0.0 },
  "wb": { "mode": "manual", "kelvin": 4800, "tint": 0 },
  "focus": { "mode": "continuous" },
  "lut": { "name": "warm-gentle", "sha256": "...", "intensity": 0.8 }
}
```

**Rules:**

1. **Partial apply.** The `apply` list says which parts to change, so a profile can change only the look and leave the format alone.
2. **LUT by hash.** The profile names the LUT by its hash. If a camera does not have that file, the hub sends it first with `lut.upload`.
3. **Capability check.** A camera that cannot do something (no manual focus, no manual WB) skips that part and reports which parts it skipped.
4. **Safety.** Applying to all cameras while one is on program asks for confirmation, because exposure and white balance changes are visible. The hub offers to apply to non-program cameras first.
5. **One tap.** 'Apply to all' sends `profile.apply` to every selected camera in parallel and shows a result per camera.

### 11.7 Why cameras still look different, and what to do

Two phones given the same ISO, shutter and 4800 K do not produce the same picture. Sensors, lenses and color processing differ, and Kelvin accuracy varies (Part 7 Step 5).

- **v1:** profiles store intent, plus a per-camera **trim** (for example Cam 2: +150 K, EV minus 0.3) that the operator sets by eye and saves.
- **v1.x: Match to reference.** Point all cameras at a gray card. The hub measures the average color of a chosen region in each camera's picture, computes the correction against the reference camera, and sets the trims automatically.
- Best results come from using the same phone model for every camera.

## Part 12: Network guide

Most live-stream failures are network failures. This part is written so it can be copied into the user manual.

### 12.1 The basics

- **Bandwidth** is how much data per second a link can carry, in megabits per second (Mbps).
- **Wi-Fi is shared.** Every device on a channel takes turns. A Wi-Fi 6 router advertising several Gbps cannot give each phone that speed. Plan on a fraction of the advertised rate, shared by all devices on that channel.
- **Wired Ethernet is dedicated.** Each cable gives its device the full link speed with steady timing.

### 12.2 How much each stream needs (typical, to be measured)

| Stream | Approximate bandwidth |
| --- | --- |
| Full NDI, 1080p30 | 100 to 150 Mbps |
| NDI HX, 1080p30 | 8 to 20 Mbps |
| Control messages | Under 0.1 Mbps |
| Controller thumbnails | About 4 Mbps (0.5 MB/s) |

**Rule of thumb:** add up all streams on a link and keep the total under about 60 percent of what the link really delivers. Full NDI belongs on wired gigabit Ethernet. Use HX on Wi-Fi.

### 12.3 Recommended setups

| Setup | Cameras | Network |
| --- | --- | --- |
| Solo creator | 1 phone, 1 laptop | Phone on 5 GHz Wi-Fi with HX, or a USB-C Ethernet adapter with full NDI |
| Small church | 2 to 3 phones | Dedicated Wi-Fi 6 router, 5 GHz, HX; hub wired to the router |
| Event crew | 4 to 8 cameras | Phones wired through USB-C hubs to a gigabit switch, hub on the same switch; transmitters and capture cards for Path B cameras |

### 12.4 Router and Wi-Fi settings

1. Use a **dedicated router** for the cameras. Do not use the venue's guest Wi-Fi.
2. Use Wi-Fi 6 (802.11ax) on 5 GHz with an 80 MHz channel, set to a clean channel (check with a Wi-Fi analyzer app). Avoid mesh systems that hop between nodes.
3. Turn **client isolation (AP isolation) off.** With it on, devices cannot see each other and discovery fails.
4. Make sure **multicast and mDNS** are not blocked. If discovery still fails, use the manual add by IP or the QR code (Part 6.1).
5. Place the router in line of sight, high up, and away from the crowd.
6. Keep the hub computer on Ethernet. Do not run large downloads or cloud backups on the same network during a service.
7. Let the router hand out addresses (DHCP). Static addresses are not needed.

### 12.5 Wired phones

A USB-C hub can provide **power, Ethernet and HDMI** to one phone through one port, but not every phone and hub combination supports all three at once. Each phone must be tested (Part 13).

- iPhone 15 and later work with USB-C Ethernet adapters and hubs.
- Android phones need USB host support and Ethernet support in the system. It is common but not universal, so check each model.
- A powered hub also keeps the phone charged and cooler under load than charging at full battery drain.

### 12.6 Setup-day checklist

1. Router on, dedicated, client isolation off.
2. Hub on Ethernet; cameras on Ethernet or 5 GHz Wi-Fi.
3. Phones: Do Not Disturb on, auto-lock off, battery above 50 percent or on power, cooling clips on.
4. Open the app on each phone and confirm it appears in the hub.
5. Check each tile's network quality and battery in the multiview.
6. Run for 10 minutes with all cameras on before the service starts.
7. Know the manual plan: if the hub fails, switch OBS or vMix to a camera directly.

## Part 13: Testing and the device matrix

### 13.1 Test layers

| Layer | What it proves | How |
| --- | --- | --- |
| Unit | Protocol, state validation, profile apply, clock math | Rust tests, run on every commit |
| Integration with the fake camera | Discovery, pairing, remote control, switcher logic, tally | Fake camera and the hub on one laptop |
| Device lab | Real cameras, real outputs | The test kit in Part 3.6 |
| Network tests | Behavior with loss, delay and dropouts | A network impairment tool (for example clumsy on Windows or Network Link Conditioner on macOS) |
| Soak | Stability and heat over hours | 4 hours, 5 cameras, hub switching every 20 seconds |
| Field | Real use | A real service or event, with an engineer on site |

### 13.2 The device matrix

One row per tested phone. This table is the source for the supported-device list shown to users (ADR-003). Fill it during the prototype and keep it current.

| Device | OS | Camera level and manual controls | Best format | NDI full | NDI HX | USB-C video | USB-C Ethernet | Heat after 30 min | Verdict |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Android flagship with DP Alt Mode |  |  |  |  |  |  |  |  | To test |
| Android mid-range |  |  |  |  |  |  |  |  | To test |
| Android low-end |  |  |  |  |  |  |  |  | To test |
| iPhone 15 or newer |  |  |  |  |  |  |  |  | To test |
| Older iPhone (XR or newer) |  |  |  |  |  |  |  |  | To test |

Verdict levels: **Supported** (everything tested works), **Partial** (list what does not), **Not supported**.

### 13.3 Core test cases

- [ ] Every manual control changes the picture and reports the real value back to the hub.
- [ ] Controls the phone lacks are hidden, with no crash.
- [ ] Lens change, zoom, format change and output change do not crash and do not leak the camera.
- [ ] LUT on versus off matches a reference image, and the LUT appears in both NDI and USB-C output.
- [ ] NDI appears in NDI Studio Monitor, OBS and vMix with correct picture, audio and frame rate.
- [ ] USB-C clean output: no UI, correct aspect ratio, and recovery after unplugging and replugging.
- [ ] USB-C output through a wireless transmitter and through a capture card.
- [ ] A phone call, notification and screen touch during a stream do not break it (iOS: Guided Access on).
- [ ] Battery at 10 percent and thermal warnings reach the hub.
- [ ] Wi-Fi drops for 30 seconds: the camera reconnects on its own and the hub resynchronises.
- [ ] The hub restarts during a show: cameras keep streaming, and the hub restores state.
- [ ] Two controllers and the keyboard switch at the same time: no deadlock, and the last action wins.
- [ ] Pairing: wrong PIN five times locks pairing; unpairing removes access.
- [ ] Apply a profile to five cameras: every camera reports a result.
- [ ] 4-hour soak: memory stays flat, no dropped-frame growth, no overheating shutdown.

### 13.4 What to measure

- **Latency, glass to glass.** Film a running stopwatch (on a phone screen) with the camera, and put the camera's output on a monitor next to the stopwatch. Photograph both together. The difference between the two times is the delay. Repeat for NDI, USB-C and through the switcher.
- CPU and GPU use, temperature and battery drain per hour on each phone.
- Dropped frames per hour at the receiver.
- Hub: CPU, GPU and network load with 1 to 5 and then 10 inputs.
- Control round trip: time from tap to visible change.

## Part 14: Release, licensing and compliance

### 14.1 App stores

| Item | Apple App Store | Google Play |
| --- | --- | --- |
| Account | Apple Developer Program, US$99 per year | Play Console, one-time US$25 |
| Permission text | Camera, microphone and local network usage descriptions, written in plain words | Runtime permission rationale screens |
| Special declarations | Explain the local network use and NDI in the App Review notes | Declare the camera and microphone foreground service types and explain why they are needed |
| Privacy form | Privacy label: say what is collected (the plan is nothing leaves the device or local network) | Data safety form, same answers |
| Target level | Current Xcode and iOS SDK required at submission | Target API level that Play currently requires |
| Beta | TestFlight | Internal and closed testing tracks |

Store rules change. Check the current requirements before each submission.

### 14.2 NDI license and branding

1. The product owner confirms the existing commercial NDI agreement covers Android and iOS; Standard SDK 6.3.2.0 is staged locally. Keep the official agreement with the product's release records.
2. The app displays a link to `https://ndi.video/` and the attribution “NDI® is a registered trademark of Vizrt NDI AB” beside the NDI controls.
3. NDI HX sending remains disabled because the selected Standard SDK path is High Bandwidth-only.
4. Before release, confirm that the end-user license and any codec obligations meet the current NDI agreement and SDK documentation.

### 14.3 Open-source licenses

Rust crates, Flutter packages and Android and iOS libraries each have licenses. Generate a third-party notices file in the build and show it in the app's About screen. Avoid libraries with licenses that conflict with closed distribution.

### 14.4 Distributing the hub

- **Windows:** sign the installer with a code-signing certificate. Unsigned installers trigger SmartScreen warnings that frighten volunteers.
- **macOS:** sign with a Developer ID and notarize the app with Apple.
- Include the NDI runtime installer or link to it.
- Add an auto-update check that never installs during a show (only at launch, with a prompt).

### 14.5 Versions and compatibility

- The protocol carries a version number (Part 6.3). The hub supports its own version and the one before it, so updating phones and the hub does not have to happen on the same day.
- When versions are incompatible, show a clear message that names which device needs updating.
- Keep release notes and a rollback path for each hub version.

### 14.6 Privacy and safety

- No account, no cloud, no analytics by default. Crash reports are opt-in and contain no video, audio or names.
- All control traffic is encrypted and paired (Part 6.2).
- The app never records or uploads video in v1.

## Part 15: Phased plan, risks and open questions

### 15.1 Phases

Sizes are rough guesses for a team of two mobile engineers, one Rust and hub engineer and one Flutter engineer. Replace them with real estimates after Phase 0.

| Phase | What gets built | Exit criteria | Rough size |
| --- | --- | --- | --- |
| 0. Feasibility | NDI license and sample senders; Android manual controls, GPU pipeline and NDI out; iPhone equivalent; USB-C output on both; hub prototype with 5 NDI inputs and one program output | Measured latency, heat, bandwidth and hub load; ADR-006 and ADR-007 settled; first device matrix rows | 4 to 6 weeks |
| 1. Camera apps | Full manual controls, formats, LUTs, monitoring aids, NDI out, USB-C out, audio, health, foreground reliability on both platforms | Device matrix filled for at least 5 phones; 2-hour stable stream on each platform | 8 to 10 weeks |
| 2. Core and remote control | Rust core, discovery, pairing, WebSocket protocol, NDI metadata control, hub shell with camera panels and profiles | Any setting changes from the hub; pairing is secure; reconnect works | 5 to 7 weeks (partly parallel with Phase 1) |
| 3. Switcher | Multiview, frame sync, cut, mix, FTB, NDI program out, tally, keyboard and numpad, failure handling | 5 cameras into the hub and one clean program into OBS and vMix for 2 hours | 6 to 8 weeks |
| 4. Controller, audio and sync | Phone controller with thumbnails, audio mixer and delay, clock sync and sync delay, capture card inputs, match-to-reference | One person runs a full service from a phone; audio and picture stay in sync | 5 to 7 weeks |
| 5. Hardening and release | Soak tests, network tests, beta with real churches and crews, store submissions, installers, manual | 4-hour soak passes; beta feedback resolved; stores approved | 4 to 6 weeks |

### 15.2 Risks

| Risk | Why it matters | Plan |
| --- | --- | --- |
| NDI license or HX not available for mobile | Wi-Fi quality depends on HX | Settle in Phase 0; fall back to full NDI on wired, and add RTMP or SRT for Wi-Fi |
| Heat and battery | Phones throttle or shut down in long services | Thermal-aware behavior, powered hubs, cooling clips, a clear warning in the multiview |
| Android differences | Manual control and lenses vary by model | Capability model, hidden controls, device matrix, a supported-device list |
| USB-C video support varies | Only phones with DP Alt Mode can output | Runtime detection and the tested-device list (ADR-003) |
| Switcher complexity and load | Real-time multi-input video on a laptop | Prototype first (ADR-007); HX inputs; start with cut and mix only |
| Hub as single point of failure | A crash would end the show | Fast restart and state restore; cameras stay visible to OBS and vMix as a bypass |
| Wi-Fi unreliability | Venues have crowded networks | Network guide (Part 12), wired option, connection quality shown per camera |
| Kelvin white balance accuracy on Android | Cameras may not match | Presets and lock first, per-device calibration, match-to-reference |
| Three languages and two bridges | Build and debugging friction | Hello test first, CI from day one, the fake camera |
| Store review | Foreground service and local network use get questions | Clear permission text and review notes |

### 15.3 Open questions

- [ ] Product name and brand.
- [ ] Pricing and distribution: free, one-time purchase or subscription, and what the hub costs.
- [ ] Which phones are the first officially supported ones?
- [ ] Is the second-phone controller part of v1, a minimal emergency remote, or v1.x?
- [ ] Does v1 need a phone-side LUT library, or only receive/apply/restore from the hub?
- [ ] Does v1 include an OBS and vMix bridge (ADR-007 option C), or only the built-in switcher?
- [ ] Default frame rate by region, and whether to offer 29.97 and 59.94 in v1.
- [ ] Languages for the first release.
- [ ] Does the program feed need direct RTMP or SRT output in v1, so a solo creator can stream without OBS?
