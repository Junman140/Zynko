import 'package:flutter_test/flutter_test.dart';

import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_camera_state_service.dart';

HubCamera _camera({int? batteryPercent, String? warning}) => HubCamera(
  cameraId: 'camera-1',
  name: 'Camera 1',
  host: '127.0.0.1',
  port: 9000,
  source: 'manual',
  model: 'Test camera',
  platform: 'android',
  proto: 1,
  paired: true,
  batteryPercent: batteryPercent,
  warning: warning,
)..linkError = 'stale error';

void main() {
  group('HubCameraStateService', () {
    test('stores camera state with source and clears the prior error', () {
      final camera = _camera();
      final cameras = {'camera-1': camera};
      final changedAt = DateTime.utc(2026, 11, 27);
      var notifications = 0;
      final service = HubCameraStateService(
        cameras: cameras,
        notify: () => notifications++,
        now: () => changedAt,
      );

      service.setState('camera-1', {'exposure': 2}, source: 'remote');

      expect(cameras['camera-1']!.stateJson, '{"exposure":2}');
      expect(cameras['camera-1']!.lastStateSource, 'remote');
      expect(cameras['camera-1']!.lastStateChangeAt, changedAt);
      expect(cameras['camera-1']!.linkError, isNull);
      expect(notifications, 1);
    });

    test('updates and explicitly clears health fields', () {
      final camera = _camera(batteryPercent: 55, warning: 'hot');
      final cameras = {'camera-1': camera};
      var notifications = 0;
      final service = HubCameraStateService(
        cameras: cameras,
        notify: () => notifications++,
      );

      service.updateHealth(
        'camera-1',
        batteryPercent: 72,
        warning: 'warm',
        source: 'camera',
      );
      expect(cameras['camera-1']!.batteryPercent, 72);
      expect(cameras['camera-1']!.warning, 'warm');
      expect(cameras['camera-1']!.lastStateSource, 'camera');

      service.updateHealth(
        'camera-1',
        clearBatteryPercent: true,
        clearWarning: true,
      );
      expect(cameras['camera-1']!.batteryPercent, isNull);
      expect(cameras['camera-1']!.warning, isNull);
      expect(notifications, 2);
    });

    test('missing cameras are ignored', () {
      var notifications = 0;
      final service = HubCameraStateService(
        cameras: {},
        notify: () => notifications++,
      );

      service.setState('missing', {'exposure': 1});
      service.updateHealth('missing', warning: 'offline');

      expect(notifications, 0);
    });
  });
}
