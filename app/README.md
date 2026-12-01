# Zynko camera app

The camera app opens into a live landscape preview. Android uses Camera2 for local preview and a separate frame path for network video, so streaming does not depend on the GPU image renderer. Network video and hub control pairing start automatically after the camera is ready.

Use the Settings button on the preview to change lens, output resolution and frame rate, exposure, focus, white balance, zoom, and stabilization when the device supports them.

The phone and desktop hub need to share a LAN for discovery and video. USB debugging is used for installation and diagnostics; it does not carry the video feed.

## Local development

Run `flutter analyze` and `flutter test` from this directory. Android builds require Android SDK/NDK. iOS builds require macOS and Xcode.
