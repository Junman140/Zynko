# Zynko Hub: Operator Setup and Troubleshooting

**Draft for the current build.** The NDI program output, audio path, restart restore, and device/network recommendations still need field qualification before this guide can be treated as a supported-device procedure.

## Before the production

1. Use a dedicated Wi-Fi 6 router, not venue guest Wi-Fi. For phone cameras, prefer 5 GHz with an 80 MHz channel selected after a local Wi-Fi scan.
2. Disable client/AP isolation. Allow multicast and mDNS between devices. Keep the Hub on Ethernet to the same router or gigabit switch.
3. Put the router high and in line of sight. Avoid mesh roaming during a show and avoid large downloads or cloud backups on the production network.
4. For full-bandwidth NDI, use wired gigabit Ethernet where possible. The design estimate is roughly 100–150 Mbps per 1080p30 full-NDI stream; keep aggregate load below about 60% of measured link capacity. These figures are planning estimates, not qualified limits.
5. For each phone: enable Do Not Disturb, disable auto-lock, provide continuous power, start with adequate charge, and use cooling when needed.

## Bring the system online

1. Start the Hub and camera apps on the production network.
2. On the Hub’s **Discovery** page, pair each phone using its displayed six-digit PIN. The QR code carries the address and identity fingerprint, not the pairing PIN.
3. If discovery does not find a phone, check that both devices are on the same subnet and that client isolation/multicast filtering are off. Then use secure QR or manual IP entry.
4. Open **Switcher** and receive the NDI sources that will be used. The current prototype supports five concurrent receiver sessions.
5. In **Cameras**, verify each phone’s connection, battery, thermal and network status. In **Switcher**, verify NDI online status and audio activity where present.
6. Select Direct, Preview, or Mix mode. Select the required NDI Program input, start **1080p30 NDI** output, and confirm the output name is **Zynko Hub Program**. Adjust playout delay only when the source needs additional jitter tolerance.
7. Import that single program source into OBS (with a compatible NDI plugin) or vMix. Keep each camera’s own NDI source available as an emergency bypass.
8. Run all intended inputs for at least ten minutes before going live. Confirm picture, audio, switching, source status, and the bypass path.

## Optional remote Controller

1. On the Hub, enable the Controller endpoint and note its displayed address, port, pairing PIN, and TLS fingerprint.
2. In the mobile app, choose **Controller**, enter those Hub details, and pair. Hub endpoint pairing currently uses manual entry; the camera QR flow is separate.
3. Request switching rights from the Controller app. The Hub operator approves the request; only the current rights holder can switch from the app. The Hub operator's local controls remain available.
4. Arm switching before CUT, MIX, or FTB. Subscribe to thumbnails only when needed; tiles report Hub-preview age, control RTT, and separate camera/NDI link status.
5. The Hub and Controller surfaces show the last action actor. Applying a profile to a camera on Program requires confirmation; applying to a group offers a non-Program-only option.
6. If the Controller app or Hub process restarts, pair again. The current build keeps Controller tokens in memory rather than secure persistent storage.

## Switching and audio

- In Direct mode, choosing an input takes it to Program. In Preview or Mix mode, choosing an input places it on Preview.
- **CUT** takes Preview to Program and moves the former Program input to Preview. **MIX** transitions between the two NDI inputs over the configured duration. Both operations use the shared program clock.
- The NDI program output offers a configurable playout delay, an AFV audio mode, or a separately selected NDI audio input. Use the per-input fader/mute/delay and master fader/mute to balance levels.
- Fade-to-black and fade-in operate on the NDI video output. NDI-to-NDI Mix audio follows the visual transition.
- The Hub displays each paired camera's measured clock offset and RTT. Saved profile trims are per camera and add EV/white-balance offsets to the profile values; set them by eye and reapply the profile.

## If an input or the Hub fails

- A disconnected NDI source is held for up to two seconds in the program path. The current policy then sends black and exposes **NO SIGNAL**/signal-loss status; a Mix with one live side falls back to that side.
- If a phone loses its control link, check whether its direct NDI source is still visible. The Hub's camera control state and the NDI video path are separate links.
- If the Hub or its program output fails, switch OBS/vMix directly to an individual phone NDI source. The cameras continue to send independently of the Hub.
- After a Hub restart, saved Program/Preview selection, manual endpoints, NDI input names, audio controls and output intent are restored. The Hub reopens remembered NDI inputs and resumes the stable-name output when the Program source is available.

## Troubleshooting checklist

| Symptom | Check |
| --- | --- |
| Phone is missing from Discovery | Same LAN/subnet, client isolation off, mDNS/multicast allowed; use secure QR or manual IP fallback. |
| NDI source is missing | Confirm the phone sender is running, the receiver is on the same LAN, and local firewall/router policy permits NDI discovery/traffic. |
| Tile says NO SIGNAL | Check the sender and network path. Confirm whether the independent camera NDI source is still visible in OBS/vMix. |
| Controller cannot switch | Check the Hub's switching-rights holder, pending request, lockout/read-only state, and Controller arm switch. |
| Controller tile looks stale | Check the separate control-link and NDI video status, then inspect the Hub-preview age and last receiver error. A connected control link does not guarantee a live video stream. |
| Capture-card input is missing | Capture-card input is not integrated in this build; use an NDI input or a supported phone sender. |
| Program source is missing in OBS/vMix | Start the Hub NDI output, confirm Program has an online NDI input, then refresh the receiver’s source list. Verify compatible NDI receiver software is installed. |
| Picture freezes or becomes black | Check input online status and output-frame age. After the two-second hold, the current policy sends black rather than silently cutting to a dead input. |
| Audio is silent or clipped | Check NDI input activity, mute state, input/master gain, AFV/fixed audio selection, and delay trim. The independent USB/capture-card master-audio path is not yet implemented. |
| Hub output stops after restart | Confirm saved output intent and Program input. Re-receive the source if it is not in the remembered input list. |

## Validation still required

| Item | Current status |
| --- | --- |
| NDI Studio Monitor, OBS and vMix interoperability | Not yet qualified on external receivers. |
| Five real 1080p30 inputs and output endurance | Local loopback only; multi-device performance/soak remains. |
| 1080p30 CPU/GPU, latency, bandwidth and dropped frames | Not measured. |
| Wi-Fi impairment, recovery, and reconnect policy | Device/network lab remains. |
| Capture timecode, Hub clock offset, audio/video sync and drift | Implemented in the current build; physical alignment and drift measurement remain. |
| Controller arbitration and per-input diagnostics | Implemented in the current build; simultaneous-operator and network impairment checks remain. |
| Supported phone/router/adapter matrix | Populate from the device lab; do not infer support from the prototype. |
