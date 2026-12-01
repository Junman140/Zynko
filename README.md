# Zynko

Zynko turns an Android phone into a network camera and gives the desktop app a live production switcher. Product scope and architecture are documented in [the technical overview](Mobile%20Broadcast%20Camera%20Ecosystem%20Technical%20Documentation.md); build order and acceptance slices are in the [build roadmap](Build%20Roadmap.md).

## Production program

The prototype is being hardened into a supported v1. The production scope, audit, architecture
remediation, gated roadmap, quality gates, release process, and risk register live in
[`docs/production/`](docs/production/README.md). Start there before planning new feature work.

## Workspace

- `app/` — Flutter camera and controller app. The camera opens in a landscape preview; camera controls and image tools are grouped in Settings. Network video and hub pairing start automatically when the camera is ready.
- `hub/` — Flutter desktop production hub. The Switcher opens first with Preview and Program monitors, Cut/Auto/FTB controls, discovered inputs, and a compact audio mixer. Inputs, discovery, profiles, pairing, permissions, and system details have dedicated screens.
- `core/` — shared Rust protocol, state model, discovery, pairing, and WebSocket services.
- `bridge/` — Flutter plugin that exposes the shared Rust core and native network video services.
- `tools/` — local development utilities and the future fake camera.

## Network setup

USB debugging is used to install and inspect the phone app. Live video travels over the network, so the phone and hub need to be on the same LAN with client isolation disabled. The phone advertises its camera and streams video over NDI; the hub discovers and receives available feeds automatically.

Cameras announce `_bcam._tcp.local.` and hubs announce `_bhub._tcp.local.` using mDNS on UDP 5353. If devices do not appear:

- Confirm both devices are on the same network and that the router allows client-to-client traffic.
- Turn off AP/client isolation and multicast filtering.
- Allow the hub through the desktop firewall for UDP 5353.
- If discovery is filtered, add the camera by manual IP address and TLS fingerprint. Pairing uses a separate six-digit PIN.

## Build and development

```sh
(cd core && cargo test)
(cd app && flutter analyze && flutter test)
(cd hub && flutter analyze && flutter test)
(cd bridge && flutter analyze && flutter test)
```

Android builds require the Android SDK/NDK. iOS builds require macOS and Xcode. Windows and macOS hub release builds require their respective toolchains. Linux builds are available for development and local NDI receiver integration.

Rust-to-Dart bindings are generated with Flutter Rust Bridge 2.13.0:

```sh
(cd bridge && flutter_rust_bridge_codegen generate)
```
