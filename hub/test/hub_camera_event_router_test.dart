import 'dart:async';

import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_camera_event_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('routes state, output, and binary response events', () async {
    final camera = HubCamera(
      cameraId: 'camera-1',
      name: 'Camera 1',
      host: '10.0.0.1',
      port: 9471,
      source: 'manual',
      model: 'unknown',
      platform: 'unknown',
      proto: 3,
      paired: false,
    )..stateJson = '{"iso":100}';
    final cameras = {'camera-1': camera};
    final binaryResult = Completer<Map<String, dynamic>>();
    final binaryWaiters = {'camera-1': binaryResult};
    final healthUpdates = <String>[];
    var emits = 0;
    final router = HubCameraEventRouter(
      cameras: cameras,
      binaryUploadWaiters: binaryWaiters,
      lutApplyWaiters: {},
      onDisconnected: (_, _) {},
      setCameraState: (cameraId, state, {source = 'camera'}) {
        cameras[cameraId]!.stateJson = state.toString();
        healthUpdates.add('state:$source:${state['iso']}');
      },
      applyCameraHealth: (_, _) {},
      updateHealth: (cameraId, {outputStatus, source = 'hub'}) =>
          healthUpdates.add('$cameraId:$outputStatus:$source'),
      emit: () => emits++,
    );

    router.handle(
      'camera-1',
      const HubEvent.message(
        json: '{"name":"state.changed","payload":{"changed":{"iso":400},"writer":"remote"}}',
      ),
    );
    router.handle(
      'camera-1',
      const HubEvent.message(
        json: '{"name":"output.changed","payload":{"stream":"on"}}',
      ),
    );
    router.handle(
      'camera-1',
      const HubEvent.message(
        json: '{"name":"bin","ok":true,"payload":{"sha256":"abc"}}',
      ),
    );

    expect(healthUpdates, ['state:remote:400', 'camera-1:live:camera']);
    expect(cameras['camera-1']!.outputJson, '{"stream":"on"}');
    expect(emits, 1);
    expect(await binaryResult.future, {'sha256': 'abc'});
    expect(binaryWaiters, isEmpty);
  });

  test('malformed state sync stores safe operator text', () {
    final camera = HubCamera(
      cameraId: 'camera-1',
      name: 'Camera 1',
      host: '10.0.0.1',
      port: 9471,
      source: 'manual',
      model: 'unknown',
      platform: 'unknown',
      proto: 3,
      paired: false,
    );
    final cameras = {'camera-1': camera};
    final diagnostics = DiagnosticsService();
    var emits = 0;
    final router = HubCameraEventRouter(
      cameras: cameras,
      binaryUploadWaiters: {},
      lutApplyWaiters: {},
      onDisconnected: (_, _) {},
      setCameraState: (_, _, {source = 'camera'}) =>
          throw StateError('private state payload'),
      applyCameraHealth: (_, _) {},
      updateHealth: (_, {outputStatus, source = 'hub'}) {},
      emit: () => emits++,
      logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
    );

    router.handle(
      'camera-1',
      const HubEvent.stateSync(stateJson: '{"iso":100}'),
    );

    expect(
      cameras['camera-1']!.linkError,
      'Camera sent an invalid state update.',
    );
    expect(
      cameras['camera-1']!.linkError,
      isNot(contains('private state payload')),
    );
    expect(emits, 1);
    expect(diagnostics.events.single.event, 'camera.state_sync_decode_failed');
    expect(diagnostics.events.single.fields['errorType'], 'StateError');
  });

  test('LUT error events do not expose peer detail in camera warnings', () {
    final camera = HubCamera(
      cameraId: 'camera-1',
      name: 'Camera 1',
      host: '10.0.0.1',
      port: 9471,
      source: 'manual',
      model: 'unknown',
      platform: 'unknown',
      proto: 3,
      paired: false,
    );
    final cameras = {'camera-1': camera};
    final router = HubCameraEventRouter(
      cameras: cameras,
      binaryUploadWaiters: {},
      lutApplyWaiters: {},
      onDisconnected: (_, _) {},
      setCameraState: (_, _, {source = 'camera'}) {},
      applyCameraHealth: (_, _) {},
      updateHealth: (_, {outputStatus, source = 'hub'}) {},
      emit: () {},
    );

    router.handle(
      'camera-1',
      const HubEvent.message(
        json:
            '{"name":"lut.error","payload":{"detail":"private peer response"}}',
      ),
    );

    expect(
      cameras['camera-1']!.warning,
      'The camera reported a LUT application failure.',
    );
    expect(
      cameras['camera-1']!.warning,
      isNot(contains('private peer response')),
    );
  });
}
