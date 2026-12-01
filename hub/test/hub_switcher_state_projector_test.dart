import 'package:control_hub/hub_audio_settings.dart';
import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_switcher_models.dart';
import 'package:control_hub/hub_switcher_state_projector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('projects camera and NDI state into the controller payload', () {
    final audio = HubAudioSettings()
      ..setInputControl('Stage', gain: 0.7, muted: true, delayMs: 35)
      ..setProgramMaster(gain: 0.9, muted: false)
      ..setProgramSource(followsVideo: false, inputId: 'ndi:Stage');
    final camera = HubCamera(
      cameraId: 'camera-1',
      name: 'Phone',
      host: '10.0.0.2',
      port: 9471,
      source: 'manual',
      model: 'test',
      platform: 'android',
      proto: 1,
      paired: true,
      outputStatus: 'live',
      networkQuality: 'good',
    )..linkHandle = BigInt.one;
    final payload = HubSwitcherStateProjector.payload(
      state: const HubSwitcherState(
        previewCameraId: 'ndi:Stage',
        programCameraId: 'camera-1',
        mode: 'mix',
        transition: 'mix',
        durationMs: 750.4,
        transitionFromCameraId: 'camera-1',
        transitionToCameraId: 'ndi:Stage',
        transitionProgress: 0.5,
        fadeBlackAmount: 0,
        fadeToBlackActive: false,
        programOutputName: 'studio',
        programOutputFormat: '1080p30',
        programOutputPath: 'NDI',
      ),
      source: '  ',
      lastActionSource: 'operator-1',
      lastActionAt: DateTime.utc(2026, 11, 27, 12),
      switcherControllerId: 'operator-1',
      pendingSwitcherControllerId: 'operator-2',
      controllerSwitchLockout: false,
      controllerReadOnlyMode: true,
      programOutputRequested: true,
      audioSettings: audio,
      auditTrail: const [
        {'actor': 'operator-1', 'action': 'mix'},
      ],
      cameras: [camera],
      ndiInputs: const {'ndi:Stage': true},
      ndiTallies: const {'ndi:Stage': 'preview'},
      ndiCameraMappings: const {'Stage': 'camera-1'},
      ndiInputDiagnostics: const {
        'ndi:Stage': {'width': 1920, 'height': 1080},
      },
      now: DateTime.utc(2026, 11, 27, 13),
    );

    expect(payload['source'], 'hub');
    expect(payload['durationMs'], 750);
    expect(payload['lastActionAt'], '2026-11-27T12:00:00.000Z');
    expect(payload['programAudioInputId'], 'ndi:Stage');
    expect(payload['auditTrail'], [
      {'actor': 'operator-1', 'action': 'mix'},
    ]);
    expect(payload['inputs'], [
      {
        'cameraId': 'camera-1',
        'name': 'Phone',
        'sourceType': 'camera',
        'tally': 'off',
        'online': true,
        'controlConnected': true,
        'videoOutputStatus': 'live',
        'networkQuality': 'good',
        'lastCameraStateAt': null,
      },
      {
        'cameraId': 'ndi:Stage',
        'name': 'Stage',
        'sourceType': 'ndi',
        'tally': 'preview',
        'online': true,
        'audioGain': 0.7,
        'audioMuted': true,
        'audioDelayMs': 35,
        'mappedCameraId': 'camera-1',
        'width': 1920,
        'height': 1080,
      },
    ]);
  });
}
