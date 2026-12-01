import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_camera_status_service.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  HubCamera makeCamera() => HubCamera(
    cameraId: 'cam-1',
    name: 'Camera',
    host: '127.0.0.1',
    port: 9471,
    source: 'manual',
    model: 'test',
    platform: 'android',
    proto: 1,
    paired: true,
  )..linkHandle = BigInt.one;

  test('state response is stored and returned as JSON', () async {
    var camera = makeCamera();
    var notifications = 0;
    final service = HubCameraStatusService(
      cameraFor: (_) => camera,
      saveCamera: (value) => camera = value,
      request: (_, name, _) async {
        expect(name, 'state.get');
        return '{"exposure":{"iso":200}}';
      },
      applyHealth: (_, _) {},
      applyOutputStatus: (_, _) {},
      isProgramCamera: (_) => false,
      recordFailure: (_, _) {},
      notify: () => notifications++,
    );

    final result = await service.requestState('cam-1');
    expect(result, isA<ZynkoSuccess<String>>());
    expect((result as ZynkoSuccess<String>).value, '{"exposure":{"iso":200}}');
    expect(camera.stateJson, '{"exposure":{"iso":200}}');
    expect(camera.lastStateSource, 'camera');
    expect(notifications, 1);
  });

  test('output response updates health and stores the full payload', () async {
    final original = makeCamera();
    var current = original;
    String? outputStatus;
    var notifications = 0;
    final service = HubCameraStatusService(
      cameraFor: (_) => current,
      saveCamera: (value) => current = value,
      request: (_, name, _) async {
        expect(name, 'output.get');
        return '{"ndi":"on"}';
      },
      applyHealth: (_, _) {},
      applyOutputStatus: (_, value) => outputStatus = value,
      isProgramCamera: (_) => false,
      recordFailure: (_, _) {},
      notify: () => notifications++,
    );

    expect(await service.requestOutput('cam-1'), isA<ZynkoSuccess<void>>());

    expect(outputStatus, 'live');
    expect(jsonDecode(current.outputJson!), {'ndi': 'on'});
    expect(notifications, 1);
  });

  test('format changes on Program require force', () async {
    final camera = makeCamera();
    final requests = <Map<String, dynamic>>[];
    final service = HubCameraStatusService(
      cameraFor: (_) => camera,
      saveCamera: (_) {},
      request: (_, name, payload) async {
        expect(name, 'format.set');
        requests.add(jsonDecode(payload) as Map<String, dynamic>);
        return '{"accepted":true}';
      },
      applyHealth: (_, _) {},
      applyOutputStatus: (_, _) {},
      isProgramCamera: (_) => true,
      recordFailure: (_, _) {},
      notify: () {},
    );

    final needsConfirmation = await service.applyFormat(
      'cam-1',
      width: 1920,
      height: 1080,
      fps: 30,
    );
    expect(needsConfirmation, isA<ZynkoFailureResult<void>>());
    expect(
      (needsConfirmation as ZynkoFailureResult<void>).failure.code,
      'camera.format_change_requires_confirmation',
    );
    expect(
      await service.applyFormat(
        'cam-1',
        width: 1920,
        height: 1080,
        fps: 30,
        force: true,
      ),
      isA<ZynkoSuccess<void>>(),
    );
    expect(requests, [
      {'w': 1920, 'h': 1080, 'fps': 30, 'force': true},
    ]);
  });

  test(
    'format transport failures return safe typed outcomes and diagnostics',
    () async {
      var camera = makeCamera();
      final diagnostics = DiagnosticsService();
      final service = HubCameraStatusService(
        cameraFor: (_) => camera,
        saveCamera: (value) => camera = value,
        request: (_, _, _) async => throw StateError('private device detail'),
        applyHealth: (_, _) {},
        applyOutputStatus: (_, _) {},
        isProgramCamera: (_) => false,
        recordFailure: (_, message) => camera = camera.copyWith(error: message),
        notify: () {},
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test.status'),
      );

      final result = await service.applyFormat(
        'cam-1',
        width: 1920,
        height: 1080,
        fps: 30,
      );

      expect(result, isA<ZynkoFailureResult<void>>());
      final failure = (result as ZynkoFailureResult<void>).failure;
      expect(failure.code, 'camera.format_change_failed');
      expect(failure.message, 'Camera format could not be changed.');
      expect(camera.linkError, 'Camera format could not be changed.');
      expect(diagnostics.events.single.event, 'camera.format_change_failed');
    },
  );

  test(
    'status request failures are typed, safe, and logged by operation',
    () async {
      var camera = makeCamera();
      final diagnostics = DiagnosticsService();
      final service = HubCameraStatusService(
        cameraFor: (_) => camera,
        saveCamera: (value) => camera = value,
        request: (_, _, _) async => throw StateError('private link detail'),
        applyHealth: (_, _) {},
        applyOutputStatus: (_, _) {},
        isProgramCamera: (_) => false,
        recordFailure: (_, message) => camera = camera.copyWith(error: message),
        notify: () {},
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test.status'),
      );

      final results = [
        await service.requestState('cam-1'),
        await service.requestCapabilities('cam-1'),
        await service.requestHealth('cam-1'),
        await service.requestOutput('cam-1'),
        await service.requestFormat('cam-1'),
      ];
      final codes = results
          .map(
            (result) => result.fold(
              success: (_) => 'unexpected_success',
              failure: (failure) => failure.code,
            ),
          )
          .toList();

      expect(codes, [
        'camera.state_refresh_failed',
        'camera.capabilities_refresh_failed',
        'camera.health_refresh_failed',
        'camera.output_refresh_failed',
        'camera.format_refresh_failed',
      ]);
      expect(diagnostics.events.map((event) => event.event), codes);
      expect(camera.linkError, 'Camera format could not be refreshed.');
      expect(camera.linkError, isNot(contains('private link detail')));
    },
  );
}
