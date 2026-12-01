import 'package:camera_app/controller_mode_platform.dart';
import 'package:camera_app/controller_mode_request_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _RequestPlatform implements ControllerModePlatform {
  Object? failure;
  String response = '{"ok":true}';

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
  }) async {
    if (failure case final error?) throw error;
    return response;
  }
}

void main() {
  test('returns the platform response on success', () async {
    final session = ControllerModeRequestSession(platform: _RequestPlatform());

    final result = await session.request(
      handle: BigInt.one,
      name: 'controller.state.get',
      payloadJson: '{}',
    );

    expect(result, isA<ZynkoSuccess<String>>());
    expect((result as ZynkoSuccess<String>).value, '{"ok":true}');
  });

  test('logs transport details and returns a safe typed failure', () async {
    final diagnostics = DiagnosticsService();
    final platform = _RequestPlatform()..failure = StateError('token leaked');
    final session = ControllerModeRequestSession(
      platform: platform,
      diagnostics: diagnostics,
    );

    final result = await session.request(
      handle: BigInt.one,
      name: 'controller.state.get',
      payloadJson: '{}',
    );

    expect(result, isA<ZynkoFailureResult<String>>());
    final failure = (result as ZynkoFailureResult<String>).failure;
    expect(failure.code, 'controller.request_failed');
    expect(failure.message, 'The Hub request could not be completed.');
    expect(diagnostics.events.single.event, 'controller.request_failed');
    expect(diagnostics.events.single.fields['request'], 'controller.state.get');
  });
}
