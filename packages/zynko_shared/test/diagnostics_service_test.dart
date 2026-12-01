import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zynko-diagnostics');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('persists redacted JSONL records under the support directory', () async {
    final diagnostics = DiagnosticsService();
    await diagnostics.initializePersistentLogs(supportDirectory: directory);

    diagnostics.record(
      level: Level.WARNING,
      event: 'camera.pair_failed',
      fields: {
        'cameraId': 'cam-1',
        'accessToken': 'private-token',
        'nested': {'pairingCode': '123456'},
      },
    );
    await diagnostics.flush();

    final logFile = File(
      '${directory.path}${Platform.pathSeparator}zynko${Platform.pathSeparator}logs${Platform.pathSeparator}diagnostics.jsonl',
    );
    final contents = await logFile.readAsString();
    expect(contents, contains('camera.pair_failed'));
    expect(contents, contains('[REDACTED]'));
    expect(contents, isNot(contains('private-token')));
    expect(contents, isNot(contains('123456')));
  });

  test('rotates old JSONL files within the configured retention count', () async {
    final diagnostics = DiagnosticsService(
      maxLogBytes: 120,
      rotatedLogCount: 1,
    );
    await diagnostics.initializePersistentLogs(supportDirectory: directory);

    for (var index = 0; index < 4; index++) {
      diagnostics.record(
        level: Level.INFO,
        event: 'event-$index',
        fields: {'details': 'x' * 100},
      );
    }
    await diagnostics.flush();

    final logDirectory = Directory(
      '${directory.path}${Platform.pathSeparator}zynko${Platform.pathSeparator}logs',
    );
    final files = await logDirectory.list().toList();
    expect(
      files.whereType<File>().map((file) => file.uri.pathSegments.last).toSet(),
      {'diagnostics.jsonl', 'diagnostics.jsonl.1'},
    );
    expect(
      await File(
        '${logDirectory.path}${Platform.pathSeparator}diagnostics.jsonl.1',
      ).exists(),
      isTrue,
    );
  });

  test('keeps the in-memory event ring bounded', () {
    final diagnostics = DiagnosticsService(capacity: 2);

    for (var index = 0; index < 3; index++) {
      diagnostics.record(level: Level.INFO, event: 'event-$index');
    }

    expect(diagnostics.events.map((event) => event.event), [
      'event-1',
      'event-2',
    ]);
  });
}
