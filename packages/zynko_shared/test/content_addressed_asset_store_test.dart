import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  late Directory directory;
  late ContentAddressedAssetStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zynko-shared-assets');
    store = ContentAddressedAssetStore(directory, extension: 'cube');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('stores and verifies immutable content by SHA-256', () async {
    final bytes = Uint8List.fromList('LUT_3D_SIZE 2'.codeUnits);

    final hash = await store.save(bytes);

    expect(ContentAddressedAssetStore.isSha256(hash), isTrue);
    expect(await store.load(hash), bytes);
    expect(await directory.list().length, 1);
  });

  test('rejects malformed hashes and detects modified content', () async {
    expect(await store.load('../not-a-hash'), isNull);

    final hash = 'a' * 64;
    await File('${directory.path}${Platform.pathSeparator}$hash.cube')
        .writeAsString('tampered');

    expect(await store.load(hash), isNull);
  });

  test(
    'repairs a corrupted file when its original content is saved again',
    () async {
      final bytes = Uint8List.fromList('original'.codeUnits);
      final hash = await store.save(bytes);
      final file = File('${directory.path}${Platform.pathSeparator}$hash.cube');
      await file.writeAsString('corrupted');

      expect(await store.save(bytes), hash);
      expect(await store.load(hash), bytes);
    },
  );

  test('rejects extensions that could escape the asset directory', () {
    expect(
      () => ContentAddressedAssetStore(directory, extension: '../escape'),
      throwsArgumentError,
    );
  });

  test('Result keeps expected failures typed and display safe', () {
    const ZynkoResult<int> success = ZynkoResult<int>.success(7);
    const ZynkoResult<int> failure = ZynkoResult<int>.failure(
      ZynkoFailure(code: 'asset_unavailable', message: 'Look could not load.'),
    );

    expect(success.fold(success: (value) => value, failure: (_) => -1), 7);
    expect(
      failure.fold(success: (_) => 'ok', failure: (issue) => issue.code),
      'asset_unavailable',
    );
  });

  test(
    'diagnostics redact secrets and retain only the configured ring size',
    () {
      final diagnostics = DiagnosticsService(capacity: 2);
      final correlationId = diagnostics.newCorrelationId();

      diagnostics.record(
        level: Level.INFO,
        event: 'camera.connected',
        correlationId: correlationId,
        fields: {
          'cameraId': 'cam-1',
          'token': 'should-not-escape',
          'nested': {'pin': '123456', 'status': 'connected'},
        },
      );
      final redactedExport = diagnostics.exportJsonLines();
      expect(redactedExport, isNot(contains('should-not-escape')));
      expect(redactedExport, isNot(contains('123456')));
      expect(redactedExport, contains('[REDACTED]'));
      diagnostics.record(level: Level.WARNING, event: 'warning');
      diagnostics.record(level: Level.INFO, event: 'newest');

      expect(diagnostics.events, hasLength(2));
      expect(diagnostics.events.first.event, 'warning');
    },
  );

  test('support bundle versions and recursively redacts context', () {
    final diagnostics = DiagnosticsService();
    diagnostics.record(
      level: Level.WARNING,
      event: 'camera.connected',
      fields: {'token': 'event-token', 'status': 'connected'},
    );

    final bundle = jsonDecode(
      diagnostics.exportSupportBundle(
        product: 'Zynko Camera',
        appVersion: '1.0.0+1',
        platform: 'android',
        protocolVersion: 1,
        exportedAt: DateTime.utc(2026, 11, 27),
        deviceInfo: {'model': 'Test phone', 'serialNumber': 'device-serial'},
        configuration: {
          'ndi': {'enabled': true, 'pairingCode': '493821'},
          'network': {'ssid': 'studio-wifi'},
        },
      ),
    ) as Map<String, dynamic>;

    expect(bundle['schemaVersion'], 1);
    expect(bundle['product'], 'Zynko Camera');
    expect(bundle['protocolVersion'], 1);
    expect(bundle['diagnostics'], hasLength(1));
    final encoded = jsonEncode(bundle);
    for (final secret in [
      'event-token',
      'device-serial',
      '493821',
      'studio-wifi',
    ]) {
      expect(encoded, isNot(contains(secret)));
    }
    expect(encoded, contains('[REDACTED]'));
  });

  test('structured logger stores a redacted event in diagnostics', () {
    final diagnostics = DiagnosticsService();
    final logger = ZynkoLogger(
      diagnostics: diagnostics,
      name: 'test',
      logger: Logger.detached('test'),
    );

    logger.log(
      Level.SEVERE,
      'camera.request_failed',
      fields: {'cameraId': 'cam-1', 'authorization': 'secret-header'},
      error: StateError('failure detail'),
    );

    expect(diagnostics.events.single.event, 'camera.request_failed');
    expect(diagnostics.events.single.fields['authorization'], '[REDACTED]');
    expect(diagnostics.events.single.fields['errorType'], 'StateError');
  });
}
