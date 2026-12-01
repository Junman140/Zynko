import 'dart:async';
import 'dart:typed_data';

import 'package:control_hub/hub_camera_bridge.dart';
import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

void main() {
  test(
    'controller uses the injected bridge for connect and disconnect',
    () async {
      final bridge = _FakeHubCameraBridge();
      final controller = HubController(
        protocolVersionOverride: 1,
        cameraBridge: bridge,
        credentialStore: MemoryHubCredentialStore(),
      );
      controller.addManual(
        'camera-a',
        '10.0.0.8',
        9100,
        secure: true,
        fingerprint: 'a' * 64,
      );

      await controller.connect('camera-a', token: 'test-token');
      expect(bridge.connectedUrl, 'wss://10.0.0.8:9100/v1');
      expect(bridge.connectedFingerprint, 'a' * 64);
      expect(controller.cameraList.single.linkHandle, BigInt.from(700));

      await controller.disconnect('camera-a');
      expect(bridge.disconnectedHandles, [BigInt.from(700)]);
      expect(controller.cameraList.single.linkHandle, isNull);
      controller.dispose();
    },
  );

  test(
    'pairing reuses the injected bridge with the issued fingerprint',
    () async {
      final bridge = _FakeHubCameraBridge();
      final controller = HubController(
        protocolVersionOverride: 1,
        cameraBridge: bridge,
        credentialStore: MemoryHubCredentialStore(),
        pairOverride: (_, _, _) async =>
            PairingResult(token: 'issued-token', fingerprint: 'b' * 64),
      );
      controller.addManual('camera-b', '10.0.0.9', 9101);

      await controller.pair('camera-b', '123456');

      expect(bridge.connectedToken, 'issued-token');
      expect(bridge.connectedFingerprint, 'b' * 64);
      expect(controller.cameraList.single.paired, isTrue);
      expect(controller.cameraList.single.linkHandle, BigInt.from(700));
      controller.dispose();
    },
  );

  test(
    'injected bridge can deliver events and respond to initial sync',
    () async {
      final bridge = _FakeHubCameraBridge(withEvents: true);
      final controller = HubController(
        protocolVersionOverride: 1,
        cameraBridge: bridge,
      );
      controller.addManual('camera-c', '10.0.0.10', 9102);

      await controller.connect('camera-c', token: 'test-token');

      expect(bridge.requestNames, containsAll(['state.get', 'caps.get']));
      expect(controller.cameraList.single.linkHandle, BigInt.from(700));
      await controller.disconnect('camera-c');
      await bridge.events.close();
      controller.dispose();
    },
  );
}

class _FakeHubCameraBridge implements HubCameraBridge {
  _FakeHubCameraBridge({this.withEvents = false});

  final bool withEvents;
  final StreamController<HubEvent> events =
      StreamController<HubEvent>.broadcast();
  String? connectedUrl;
  String? connectedToken;
  String? connectedFingerprint;
  final List<BigInt> disconnectedHandles = [];
  final List<String> requestNames = [];
  final List<Uint8List> binaryPayloads = [];

  @override
  bool get shouldRequestStateWithoutEvents => false;

  @override
  bool get shouldSynchronizeClock => false;

  @override
  Future<BigInt> connect({
    required String url,
    required String token,
    String? pinnedFingerprint,
  }) async {
    connectedUrl = url;
    connectedToken = token;
    connectedFingerprint = pinnedFingerprint;
    return BigInt.from(700);
  }

  @override
  Future<void> disconnect(BigInt handle) async {
    disconnectedHandles.add(handle);
  }

  @override
  Stream<HubEvent>? subscribeEvents(BigInt handle) =>
      withEvents ? events.stream : null;

  @override
  Future<String> request(BigInt handle, String name, String payloadJson) async {
    requestNames.add(name);
    return '{"ok":true,"payload":{}}';
  }

  @override
  Future<void> sendBinary(BigInt handle, Uint8List bytes) async {
    binaryPayloads.add(bytes);
  }
}
