import 'dart:async';

import 'package:control_hub/hub_remote_controller_server_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('command failures keep details in diagnostics, not status text', () {
    final diagnostics = DiagnosticsService();
    final session = HubRemoteControllerServerSession(
      platform: _FakeRemoteControllerPlatform(),
      onCommand: (_) {},
      onChanged: () {},
      onStarted: () {},
      logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
    );

    session.setError(StateError('private command payload'));

    expect(session.error, 'A controller command could not be processed.');
    expect(session.error, isNot(contains('private command payload')));
    expect(
      diagnostics.events.map((event) => event.event),
      contains('controller.command_failed'),
    );
  });

  test(
    'starts once, forwards commands, and releases subscription on stop',
    () async {
      final platform = _FakeRemoteControllerPlatform();
      final commands = <String>[];
      var changed = 0;
      var started = 0;
      final session = HubRemoteControllerServerSession(
        platform: platform,
        onCommand: commands.add,
        onChanged: () => changed++,
        onStarted: () => started++,
      );

      final startResult = await session.start(hubId: 'hub-1', port: 7000);
      final alreadyStarted = await session.start(hubId: 'hub-1', port: 7000);
      expect(startResult, isA<ZynkoSuccess<ControllerServerInfo>>());
      expect(alreadyStarted, isA<ZynkoSuccess<ControllerServerInfo>>());
      platform.commandStream.add('switch');
      await Future<void>.delayed(Duration.zero);

      expect(platform.startCalls, 1);
      expect(platform.lastStart, {
        'hubId': 'hub-1',
        'name': 'Zynko Hub',
        'port': 7000,
      });
      expect(session.info?.port, 7000);
      expect(commands, ['switch']);
      expect(started, 1);

      await session.stop();
      platform.commandStream.add('ignored after cancel');
      await Future<void>.delayed(Duration.zero);
      expect(session.info, isNull);
      expect(platform.stopCalls, 1);
      expect(commands, ['switch']);
      expect(changed, greaterThanOrEqualTo(3));
      await platform.commandStream.close();
    },
  );

  test('reports command stream errors without stopping the endpoint', () async {
    final platform = _FakeRemoteControllerPlatform();
    final changed = <int>[];
    final session = HubRemoteControllerServerSession(
      platform: platform,
      onCommand: (_) {},
      onChanged: () => changed.add(changed.length),
      onStarted: () {},
    );
    final started = await session.start(hubId: 'hub-2');
    expect(started, isA<ZynkoSuccess<ControllerServerInfo>>());

    platform.commandStream.addError(StateError('command stream failed'));
    await Future<void>.delayed(Duration.zero);

    expect(session.error, 'The controller command stream was interrupted.');
    expect(session.info, isNotNull);
    expect(platform.stopCalls, 0);
    await session.stop();
    await platform.commandStream.close();
  });

  test(
    'cleans up transport after startup failure and stores a safe error',
    () async {
      final platform = _FakeRemoteControllerPlatform()..failStart = true;
      final session = HubRemoteControllerServerSession(
        platform: platform,
        onCommand: (_) {},
        onChanged: () {},
        onStarted: () {},
      );

      final result = await session.start(hubId: 'hub-3');

      expect(result, isA<ZynkoFailureResult<ControllerServerInfo>>());
      expect(
        (result as ZynkoFailureResult<ControllerServerInfo>).failure.code,
        'controller.server_start_failed',
      );
      expect(session.info, isNull);
      expect(session.isStarting, isFalse);
      expect(session.error, 'Could not start the controller endpoint.');
      expect(platform.stopCalls, 1);
      await platform.commandStream.close();
    },
  );

  test('stop failure is returned as a safe typed failure', () async {
    final platform = _FakeRemoteControllerPlatform()..failStop = true;
    final session = HubRemoteControllerServerSession(
      platform: platform,
      onCommand: (_) {},
      onChanged: () {},
      onStarted: () {},
    );

    final result = await session.stop();

    expect(result, isA<ZynkoFailureResult<void>>());
    expect(
      (result as ZynkoFailureResult<void>).failure.code,
      'controller.server_stop_failed',
    );
    expect(session.error, 'Could not stop the controller endpoint cleanly.');
  });
}

class _FakeRemoteControllerPlatform
    implements HubRemoteControllerServerPlatform {
  final StreamController<String> commandStream =
      StreamController<String>.broadcast();
  int startCalls = 0;
  int stopCalls = 0;
  bool failStart = false;
  bool failStop = false;
  Map<String, Object?>? lastStart;

  @override
  Future<ControllerServerInfo> start({
    required String hubId,
    required String name,
    required int port,
  }) async {
    startCalls++;
    lastStart = {'hubId': hubId, 'name': name, 'port': port};
    if (failStart) throw StateError('server start failed');
    return ControllerServerInfo(
      host: '127.0.0.1',
      port: port == 0 ? 8800 : port,
      pin: '123456',
      qrUri: 'zynko:controller',
      fingerprint: 'fp',
    );
  }

  @override
  Stream<String> commands() => commandStream.stream;

  @override
  Future<void> stop() async {
    stopCalls++;
    if (failStop) throw StateError('server stop failed');
  }
}
