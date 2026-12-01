import 'dart:convert';

import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_camera_control_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test(
    'applies settings and merges changed fields into the latest camera state',
    () async {
      final rig = _Rig();
      rig.camera.stateJson = '{"iso":100,"zoom":1}';
      rig.responses.add('{"payload":{"changed":{"iso":800}}}');

      expect(
        await rig.service.applySettings('camera-1', {'iso': 800}),
        isA<ZynkoSuccess<void>>(),
      );
      expect(jsonDecode(rig.camera.stateJson!), {'iso': 800, 'zoom': 1});
      expect(rig.camera.lastStateSource, 'hub');
      expect(rig.camera.linkError, isNull);
      expect(rig.requests.single['name'], 'camera.set');
    },
  );

  test(
    'accepted controls avoid optimistic state writes and empty replies refresh',
    () async {
      final rig = _Rig();
      rig.responses.add('{"payload":{"accepted":true}}');
      expect(
        await rig.service.setLock('camera-1', 'ae', true),
        isA<ZynkoSuccess<void>>(),
      );
      expect(rig.savedCameras, isEmpty);

      rig.responses.add('{"payload":{"changed":{}}}');
      expect(
        await rig.service.applySettings('camera-1', {'zoom': 2}),
        isA<ZynkoSuccess<void>>(),
      );
      expect(rig.stateRefreshes, ['camera-1']);
    },
  );

  test(
    'empty control replies return a typed failure when state refresh fails',
    () async {
      final rig = _Rig()..failStateRefresh = true;
      rig.responses.add('{"payload":{"changed":{}}}');

      final result = await rig.service.applySettings('camera-1', {'zoom': 2});

      expect(result, isA<ZynkoFailureResult<void>>());
      final failure = (result as ZynkoFailureResult<void>).failure;
      expect(failure.code, 'camera.control_state_refresh_failed');
      expect(
        failure.message,
        'Camera controls may have changed, but current state could not be refreshed.',
      );
      expect(rig.camera.linkError, failure.message);
      expect(
        rig.diagnostics.events.single.event,
        'camera.control_state_refresh_failed',
      );
    },
  );

  test('validates output controls and updates camera output health', () async {
    final rig = _Rig();
    rig.responses.add('{"payload":{"ndi":"on","usb_video":"off"}}');

    expect(
      await rig.service.setOutput('camera-1', 'ndi', 'on'),
      isA<ZynkoSuccess<void>>(),
    );
    expect(jsonDecode(rig.camera.outputJson!), {
      'ndi': 'on',
      'usb_video': 'off',
    });
    expect(rig.healthUpdates.single, {
      'cameraId': 'camera-1',
      'outputStatus': 'live',
      'identify': null,
      'source': 'hub',
    });
    final failure = await rig.service.setOutput('camera-1', 'mystery', 'on');
    expect(failure, isA<ZynkoFailureResult<void>>());
    expect(
      (failure as ZynkoFailureResult<void>).failure.code,
      'camera.output_setting_invalid',
    );
  });

  test(
    'identify sends an on pulse and reliably sends off after its timer',
    () async {
      final rig = _Rig(identifyDuration: const Duration(milliseconds: 5));

      expect(await rig.service.identify('camera-1'), isA<ZynkoSuccess<void>>());
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(rig.requests.map((request) => request['payload']), [
        '{"on":true}',
        '{"on":false}',
      ]);
      expect(rig.healthUpdates.map((update) => update['identify']), [
        true,
        false,
      ]);
      rig.service.dispose();
    },
  );

  test(
    'identify stop failures are recorded while local tally state clears',
    () async {
      final rig = _Rig(identifyDuration: const Duration(milliseconds: 5))
        ..failIdentifyOff = true;

      expect(await rig.service.identify('camera-1'), isA<ZynkoSuccess<void>>());
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(rig.healthUpdates.last['identify'], isFalse);
      expect(
        rig.diagnostics.events.single.event,
        'camera.identify_stop_failed',
      );
      rig.service.dispose();
    },
  );

  test('request failures are recorded against the camera', () async {
    final rig = _Rig()..failRequest = true;

    final result = await rig.service.applySettings('camera-1', {'iso': 200});
    expect(result, isA<ZynkoFailureResult<void>>());
    final failure = (result as ZynkoFailureResult<void>).failure;
    expect(failure.code, 'camera.control_apply_failed');
    expect(failure.message, 'Camera controls could not be applied.');
    expect(rig.camera.linkError, 'Camera controls could not be applied.');
    expect(rig.diagnostics.events.single.event, 'camera.control_apply_failed');
  });
}

class _Rig {
  _Rig({Duration identifyDuration = const Duration(seconds: 3)}) {
    service = HubCameraControlService(
      cameraFor: (id) => id == camera.cameraId ? camera : null,
      saveCamera: (updated) {
        camera = updated;
        savedCameras.add(updated);
      },
      request: (handle, name, payload) async {
        requests.add({'handle': handle, 'name': name, 'payload': payload});
        if (failRequest || (failIdentifyOff && payload == '{"on":false}')) {
          throw StateError('control failed');
        }
        return responses.isEmpty ? '{"payload":{}}' : responses.removeAt(0);
      },
      requestState: (id) async {
        stateRefreshes.add(id);
        if (failStateRefresh) {
          return const ZynkoResult.failure(
            ZynkoFailure(
              code: 'camera.state_refresh_failed',
              message: 'Camera state could not be refreshed.',
            ),
          );
        }
        return ZynkoResult.success(camera.stateJson ?? '{}');
      },
      updateHealth: (id, {outputStatus, identify, required source}) {
        healthUpdates.add({
          'cameraId': id,
          'outputStatus': outputStatus,
          'identify': identify,
          'source': source,
        });
      },
      recordFailure: (id, message) {
        final current = cameraFor(id);
        if (current != null) camera = current.copyWith(error: message);
      },
      identifyDuration: identifyDuration,
      logger: ZynkoLogger(diagnostics: diagnostics, name: 'test.hub'),
    );
  }

  HubCamera camera = HubCamera(
    cameraId: 'camera-1',
    name: 'Camera',
    host: '127.0.0.1',
    port: 7000,
    source: 'manual',
    model: 'Test',
    platform: 'Android',
    proto: 1,
    paired: true,
  )..linkHandle = BigInt.one;

  final responses = <String>[];
  final requests = <Map<String, Object?>>[];
  final savedCameras = <HubCamera>[];
  final stateRefreshes = <String>[];
  final healthUpdates = <Map<String, Object?>>[];
  final diagnostics = DiagnosticsService();
  bool failRequest = false;
  bool failIdentifyOff = false;
  bool failStateRefresh = false;
  late final HubCameraControlService service;

  HubCamera? cameraFor(String id) => id == camera.cameraId ? camera : null;
}
