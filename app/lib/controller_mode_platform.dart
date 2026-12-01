import 'package:zynko_core/zynko_core.dart';

abstract interface class ControllerModePlatform {
  Future<PairingResult> pair({
    required String url,
    required String hubId,
    required String pin,
    required String pinnedFingerprint,
  });

  Future<BigInt> connect({
    required String url,
    required String token,
    required String pinnedFingerprint,
  });

  Future<void> disconnect(BigInt handle);
  Stream<HubEvent> events(BigInt handle);
  Future<String> request({
    required BigInt handle,
    required String name,
    required String payloadJson,
  });
}

class ZynkoControllerModePlatform implements ControllerModePlatform {
  const ZynkoControllerModePlatform();

  @override
  Future<PairingResult> pair({
    required String url,
    required String hubId,
    required String pin,
    required String pinnedFingerprint,
  }) => pairCamera(
    url: url,
    hubId: hubId,
    pin: pin,
    pinnedFingerprint: pinnedFingerprint,
  );

  @override
  Future<BigInt> connect({
    required String url,
    required String token,
    required String pinnedFingerprint,
  }) => connectCamera(
    url: url,
    token: token,
    pinnedFingerprint: pinnedFingerprint,
  );

  @override
  Future<void> disconnect(BigInt handle) => disconnectCamera(handle: handle);

  @override
  Stream<HubEvent> events(BigInt handle) =>
      subscribeCameraEvents(handle: handle);

  @override
  Future<String> request({
    required BigInt handle,
    required String name,
    required String payloadJson,
  }) => cameraRequest(handle: handle, name: name, payloadJson: payloadJson);
}
