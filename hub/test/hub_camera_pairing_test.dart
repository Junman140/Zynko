import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_camera_pairing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test(
    'pairing rejects protocol mismatch without making network calls',
    () async {
      var pairCalls = 0;
      final service = HubCameraPairingService(
        pairOverride: (url, hubId, pin) async {
          pairCalls++;
          return const PairingResult(
            token: 'token',
            fingerprint: 'fingerprint',
          );
        },
        connectOverride: (url, token) async => BigInt.one,
      );

      final result = await service.pair(
        camera: _camera(proto: 3),
        pin: '123456',
        hubId: 'hub-a',
        protocolVersion: 2,
      );

      expect(result.protocolMismatch, isTrue);
      expect(result.failure?.code, 'camera.protocol_mismatch');
      expect(result.error, contains('Protocol mismatch'));
      expect(pairCalls, 0);
    },
  );

  test(
    'pairing uses secure endpoint and connects with issued identity',
    () async {
      String? pairUrl;
      String? usedHubId;
      String? usedPin;
      String? connectUrl;
      String? connectToken;
      final service = HubCameraPairingService(
        pairOverride: (url, hubId, pin) async {
          pairUrl = url;
          usedHubId = hubId;
          usedPin = pin;
          return const PairingResult(
            token: 'issued-token',
            fingerprint: 'issued-fingerprint',
          );
        },
        connectOverride: (url, token) async {
          connectUrl = url;
          connectToken = token;
          return BigInt.from(37);
        },
      );

      final result = await service.pair(
        camera: _camera(secure: true, fingerprint: 'pinned-fingerprint'),
        pin: '654321',
        hubId: 'hub-secure',
        protocolVersion: 2,
      );

      expect(pairUrl, 'wss://192.0.2.20:9400/v1');
      expect(connectUrl, pairUrl);
      expect(usedHubId, 'hub-secure');
      expect(usedPin, '654321');
      expect(connectToken, 'issued-token');
      expect(result.handle, BigInt.from(37));
      expect(result.token, 'issued-token');
      expect(result.fingerprint, 'issued-fingerprint');
      expect(result.error, isNull);
    },
  );

  test(
    'pairing returns safe typed failures and logs the underlying error',
    () async {
      final diagnostics = DiagnosticsService();
      final service = HubCameraPairingService(
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test.pairing'),
        pairOverride: (url, hubId, pin) async =>
            throw StateError('PIN was rejected'),
        connectOverride: (url, token) async => BigInt.one,
      );

      final result = await service.pair(
        camera: _camera(),
        pin: '000000',
        hubId: 'hub-a',
        protocolVersion: 2,
      );

      expect(result.handle, isNull);
      expect(result.failure?.code, 'camera.pair_failed');
      expect(
        result.error,
        'Could not pair with this camera. Check its PIN and network.',
      );
      expect(result.error, isNot(contains('PIN was rejected')));
      expect(result.protocolMismatch, isFalse);
      expect(diagnostics.events.single.event, 'camera.pair_failed');
      expect(diagnostics.events.single.fields['cameraId'], 'pairing-camera');
    },
  );
}

HubCamera _camera({int proto = 1, bool secure = false, String? fingerprint}) =>
    HubCamera(
      cameraId: 'pairing-camera',
      name: 'Pairing camera',
      host: '192.0.2.20',
      port: 9400,
      source: 'manual',
      model: 'test',
      platform: 'android',
      proto: proto,
      paired: false,
      secure: secure,
      fingerprint: fingerprint,
    );
