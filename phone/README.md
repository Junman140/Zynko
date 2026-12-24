# Zynko Camera (phone)

The new phone camera app (phase 3 of the rebuild). Native Android, Kotlin, with
StreamPack for hardware H.264/HEVC + AAC over SRT to the hub.

- One screen: picture, tally border (red live, green next), CAM number,
  status line, pinch to zoom, Hold to talk and Mute.
- Pairs with Zynko Hub over the control link (zynko-link): both screens show
  the same 6-digit code, the operator accepts on the hub, and the phone
  reconnects by itself after that.

Build: `cd phone/android && ./gradlew assembleDebug`

The app id is `dev.zynko.camera`, so it installs beside the old app.
