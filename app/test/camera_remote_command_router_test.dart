import 'dart:convert';

import 'package:camera_app/camera_remote_command_router.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps lock and profile commands to camera control patches', () async {
    final controls = <Map<String, dynamic>>[];
    final errors = <Object>[];
    final router = CameraRemoteCommandRouter(
      isActive: () => true,
      applyControls: (value) async => controls.add(value),
      applyTally: (_) async {},
      setIdentify: (_) async {},
      setClockOffset: (_) async {},
      applyFormat: (_, _, _) async {},
      installLut: (_) async {},
      applyLut: (_) async {},
      applyOutput: (_) async {},
      onError: (_, error) async => errors.add(error),
    );

    await router.handle(
      jsonEncode({
        'name': 'camera.lock',
        'payload': {'lock': 'white_balance', 'on': true},
      }),
    );
    await router.handle(
      jsonEncode({
        'name': 'profile.apply',
        'payload': {
          'fields': {'iso': 400, 'shutter_speed': 120},
        },
      }),
    );

    expect(controls, [
      {'white_balance_mode': 'locked'},
      {'iso': 400, 'shutter_speed': 120},
    ]);
    expect(errors, isEmpty);
  });

  test('reports malformed format commands and honors inactive state', () async {
    final errors = <String>[];
    var formatCalls = 0;
    var active = true;
    final router = CameraRemoteCommandRouter(
      isActive: () => active,
      applyControls: (_) async {},
      applyTally: (_) async {},
      setIdentify: (_) async {},
      setClockOffset: (_) async {},
      applyFormat: (_, _, _) async => formatCalls++,
      installLut: (_) async {},
      applyLut: (_) async {},
      applyOutput: (_) async {},
      onError: (name, error) async => errors.add('$name:$error'),
    );

    await router.handle('{"name":"format.set","payload":{"w":1280,"h":720}}');
    active = false;
    await router.handle(
      '{"name":"format.set","payload":{"w":1280,"h":720,"fps":30}}',
    );

    expect(errors, hasLength(1));
    expect(errors.single, startsWith('format.set:FormatException'));
    expect(formatCalls, 0);
  });

  test(
    'rejects fractional and invalid format values without applying them',
    () async {
      final errors = <Object>[];
      final formats = <(int, int, int)>[];
      final router = CameraRemoteCommandRouter(
        isActive: () => true,
        applyControls: (_) async {},
        applyTally: (_) async {},
        setIdentify: (_) async {},
        setClockOffset: (_) async {},
        applyFormat: (width, height, fps) async =>
            formats.add((width, height, fps)),
        installLut: (_) async {},
        applyLut: (_) async {},
        applyOutput: (_) async {},
        onError: (_, error) async => errors.add(error),
      );

      for (final payload in [
        {'w': 1920, 'h': 1080, 'fps': 29.97},
        {'w': 0, 'h': 1080, 'fps': 30},
        {'w': '1920', 'h': 1080, 'fps': 30},
        {'w': 0x80000000, 'h': 1080, 'fps': 30},
      ]) {
        await router.handle(
          jsonEncode({'name': 'format.set', 'payload': payload}),
        );
      }
      await router.handle(
        jsonEncode({
          'name': 'format.set',
          'payload': {'w': 1920.0, 'h': 1080, 'fps': 30.0},
        }),
      );

      expect(errors, hasLength(4));
      expect(errors, everyElement(isA<FormatException>()));
      expect(formats, [(1920, 1080, 30)]);
    },
  );
}
