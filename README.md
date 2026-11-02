# Zynko

Cross-platform broadcast camera and live production hub. Product and technical scope are documented in [the technical overview](Mobile%20Broadcast%20Camera%20Ecosystem%20Technical%20Documentation.md); build order and acceptance slices are in the [build roadmap](Build%20Roadmap.md).

## Workspace

- `core/` — shared Rust workspace: protocol envelope (`crates/proto`), capability/state model (`crates/state`), mDNS discovery (`crates/discovery`), PIN pairing/identity/tokens (`crates/pairing`), authenticated WebSocket server (`crates/server`), reconnecting WebSocket client (`crates/client`) and Flutter FFI (`crates/ffi`).
- `bridge/` — Flutter plugin exposing the shared Rust core to Dart through `flutter_rust_bridge`.
- `app/` — Flutter camera/controller app, with Android and iOS native projects.
- `hub/` — Flutter desktop control hub for Windows and macOS (a Linux scaffold is present, but its Rust runtime integration is not enabled yet).
- `tools/` — local test tools and the future fake camera.

The Flutter app identifiers are provisional until the product identity decisions in roadmap slice F00 are closed.

## Build and test

```sh
(cd core && cargo test)
(cd app && flutter analyze && flutter test)
(cd hub && flutter analyze && flutter test)
(cd bridge && flutter analyze && flutter test)
```

Android builds require the Android SDK/NDK. iOS builds require macOS and Xcode. Windows/macOS hub release builds require their respective native toolchains.

Rust-to-Dart bindings are generated with Flutter Rust Bridge 2.13.0:

```sh
(cd bridge && flutter_rust_bridge_codegen generate)
```

## Network discovery

Cameras announce `_bcam._tcp.local.` and hubs announce `_bhub._tcp.local.` (mDNS, UDP 5353). The discovery integration tests advertise and browse on the machine's real LAN, so they need multicast to work (they may fail inside network-isolated containers).

When devices do not appear:

- Confirm phone and hub are on the same network/VLAN and that the router allows client-to-client traffic (guest networks often block it).
- Turn off AP/client isolation and multicast/broadcast filtering on the router; use the 5 GHz band with a clean channel.
- iOS prompts for Local Network permission on first discovery — allow it (declared in `app/ios/Runner/Info.plist`).
- Android must hold a `WifiManager` MulticastLock while browsing (declared in the app manifest; the lock is wired up with the camera service).
- Desktop: allow the hub through the firewall for UDP 5353.
- Fallback when mDNS is filtered: add the camera by manual IP address and TLS fingerprint, or enter the phone's `zynko:cam?h=<ip>&p=<port>&fp=<sha256>` QR payload. The QR never contains the six-digit pairing PIN; enter that PIN separately in the hub.
