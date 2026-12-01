# Zynko desktop hub

The desktop hub opens on the production switcher. Preview and Program stay visible while you choose an input and cut or mix it on air. Discovered network video inputs start automatically; audio mixing is available from the compact mixer control.

Use **Inputs** to inspect or pair cameras, **Profiles** to manage saved camera looks, and **Settings** to configure phone control, remote permissions, hotkeys, and system diagnostics.

The Program bus publishes a 720p30 NDI source named after the hub computer. On Linux it also sends a low-latency H.264 MPEG-TS monitor to `127.0.0.1:5004`. Use the desktop-display button to open that monitor; move the window to an HDMI-connected display and make it full-screen for a clean Program feed. Linux local output requires `ffmpeg` with `libx264`; playback requires `ffplay`.

The production build targets Windows and macOS. Linux builds are available for development and local NDI receiver/output integration.

CI builds release bundles for Linux, Windows, and macOS to catch desktop runner and plugin
integration failures. These are unsigned build artifacts; installer packaging, NDI runtime staging,
and signing remain release work.

## Local development

Run `flutter analyze` and `flutter test` from this directory. Native builds require the matching platform toolchain.


### Linux build prerequisites

The Linux secure credential vault requires `libsecret-1-dev` (Secret Service). Install the development package before building the Hub with Flutter on Linux.
