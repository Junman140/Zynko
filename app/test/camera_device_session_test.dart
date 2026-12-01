import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:camera_app/camera_device_session.dart';
import 'package:camera_app/camera_shell_platform.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  group('CameraDeviceSession', () {
    test('normalizes capabilities and derives inventory metadata', () async {
      final platform = _DevicePlatform()
        ..inventory = {
          'hardware_label': 'Pixel main camera',
          'capabilities': {
            'lenses': [
              {'id': 'wide'},
            ],
          },
          'active_preview_format': {
            'w': 1920,
            'h': 1080,
            'fps': 30,
            'rotation_degrees': 90,
          },
        };
      final session = CameraDeviceSession(
        platform: platform,
        normalizeCapabilities: (value) => value,
        initialState: (_) => '{"iso":100}',
      );

      final result = await session.loadCapabilities();
      final snapshot = result.fold(
        success: (value) => value,
        failure: (failure) => fail('Unexpected failure: ${failure.code}'),
      );

      expect(snapshot.hardwareLabel, 'Pixel main camera');
      expect(snapshot.capabilities['lenses'], hasLength(1));
      expect(snapshot.initialStateJson, '{"iso":100}');
      expect(snapshot.activePreviewFormat, {
        'w': 1920,
        'h': 1080,
        'fps': 30,
        'rotation_degrees': 90,
      });
      await session.dispose();
    });

    test(
      'owns a single state subscription and cancels it on dispose',
      () async {
        final controller = StreamController<String>.broadcast();
        final session = CameraDeviceSession(
          platform: _DevicePlatform(),
          stateStream: controller.stream,
        );
        final states = <String>[];
        final firstState = Completer<void>();
        session.subscribeState(
          onState: (state) {
            states.add(state);
            firstState.complete();
          },
          onError: (error) => fail('Unexpected stream error: $error'),
        );
        session.subscribeState(
          onState: states.add,
          onError: (error) => fail('Unexpected stream error: $error'),
        );
        controller.add('{"tally":"program"}');
        await firstState.future;
        await session.dispose();
        controller.add('{"tally":"off"}');
        await Future<void>.delayed(Duration.zero);

        expect(states, ['{"tally":"program"}']);
        await controller.close();
      },
    );

    test(
      'returns a typed failure for an invalid native capability payload',
      () async {
        final diagnostics = DiagnosticsService();
        final session = CameraDeviceSession(
          platform: _DevicePlatform()..inventory = {'capabilities': []},
          diagnostics: diagnostics,
        );
        final result = await session.loadCapabilities();

        expect(result, isA<ZynkoFailureResult<CameraDeviceSnapshot>>());
        expect(
          (result as ZynkoFailureResult<CameraDeviceSnapshot>).failure.code,
          'camera.capabilities_load_failed',
        );
        expect(
          diagnostics.events.single.event,
          'camera.capabilities_load_failed',
        );
        await session.dispose();
      },
    );
  });
}

class _DevicePlatform implements CameraShellPlatform {
  Map<String, dynamic> inventory = const {};

  @override
  bool get supportsCapabilities => true;
  @override
  bool get supportsLut => true;
  @override
  bool get supportsAudio => true;
  @override
  bool get supportsNdi => true;

  @override
  Future<Map<String, dynamic>> getCapabilities() async => inventory;

  @override
  void noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
