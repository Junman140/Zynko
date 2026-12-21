# Auto tracking

Status: engine, hub crop, PTZ camera encoder and hub controls built on
`feat/auto-tracking` (21 Dec 2026). The person detector is not wired yet; see
"Open decision" below.

## What it does

Auto tracking keeps a speaker framed without a camera operator. The hub (or,
later, the phone) cuts a moving window out of the camera's picture and scales
it to the program format, like a robotic PTZ camera but with no moving parts.

Modes an operator can pick per input:

| Mode | Behaviour |
| --- | --- |
| Main speaker | Follows the biggest (closest) person. Widens when a second person walks in. Zooms to a close shot after 10 s standing still. |
| Everyone | Frames all people together with padding. |
| Most active | Follows whoever moves most, with a 2.5 s cooldown so it does not flicker. |
| Follow person | Locks on one person (rename them, for example "Pastor"). Falls back to Everyone if they leave for longer than the hold time. |

Shot override: Auto, Close, Medium, Wide. Max zoom is set per input; keep it at
or below source width ÷ program width (2.0 for a 4K phone into a 1080p program)
so the shot stays sharp.

## Signal flow

```
camera frames ──► detector (person boxes, 5–30 per second)
                    │
                    ▼
        zynko-tracking::AutoTracker   (ids, hold, smoothing, framing rules)
                    │  crop window, advanced every program frame
                    ▼
  hub program output: crop_and_scale_bgra ──► NDI program ──► OBS / vMix
                    │
                    └► PtzCommand ──► VISCA encoder ──► real PTZ camera (optional)
```

## Where the code is

| Piece | File |
| --- | --- |
| Tracker (ids, smoothing, framing, PTZ values) | `core/crates/tracking/src/lib.rs` |
| VISCA packets for real PTZ cameras | `core/crates/tracking/src/visca.rs` |
| Hub API (one tracker per NDI input) | `core/crates/ffi/src/api/tracking.rs` |
| Crop + bilinear scale | `core/crates/ffi/src/video_compositor.rs` (`crop_and_scale_bgra`) |
| Program output hook | `core/crates/ffi/src/ndi/desktop/output.rs` (`fit_to_program`) |
| Dart bindings | `bridge/lib/src/rust/api/tracking.dart` (generated) |
| Hub controls | `hub/lib/auto_track_controller.dart`, `hub/lib/auto_track_panel.dart`, button on each input tile |

## Fixes made to the first draft

The draft crate from the earlier session did not compile (a borrow error) and
was not part of the workspace. Changes on this branch:

- Fixed the compile error and added the crate to the workspace.
- Camera motion is now time based (speeds are per 33 ms), so pans look the same
  whether the detector runs at 5 or 50 frames per second, and `tick()` keeps the
  window moving between detections.
- The crop window now keeps the program's shape (a 4:3 phone into a 16:9
  program is cut, not stretched) and never runs off the frame edge.
- Max zoom is a setting instead of a fixed 2.2.
- Added a VISCA encoder (raw and Sony VISCA-over-IP) for real PTZ cameras.

## Open decision: where the detector runs

1. **On the phone (recommended).** Android ML Kit object or pose detection and
   Apple Vision `VNDetectHumanRectanglesRequest` run on the phone's neural
   engine. The phone sends boxes to the hub over the existing WebSocket link
   (new `tracking.detections` event), and can also crop its own 4K sensor
   picture to a sharp 1080p output, which helps solo creators who go straight
   into OBS without the hub.
2. **On the hub.** A small ONNX person model on the PC works with any NDI
   camera, including third-party ones, but costs PC power, and the crop can only
   be as sharp as the stream the phone sends.

## Next steps

1. Pick the detector path above.
2. Add `tracking.detections` (phone → hub) and `tracking.set` (hub → phone) to
   the protocol, with capability flags so older apps keep working.
3. Draw `AutoTrackOverlayPainter` over the preview monitor so the operator sees
   the boxes and the program window.
4. Optional: send VISCA to a network PTZ camera from the hub, and on iOS drive
   DockKit motorized stands for real pan and tilt.
5. Re-identification (recognise the same person after they leave and come
   back) needs an appearance model; today they get a new id.
