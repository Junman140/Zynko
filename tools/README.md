# Development tools

The fake camera and protocol test client (roadmap slice C07) are implemented in
[`core/crates/tools`](../core/crates/tools). They advertise simulated
capabilities, provide repeatable camera inputs, and let the hub discover, pair
with, and control multiple simulated cameras without phones.

- **`fake-camera` binary** — runnable fake camera with an animated test pattern.
- **Library** — `FakeCamera`, `FakeCameraConfig`, `ScenarioScript`, health /
  LUT / output state, all reusing the same `CameraModel`/`CameraBackend` core
  that the real phone apps use.
- **Tests** — `crates/tools/tests/e2e.rs` covers discovery→pair→control→
  disconnect/reconnect→unsupported-control end-to-end over a real WebSocket.

Slice C07 is complete; see `core/crates/tools` for details and the roadmap for
what unlocked (hub work can proceed in parallel with the phone camera slices).
