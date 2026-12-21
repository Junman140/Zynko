# Auto tracking

Status: built on `feat/auto-tracking` (21 Dec 2026): tracker, hub crop,
PTZ camera encoder, hub controls and a person detector that runs on the hub PC.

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

## Person detector (hub PC)

Chosen 21 Dec 2026: people are found on the hub PC, so any NDI camera can be
tracked, including third-party ones.

- Model: YOLOX-nano (Megvii, Apache 2.0, about 3.6 MB, 416x416 input, COCO
  class 0 = person). It is not committed to the repo. Put `yolox_nano.onnx` in a
  `models` folder beside the hub app, or set `ZYNKO_PERSON_MODEL` to its path.
  The copy on the ThinkPad is `~/Public/zynko-models/yolox-nano/yolox_nano.onnx`
  (sha256 `c789161e...0b7d`).
- Runtime: `tract-onnx` (pure Rust, nothing native to bundle), enabled with the
  `onnx` feature on `zynko-tracking`; desktop builds of `zynko_ffi` turn it on.
- Worker: `auto_track_start_hub_detector` starts one thread per input that
  reads the newest NDI frame about 10 times a second, runs the model and feeds
  the tracker. Turning tracking off stops it.
- Hub: "Find people on this PC" switch in the Auto track dialog, on by default
  when the model is found.
- Try it on a still: `cargo run --release -p zynko-tracking --features onnx
  --example detect_image -- yolox_nano.onnx photo.bgra <w> <h>` (make the raw
  file with `ffmpeg -i photo.jpg -f rawvideo -pix_fmt bgra photo.bgra`).

Phone-side detection (ML Kit / Vision) can be added later through the same
`auto_track_submit_detections` call.

## Next steps

1. Bundle the model with the hub installers (Windows, macOS, Linux).
2. Add `tracking.detections` (phone → hub) and `tracking.set` (hub → phone) to
   the protocol, with capability flags so older apps keep working.
3. Draw `AutoTrackOverlayPainter` over the preview monitor so the operator sees
   the boxes and the program window.
4. Optional: send VISCA to a network PTZ camera from the hub, and on iOS drive
   DockKit motorized stands for real pan and tilt.
5. Re-identification (recognise the same person after they leave and come
   back) needs an appearance model; today they get a new id.
