import 'dart:convert';

import 'package:control_hub/hub_remote_controller_command_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('routes rights operations and preserves controller identity', () {
    final recorder = _RouterRecorder();
    final router = recorder.router;

    final results = [
      router.handle(_command('controller.rights.request', 'phone-a')),
      router.handle(_command('controller.rights.release', 'phone-b')),
      router.handle(_command('controller.rights.cancel', 'phone-c')),
    ];

    expect(recorder.requests, ['phone-a']);
    expect(recorder.releases, ['phone-b']);
    expect(recorder.cancellations, ['phone-c']);
    expect(recorder.handled, ['phone-a', 'phone-b', 'phone-c']);
    expect(recorder.errors, isEmpty);
    expect(results.every((result) => result is ZynkoSuccess<void>), isTrue);
  });

  test('decodes switch action fields and records rejected actions', () {
    final recorder = _RouterRecorder();
    final router = recorder.router;

    router
      ..handle(
        _command('controller.switch', 'remote', {
          'action': 'mix',
          'inputId': 'cam-2',
          'durationMs': 950,
        }),
      )
      ..handle(_command('controller.switch', 'remote', {'action': 'invalid'}));

    expect(recorder.switches, [
      {
        'action': 'mix',
        'controller': 'remote',
        'input': 'cam-2',
        'duration': 950.0,
        'fadeActive': true,
      },
      {
        'action': 'invalid',
        'controller': 'remote',
        'input': null,
        'duration': null,
        'fadeActive': true,
      },
    ]);
    expect(recorder.rejected, ['remote']);
    expect(recorder.handled, ['remote', 'remote']);
  });

  test('ignores incomplete identity and reports malformed JSON', () {
    final recorder = _RouterRecorder();

    final incomplete = recorder.router.handle(
      jsonEncode({'name': 'controller.switch'}),
    );
    final malformed = recorder.router.handle('{');

    expect(recorder.handled, isEmpty);
    expect(recorder.errors, hasLength(1));
    expect(recorder.errors.single, isA<FormatException>());
    expect(incomplete, isA<ZynkoSuccess<void>>());
    expect(malformed, isA<ZynkoFailureResult<void>>());
    expect(
      (malformed as ZynkoFailureResult<void>).failure.code,
      'controller.command_invalid',
    );
  });
}

String _command(
  String name,
  String controllerId, [
  Map<String, Object?> payload = const {},
]) => jsonEncode({
  'name': name,
  'controllerId': controllerId,
  'payload': payload,
});

class _RouterRecorder {
  final requests = <String>[];
  final releases = <String>[];
  final cancellations = <String>[];
  final rejected = <String>[];
  final handled = <String>[];
  final errors = <Object>[];
  final switches = <Map<String, Object?>>[];

  HubRemoteControllerCommandRouter get router =>
      HubRemoteControllerCommandRouter(
        requestRights: requests.add,
        releaseRights: releases.add,
        cancelRightsRequest: (id) {
          cancellations.add(id);
          return false;
        },
        switchAction:
            ({
              required action,
              required controllerId,
              inputId,
              durationMs,
              required fadeActive,
            }) {
              switches.add({
                'action': action,
                'controller': controllerId,
                'input': inputId,
                'duration': durationMs,
                'fadeActive': fadeActive,
              });
              return action != 'invalid';
            },
        recordRejectedSwitch: rejected.add,
        onCommandHandled: handled.add,
        onError: errors.add,
      );
}
