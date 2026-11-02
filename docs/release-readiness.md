# Release Readiness Inventory

Draft inventory for R04. This records repository configuration and remaining release inputs; it is not a store submission or legal review.

## Configured in the repository

- Android launcher name: **Zynko Camera**. Current Android application ID: `dev.zynko.camera_app`.
- iOS display/bundle name: **Zynko Camera**. Current iOS bundle ID: `dev.zynko.cameraApp`.
- Current app version: `1.0.0+1` in `app/pubspec.yaml`.
- Android manifest declares camera, microphone, audio-settings, foreground camera/microphone service, notifications, Internet, network/Wi-Fi state, Wi-Fi multicast, and nearby Wi-Fi permissions. Camera hardware is optional.
- iOS usage descriptions cover camera, microphone, and local-network access. Bonjour service declarations include the Zynko camera, Hub, and NDI services.
- iOS bundles the staged NDI license notice as a resource. Android adds the staged NDI license directory as application assets when an Android NDI SDK root is configured. SDK paths and attribution requirements are recorded in [`../app/NDI_SDK_SETUP.md`](../app/NDI_SDK_SETUP.md).
- The owner confirmed that the NDI license covers the Android and iOS targets. The product currently uses Standard NDI; NDI HX is not included.

## Required before a release candidate

- Confirm production Android application ID, iOS bundle ID, display names, minimum supported OS versions, and version/build-number policy. Treat bundle IDs as immutable after first store release.
- Replace the Android debug signing configuration with owner-managed release signing. Configure Apple team, distribution certificates, provisioning profiles, and notarization/signing for desktop Hub targets as applicable.
- Generate and review the full dependency-license inventory for each shipped target, including Flutter/Dart, Rust, native, and SDK components. Keep required vendor notices in each artifact.
- Finalize privacy policy and store disclosures from the shipped behavior: camera/microphone capture, local-network discovery/control, LAN media transport, pairing credentials, local preferences/profile/LUT storage, and diagnostics.
- Complete Google Play Data Safety and Apple privacy/app-privacy declarations, permission-purpose text, age/content ratings, export-compliance questions, and support/contact URLs.
- Confirm whether the Hub desktop app is distributed, its target platforms, installer/update channel, crash-reporting policy, and whether any telemetry is enabled. Do not claim privacy or collection behavior until the implementation and disclosures are reviewed together.
- Confirm the current NDI attribution, trademark, redistribution, and SDK notice requirements against the owner's licensed SDK terms before publishing artifacts.

R04 remains open until these owner/account inputs are supplied and clean-device release artifacts are prepared and reviewed.
