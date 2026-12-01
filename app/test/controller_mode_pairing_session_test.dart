import 'package:camera_app/controller_mode_pairing_session.dart';
import 'package:camera_app/controller_mode_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _PairingPlatform implements ControllerModePlatform {
  Object? failure;

  @override
  Future<PairingResult> pair({
    required String url,
    required String hubId,
    required String pin,
    required String pinnedFingerprint,
  }) async {
    if (failure case final error?) throw error;
    return PairingResult(token: 'issued-token', fingerprint: pinnedFingerprint);
  }

  @override
  Future<BigInt> connect({
    required String url,
    required String token,
    required String pinnedFingerprint,
  }) => throw UnimplementedError();

  @override
  Future<void> disconnect(BigInt handle) => throw UnimplementedError();

  @override
  Stream<HubEvent> events(BigInt handle) => const Stream.empty();

  @override
  Future<String> request({
    required BigInt handle,
    required String name,
    required String payloadJson,
  }) => throw UnimplementedError();
}

void main() {
  test('returns the pairing result on success', () async {
    final session = ControllerModePairingSession(platform: _PairingPlatform());

    final result = await session.pair(
      url: 'wss://hub/v1',
      hubId: 'controller-id',
      pin: '123456',
      pinnedFingerprint: 'a' * 64,
    );

    expect(result, isA<ZynkoSuccess<PairingResult>>());
    expect((result as ZynkoSuccess<PairingResult>).value.token, 'issued-token');
  });

  test('logs pairing failures and provides a safe message', () async {
    final diagnostics = DiagnosticsService();
    final platform = _PairingPlatform()..failure = StateError('private detail');
    final session = ControllerModePairingSession(
      platform: platform,
      diagnostics: diagnostics,
    );

    final result = await session.pair(
      url: 'wss://hub/v1',
      hubId: 'controller-id',
      pin: '123456',
      pinnedFingerprint: 'a' * 64,
    );

    expect(result, isA<ZynkoFailureResult<PairingResult>>());
    final failure = (result as ZynkoFailureResult<PairingResult>).failure;
    expect(failure.code, 'controller.pair_failed');
    expect(
      failure.message,
      'Could not pair with the Hub. Check the address and PIN.',
    );
    expect(diagnostics.events.single.event, 'controller.pair_failed');
  });
}
