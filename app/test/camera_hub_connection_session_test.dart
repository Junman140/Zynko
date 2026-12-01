import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

import 'package:camera_app/camera_hub_connection_session.dart';

void main() {
  group('CameraHubConnectionSession', () {
    test('starts once, forwards commands, and cleans up on stop', () async {
      final platform = _ConnectionPlatform();
      final commands = <String>[];
      final errors = <Object>[];
      final commandReceived = Completer<void>();
      final streamErrorReceived = Completer<void>();
      var healthCalls = 0;
      var changes = 0;
      final session = CameraHubConnectionSession(
        connectionPlatform: platform,
        onCommand: (command) {
          commands.add(command);
          commandReceived.complete();
        },
        onCommandError: (error) {
          errors.add(error);
          streamErrorReceived.complete();
        },
        publishHealth: () async => healthCalls++,
        onChanged: () => changes++,
      );

      final first = await session.start(
        cameraId: 'camera-1',
        name: 'Phone',
        platform: 'android',
        model: 'Pixel',
        capabilitiesJson: '{}',
        stateJson: '{}',
      );
      final second = await session.start(
        cameraId: 'ignored',
        name: 'Ignored',
        platform: 'ios',
        model: 'Ignored',
        capabilitiesJson: '[]',
        stateJson: '[]',
      );
      platform.commandController.add('{"name":"camera.set"}');
      await commandReceived.future;
      platform.commandController.addError(StateError('link lost'));
      await streamErrorReceived.future;

      expect(second, same(first));
      expect(platform.startCalls, 1);
      expect(platform.cameraId, 'camera-1');
      expect(commands, ['{"name":"camera.set"}']);
      expect(errors.single, isA<StateError>());
      expect(session.info, first);

      await session.stop();
      expect(platform.stopCalls, 1);
      expect(session.info, isNull);
      expect(changes, 2);
      expect(healthCalls, 0);
      await platform.commandController.close();
      session.dispose();
    });

    test(
      'failed startup attempts to stop a partially opened endpoint',
      () async {
        final platform = _ConnectionPlatform()..failStart = true;
        final session = CameraHubConnectionSession(
          connectionPlatform: platform,
          onCommand: (_) {},
          onCommandError: (_) {},
          publishHealth: () async {},
        );

        await expectLater(
          session.start(
            cameraId: 'camera-1',
            name: 'Phone',
            platform: 'ios',
            model: 'Phone',
            capabilitiesJson: '{}',
            stateJson: '{}',
          ),
          throwsStateError,
        );

        expect(platform.stopCalls, 1);
        expect(session.info, isNull);
        await platform.commandController.close();
        session.dispose();
      },
    );
  });
}

class _ConnectionPlatform implements CameraHubConnectionPlatform {
  final StreamController<String> commandController =
      StreamController<String>.broadcast();
  var startCalls = 0;
  var stopCalls = 0;
  var failStart = false;
  String? cameraId;

  @override
  Future<CameraServerInfo> start({
    required String cameraId,
    required String name,
    required String platform,
    required String model,
    required String capabilitiesJson,
    required String stateJson,
    required int port,
  }) async {
    startCalls++;
    this.cameraId = cameraId;
    if (failStart) throw StateError('partial startup failure');
    return const CameraServerInfo(
      host: '127.0.0.1',
      port: 9471,
      pin: '123456',
      qrUri: 'zynko://camera',
      secure: true,
      fingerprint: 'abc',
    );
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Stream<String> commands() => commandController.stream;
}
