import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';

typedef HubPairCamera = Future<PairingResult> Function(
  String url,
  String hubId,
  String pin,
);
typedef HubConnectCamera = Future<BigInt> Function(String url, String token);
typedef HubConnectCameraWithIdentity = Future<BigInt> Function(
  String url,
  String token,
  String fingerprint,
);

class HubCameraPairingResult {
  const HubCameraPairingResult._({
    this.handle,
    this.token,
    this.fingerprint,
    this.failure,
    this.protocolMismatch = false,
  });

  const HubCameraPairingResult.connected({
    required BigInt handle,
    required String token,
    required String fingerprint,
  }) : this._(handle: handle, token: token, fingerprint: fingerprint);

  const HubCameraPairingResult.failed(ZynkoFailure failure)
    : this._(failure: failure);

  HubCameraPairingResult.incompatible({
    required int hubProtocol,
    required int cameraProtocol,
  }) : this._(
         failure: ZynkoFailure(
           code: 'camera.protocol_mismatch',
           message:
               'Protocol mismatch: hub v$hubProtocol cannot pair with camera v$cameraProtocol. Update the camera or hub.',
         ),
         protocolMismatch: true,
       );

  final BigInt? handle;
  final String? token;
  final String? fingerprint;
  final ZynkoFailure? failure;
  String? get error => failure?.message;
  final bool protocolMismatch;
}

/// Runs the protocol check, PIN exchange, and authenticated link handshake.
class HubCameraPairingService {
  const HubCameraPairingService({
    this.pairOverride,
    this.connectOverride,
    this.connectWithIdentity,
    this.logger,
  });

  final HubPairCamera? pairOverride;
  final HubConnectCamera? connectOverride;
  final HubConnectCameraWithIdentity? connectWithIdentity;
  final ZynkoLogger? logger;

  Future<HubCameraPairingResult> pair({
    required HubCamera camera,
    required String pin,
    required String hubId,
    required int protocolVersion,
  }) async {
    if (!camera.isProtocolCompatible(protocolVersion)) {
      return HubCameraPairingResult.incompatible(
        hubProtocol: protocolVersion,
        cameraProtocol: camera.proto,
      );
    }

    final url =
        '${camera.secure ? 'wss' : 'ws'}://${camera.host}:${camera.port}/v1';
    try {
      final credentials = pairOverride != null
          ? await pairOverride!(url, hubId, pin)
          : await pairCamera(
              url: url,
              hubId: hubId,
              pin: pin,
              pinnedFingerprint: camera.fingerprint,
            );
      final handle = connectWithIdentity != null
          ? await connectWithIdentity!(
              url,
              credentials.token,
              credentials.fingerprint,
            )
          : connectOverride != null
          ? await connectOverride!(url, credentials.token)
          : await connectCamera(
              url: url,
              token: credentials.token,
              pinnedFingerprint: credentials.fingerprint,
            );
      return HubCameraPairingResult.connected(
        handle: handle,
        token: credentials.token,
        fingerprint: credentials.fingerprint,
      );
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.pair_failed',
        fields: {'cameraId': camera.cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      return const HubCameraPairingResult.failed(
        ZynkoFailure(
          code: 'camera.pair_failed',
          message:
              'Could not pair with this camera. Check its PIN and network.',
        ),
      );
    }
  }
}
