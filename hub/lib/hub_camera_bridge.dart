import 'dart:typed_data';

import 'package:zynko_core/zynko_core.dart';

typedef HubBridgeConnectOverride = Future<BigInt> Function(
  String url,
  String token,
);
typedef HubBridgeDisconnectOverride = Future<void> Function(BigInt handle);
typedef HubBridgeRequestOverride = Future<String> Function(
  BigInt handle,
  String name,
  String payloadJson,
);
typedef HubBridgeEventStreamOverride = Stream<HubEvent> Function(BigInt handle);
typedef HubBridgeBinaryOverride = Future<void> Function(
  BigInt handle,
  Uint8List bytes,
);

/// Boundary between hub camera orchestration and generated/native bridge calls.
/// Tests can replace the whole bridge with an in-memory implementation.
abstract interface class HubCameraBridge {
  Future<BigInt> connect({
    required String url,
    required String token,
    String? pinnedFingerprint,
  });

  Future<void> disconnect(BigInt handle);

  Stream<HubEvent>? subscribeEvents(BigInt handle);

  Future<String> request(BigInt handle, String name, String payloadJson);

  Future<void> sendBinary(BigInt handle, Uint8List bytes);

  bool get shouldRequestStateWithoutEvents;

  bool get shouldSynchronizeClock;
}

/// Production adapter for the generated Rust bridge, with function overrides
/// retained so existing focused tests can migrate to [HubCameraBridge] safely.
class NativeHubCameraBridge implements HubCameraBridge {
  const NativeHubCameraBridge({
    this.connectOverride,
    this.disconnectOverride,
    this.requestOverride,
    this.eventStreamOverride,
    this.binaryOverride,
  });

  final HubBridgeConnectOverride? connectOverride;
  final HubBridgeDisconnectOverride? disconnectOverride;
  final HubBridgeRequestOverride? requestOverride;
  final HubBridgeEventStreamOverride? eventStreamOverride;
  final HubBridgeBinaryOverride? binaryOverride;

  @override
  bool get shouldRequestStateWithoutEvents => connectOverride == null;

  @override
  bool get shouldSynchronizeClock =>
      connectOverride == null && requestOverride == null;

  @override
  Future<BigInt> connect({
    required String url,
    required String token,
    String? pinnedFingerprint,
  }) => connectOverride != null
      ? connectOverride!(url, token)
      : connectCamera(
          url: url,
          token: token,
          pinnedFingerprint: pinnedFingerprint,
        );

  @override
  Future<void> disconnect(BigInt handle) => disconnectOverride != null
      ? disconnectOverride!(handle)
      : disconnectCamera(handle: handle);

  @override
  Stream<HubEvent>? subscribeEvents(BigInt handle) =>
      eventStreamOverride?.call(handle) ??
      (connectOverride == null ? subscribeCameraEvents(handle: handle) : null);

  @override
  Future<String> request(BigInt handle, String name, String payloadJson) =>
      requestOverride != null
      ? requestOverride!(handle, name, payloadJson)
      : cameraRequest(handle: handle, name: name, payloadJson: payloadJson);

  @override
  Future<void> sendBinary(BigInt handle, Uint8List bytes) =>
      binaryOverride != null
      ? binaryOverride!(handle, bytes)
      : sendCameraBinary(handle: handle, data: bytes);
}
