import 'dart:async';
import 'dart:typed_data';

import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_camera_bridge.dart';
import 'package:control_hub/hub_camera_clock_sync_service.dart';
import 'package:control_hub/hub_camera_link_lifecycle.dart';
import 'package:control_hub/hub_camera_pairing.dart';
import 'package:control_hub/hub_camera_session_coordinator.dart';
import 'package:control_hub/hub_camera_status_service.dart';
import 'package:control_hub/hub_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _FakeBridge implements HubCameraBridge {
  final events = StreamController<HubEvent>.broadcast();
  final requests = <String>[];
  var connectAttempts = 0;
  bool failConnect = false;
  bool failSubscribe = false;
  bool failDisconnect = false;
  BigInt? disconnected;
  final disconnectCalls = <BigInt>[];

  @override
  bool get shouldRequestStateWithoutEvents => true;

  @override
  bool get shouldSynchronizeClock => false;

  @override
  Future<BigInt> connect({
    required String url,
    required String token,
    String? pinnedFingerprint,
  }) async {
    connectAttempts++;
    if (failConnect) throw StateError('private transport detail');
    return BigInt.from(44);
  }

  @override
  Future<void> disconnect(BigInt handle) async {
    disconnected = handle;
    disconnectCalls.add(handle);
    if (failDisconnect) throw StateError('private disconnect detail');
  }

  @override
  Stream<HubEvent>? subscribeEvents(BigInt handle) {
    if (failSubscribe) throw StateError('private subscription detail');
    return events.stream;
  }

  @override
  Future<String> request(BigInt handle, String name, String payloadJson) async {
    requests.add(name);
    return '{"ok":true,"payload":{}}';
  }

  @override
  Future<void> sendBinary(BigInt handle, Uint8List bytes) async {}
}

class _TestCredentialStore extends MemoryHubCredentialStore {
  bool failWrite = false;
  bool failDelete = false;

  @override
  Future<void> writeCameraToken(String cameraId, String token) async {
    if (failWrite) throw StateError('private vault write detail');
    await super.writeCameraToken(cameraId, token);
  }

  @override
  Future<void> deleteCameraToken(String cameraId) async {
    if (failDelete) throw StateError('private vault delete detail');
    await super.deleteCameraToken(cameraId);
  }
}

void main() {
  test(
    'coordinates connect, initial sync, event subscription, and disconnect',
    () async {
      final camera = HubCamera(
        cameraId: 'camera-1',
        name: 'Camera 1',
        host: '10.0.0.1',
        port: 9471,
        source: 'manual',
        model: 'unknown',
        platform: 'unknown',
        proto: 3,
        paired: false,
      );
      final cameras = {'camera-1': camera};
      final bridge = _FakeBridge();
      final credentials = _TestCredentialStore();
      final lifecycle = HubCameraLinkLifecycle(
        canReconnect: (_) => false,
        onReconnect: (_) {},
      );
      var notifications = 0;
      final status = HubCameraStatusService(
        cameraFor: (id) => cameras[id],
        saveCamera: (value) => cameras[value.cameraId] = value,
        request: bridge.request,
        applyHealth: (_, _) {},
        applyOutputStatus: (_, _) {},
        isProgramCamera: (_) => false,
        recordFailure: (_, _) {},
        notify: () => notifications++,
      );
      final clockSync = HubCameraClockSyncService(
        cameras: cameras,
        request: bridge.request,
        emit: () => notifications++,
      );
      final routedEvents = <HubEvent>[];
      final coordinator = HubCameraSessionCoordinator(
        cameraFor: (id) => cameras[id],
        cameraIds: () => cameras.keys,
        credentialStore: credentials,
        saveCamera: (value) => cameras[value.cameraId] = value,
        bridge: bridge,
        pairing: HubCameraPairingService(
          pairOverride: (_, _, _) async => PairingResult(
            token: 'issued-token',
            fingerprint: List.filled(64, 'f').join(),
          ),
          connectWithIdentity: (url, token, fingerprint) => bridge.connect(
            url: url,
            token: token,
            pinnedFingerprint: fingerprint,
          ),
        ),
        lifecycle: lifecycle,
        status: status,
        clockSync: clockSync,
        onEvent: (_, event) => routedEvents.add(event),
        ensureHubId: () async {},
        hubId: () => 'hub-1',
        protocolVersion: () => 3,
        syncTallies: ({required source, force = false}) {},
        notify: () => notifications++,
      );

      final notPaired = await coordinator.connect('camera-1');
      expect(notPaired, isA<ZynkoFailureResult<void>>());
      expect(
        (notPaired as ZynkoFailureResult<void>).failure.code,
        'camera.not_paired',
      );
      expect(bridge.connectAttempts, 0);
      expect(
        cameras['camera-1']!.linkError,
        'Pair this camera before connecting.',
      );

      cameras['camera-1'] = cameras['camera-1']!.copyWith(paired: true);
      await credentials.writeCameraToken('camera-1', 'test-token');
      final connected = await coordinator.connect('camera-1');
      expect(connected, isA<ZynkoSuccess<void>>());
      expect(bridge.connectAttempts, 1);
      expect(cameras['camera-1']!.token, 'test-token');
      expect(cameras['camera-1']!.linkHandle, BigInt.from(44));
      expect(bridge.requests, [
        'state.get',
        'caps.get',
        'health.get',
        'output.get',
        'format.get',
      ]);
      expect(notifications, greaterThan(0));
      bridge.events.add(const HubEvent.message(json: '{"name":"unused"}'));
      await Future<void>.delayed(Duration.zero);
      expect(routedEvents, hasLength(1));

      bridge.failDisconnect = true;
      final disconnectFailure = await coordinator.disconnect('camera-1');
      expect(disconnectFailure, isA<ZynkoFailureResult<void>>());
      expect(
        (disconnectFailure as ZynkoFailureResult<void>).failure.code,
        'camera.disconnect_failed',
      );
      expect(
        disconnectFailure.failure.message,
        isNot(contains('private disconnect')),
      );
      expect(bridge.disconnected, BigInt.from(44));
      expect(cameras['camera-1']!.linkHandle, isNull);
      expect(
        cameras['camera-1']!.linkError,
        'Could not confirm camera disconnect. The local link was cleared.',
      );
      bridge.failDisconnect = false;
      expect(
        await coordinator.disconnect('camera-1'),
        isA<ZynkoSuccess<void>>(),
      );

      bridge.failConnect = true;
      final failed = await coordinator.connect('camera-1');
      expect(failed, isA<ZynkoFailureResult<void>>());
      expect(
        (failed as ZynkoFailureResult<void>).failure.code,
        'camera.connect_failed',
      );
      expect(failed.failure.message, isNot(contains('private transport')));
      expect(cameras['camera-1']!.linkError, contains('Check its network'));

      bridge.failConnect = false;
      bridge.failSubscribe = true;
      final activationFailed = await coordinator.connect('camera-1');
      expect(activationFailed, isA<ZynkoFailureResult<void>>());
      expect(
        (activationFailed as ZynkoFailureResult<void>).failure.code,
        'camera.connect_failed',
      );
      expect(cameras['camera-1']!.linkHandle, isNull);
      expect(bridge.disconnectCalls, [BigInt.from(44), BigInt.from(44)]);

      bridge.failSubscribe = false;
      expect(await coordinator.connect('camera-1'), isA<ZynkoSuccess<void>>());
      bridge.failDisconnect = true;
      final unpaired = await coordinator.unpair('camera-1');
      expect(unpaired, isA<ZynkoFailureResult<void>>());
      expect(
        (unpaired as ZynkoFailureResult<void>).failure.code,
        'camera.unpair_cleanup_failed',
      );
      expect(cameras['camera-1']!.paired, isFalse);
      expect(cameras['camera-1']!.linkHandle, isNull);
      expect(cameras['camera-1']!.token, isNull);
      expect(
        cameras['camera-1']!.linkError,
        'Camera unpaired, but its local connection could not be fully closed.',
      );
      expect(bridge.requests.last, 'camera.unpair');
      expect(bridge.disconnectCalls, [
        BigInt.from(44),
        BigInt.from(44),
        BigInt.from(44),
      ]);

      credentials.failWrite = true;
      final pairFailure = await coordinator.pair('camera-1', '123456');
      expect(pairFailure, isA<ZynkoFailureResult<void>>());
      expect(
        (pairFailure as ZynkoFailureResult<void>).failure.code,
        'camera.credential_save_failed',
      );
      expect(pairFailure.failure.message, isNot(contains('private vault')));
      expect(cameras['camera-1']!.linkHandle, isNull);
      expect(
        cameras['camera-1']!.linkError,
        'Could not securely save the credential.',
      );

      credentials.failWrite = false;
      bridge.failDisconnect = false;
      expect(
        await coordinator.pair('camera-1', '123456'),
        isA<ZynkoSuccess<void>>(),
      );
      credentials.failDelete = true;
      final deleteFailure = await coordinator.unpair('camera-1');
      expect(deleteFailure, isA<ZynkoFailureResult<void>>());
      expect(
        (deleteFailure as ZynkoFailureResult<void>).failure.code,
        'camera.credential_delete_failed',
      );
      expect(deleteFailure.failure.message, isNot(contains('private vault')));
      expect(cameras['camera-1']!.paired, isFalse);
      expect(cameras['camera-1']!.linkHandle, isNull);
      expect(
        cameras['camera-1']!.linkError,
        'Camera unpaired, but its saved credential could not be deleted.',
      );

      await coordinator.dispose();
      await lifecycle.dispose();
      await bridge.events.close();
    },
  );
}
