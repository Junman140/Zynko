import 'package:control_hub/clock_sync.dart';
import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_switcher_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('camera copyWith can clear transient link and telemetry values', () {
    final camera =
        HubCamera(
            cameraId: 'camera-a',
            name: 'Camera A',
            host: '10.0.0.2',
            port: 9471,
            source: 'manual',
            model: 'Test',
            platform: 'Linux',
            proto: 1,
            paired: true,
            warning: 'Stale warning',
            clockSync: ClockSyncEstimate(
              cameraMinusHubOffsetMs: 2,
              roundTripMs: 4,
              sampleCount: 5,
              measuredAt: DateTime.utc(2026),
            ),
          )
          ..linkHandle = BigInt.one
          ..linkError = 'old link error'
          ..stateJson = '{"iso":800}';

    final disconnected = camera.copyWith(
      clearHandle: true,
      clearError: true,
      clearState: true,
      clearWarning: true,
      clearClockSync: true,
    );

    expect(disconnected.linkHandle, isNull);
    expect(disconnected.linkError, isNull);
    expect(disconnected.stateJson, isNull);
    expect(disconnected.warning, isNull);
    expect(disconnected.clockSync, isNull);
    expect(disconnected.isProtocolCompatible(2), isTrue);
    expect(disconnected.copyWith(proto: 3).isProtocolCompatible(2), isFalse);
  });

  test('switcher state produces a readable operator summary', () {
    const state = HubSwitcherState(
      previewCameraId: 'camera-b',
      programCameraId: 'camera-a',
      mode: 'mix',
      transition: 'mix',
      durationMs: 500,
      transitionFromCameraId: 'camera-a',
      transitionToCameraId: 'camera-b',
      transitionProgress: 0.5,
      fadeBlackAmount: 0,
      fadeToBlackActive: false,
      programOutputName: 'Studio',
      programOutputFormat: '1080p30',
      programOutputPath: 'NDI',
    );

    expect(state.previewLabel, 'camera-b');
    expect(state.programLabel, 'camera-a');
    expect(state.transitionLabel, 'mix 500ms');
    expect(state.summary, contains('Output: Studio (1080p30, NDI)'));
  });
}
