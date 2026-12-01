import 'dart:async';

import 'package:camera_app/controller_link_session.dart';
import 'package:camera_app/controller_mode_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _FakePlatform implements ControllerModePlatform {
  final eventsController = StreamController<HubEvent>.broadcast();
  BigInt nextHandle = BigInt.from(12);
  Object? connectError;
  Object? disconnectError;
  final disconnected = <BigInt>[];

  @override
  Future<PairingResult> pair({
    required String url,
    required String hubId,
    required String pin,
    required String pinnedFingerprint,
  }) => throw UnimplementedError();

  @override
  Future<BigInt> connect({
    required String url,
    required String token,
    required String pinnedFingerprint,
  }) async {
    if (connectError case final error?) throw error;
    return nextHandle;
  }

  @override
  Future<void> disconnect(BigInt handle) async {
    disconnected.add(handle);
    if (disconnectError case final error?) throw error;
  }

  @override
  Stream<HubEvent> events(BigInt handle) => eventsController.stream;

  @override
  Future<String> request({
    required BigInt handle,
    required String name,
    required String payloadJson,
  }) => throw UnimplementedError();
}

void main() {
  test('connect owns the handle and disconnect releases it', () async {
    final platform = _FakePlatform();
    var eventErrors = 0;
    final session = ControllerLinkSession(
      platform: platform,
      onEvent: (_) {},
      onEventError: (_) => eventErrors++,
    );

    final result = await session.connect(
      url: 'wss://hub/v1',
      token: 'secret',
      pinnedFingerprint: 'a' * 64,
    );

    expect(result, isA<ZynkoSuccess<BigInt>>());
    expect(session.handle, BigInt.from(12));
    await session.dispose();
    expect(session.handle, isNull);
    expect(platform.disconnected, [BigInt.from(12)]);
    expect(eventErrors, 0);
    await platform.eventsController.close();
  });

  test('connect failure is typed, safe, and logged', () async {
    final platform = _FakePlatform()
      ..connectError = StateError('private detail');
    final diagnostics = DiagnosticsService();
    final session = ControllerLinkSession(
      platform: platform,
      diagnostics: diagnostics,
      onEvent: (_) {},
      onEventError: (_) {},
    );

    final result = await session.connect(
      url: 'wss://hub/v1',
      token: 'secret',
      pinnedFingerprint: 'a' * 64,
    );

    expect(result, isA<ZynkoFailureResult<BigInt>>());
    final failure = (result as ZynkoFailureResult<BigInt>).failure;
    expect(failure.code, 'controller.link_connect_failed');
    expect(failure.message, 'Could not connect to the Hub.');
    expect(diagnostics.events.single.event, 'controller.link_connect_failed');
    expect(session.handle, isNull);
    await platform.eventsController.close();
  });

  test('disconnect failure is typed and clears the owned handle', () async {
    final platform = _FakePlatform()
      ..disconnectError = StateError('private detail');
    final diagnostics = DiagnosticsService();
    final session = ControllerLinkSession(
      platform: platform,
      diagnostics: diagnostics,
      onEvent: (_) {},
      onEventError: (_) {},
    );
    await session.connect(
      url: 'wss://hub/v1',
      token: 'secret',
      pinnedFingerprint: 'a' * 64,
    );

    final result = await session.disconnect();

    expect(result, isA<ZynkoFailureResult<void>>());
    final failure = (result as ZynkoFailureResult<void>).failure;
    expect(failure.code, 'controller.link_disconnect_failed');
    expect(failure.message, 'The Hub connection could not be closed cleanly.');
    expect(session.handle, isNull);
    expect(
      diagnostics.events.single.event,
      'controller.link_disconnect_failed',
    );
    await platform.eventsController.close();
  });
}
