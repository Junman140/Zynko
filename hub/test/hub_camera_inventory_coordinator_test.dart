import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';
import 'package:control_hub/hub_audio_settings.dart';
import 'package:control_hub/hub_camera_catalog.dart';
import 'package:control_hub/hub_camera_inventory_coordinator.dart';
import 'package:control_hub/hub_ndi_input_catalog.dart';
import 'package:control_hub/hub_switcher_bus.dart';

void main() {
  group('HubCameraInventoryCoordinator', () {
    test('adds manual cameras and publishes persisted inventory changes', () {
      final fixture = _Fixture();

      fixture.coordinator.addManual('manual-1', '192.0.2.12', 9123);

      final camera = fixture.catalog.cameras['manual-1']!;
      expect(camera.source, 'manual');
      expect(camera.proto, 7);
      expect(fixture.events, ['emit', 'persist']);
    });

    test('removes local references and disconnects an online camera', () async {
      final fixture = _Fixture();
      final camera = fixture.coordinator.catalog.addManual(
        cameraId: 'camera-1',
        host: '192.0.2.13',
        port: 9124,
        protocolVersion: 7,
      )..linkHandle = BigInt.from(42);
      fixture.bus.programCameraId = camera.cameraId;
      fixture.bus.transitionFromCameraId = camera.cameraId;
      fixture.ndi.cameraMappings['ndi-source'] = camera.cameraId;
      fixture.audio.programInputId = camera.cameraId;
      fixture.audio.setInputControl(camera.cameraId, gain: 0.4, muted: true);

      expect(
        await fixture.coordinator.remove(camera.cameraId),
        isA<ZynkoSuccess<void>>(),
      );

      expect(fixture.catalog.cameras, isEmpty);
      expect(fixture.bus.programCameraId, isNull);
      expect(fixture.ndi.cameraMappings, isEmpty);
      expect(fixture.audio.programInputId, isNull);
      expect(fixture.audio.gainFor(camera.cameraId), 1);
      expect(fixture.clearedTallies, [BigInt.from(42)]);
      expect(fixture.disconnected, [BigInt.from(42)]);
      expect(fixture.prepared, ['camera-1']);
      expect(
        fixture.events,
        containsAll(['cancelMix', 'syncTallies', 'emit', 'broadcast:hub']),
      );
    });

    test('restores a paired camera and schedules reconnect', () async {
      final fixture = _Fixture();
      final camera = fixture.catalog.addManual(
        cameraId: 'camera-2',
        host: '192.0.2.14',
        port: 9125,
        protocolVersion: 7,
      );
      camera.token = 'token';
      await fixture.coordinator.remove(camera.cameraId);
      fixture.catalog.removedCameras[camera.cameraId] = camera.copyWith(
        paired: true,
        token: 'token',
      );

      fixture.coordinator.restore(camera.cameraId);
      await Future<void>.delayed(Duration.zero);

      expect(fixture.catalog.cameras[camera.cameraId]?.paired, isTrue);
      expect(fixture.available, ['camera-2']);
      expect(fixture.reconnected, ['camera-2']);
      expect(fixture.events, containsAll(['emit', 'broadcast:hub']));
    });

    test(
      'removal reports credential deletion failure after local cleanup',
      () async {
        final fixture = _Fixture()..failCredentialDelete = true;
        final camera = fixture.catalog.addManual(
          cameraId: 'credential-camera',
          host: '192.0.2.15',
          port: 9126,
          protocolVersion: 7,
        );

        final result = await fixture.coordinator.remove(camera.cameraId);

        expect(result, isA<ZynkoFailureResult<void>>());
        expect(
          (result as ZynkoFailureResult<void>).failure.code,
          'camera.removal_credential_delete_failed',
        );
        expect(result.failure.message, isNot(contains('vault')));
        expect(fixture.catalog.cameras, isEmpty);
        expect(fixture.events, containsAll(['emit', 'broadcast:hub']));
      },
    );
  });
}

class _Fixture {
  final catalog = HubCameraCatalog();
  final audio = HubAudioSettings();
  final bus = HubSwitcherBus();
  final ndi = HubNdiInputCatalog();
  final events = <String>[];
  final clearedTallies = <BigInt>[];
  final disconnected = <BigInt>[];
  final prepared = <String>[];
  final available = <String>[];
  final reconnected = <String>[];
  bool failCredentialDelete = false;

  late final coordinator = HubCameraInventoryCoordinator(
    catalog: catalog,
    audioSettings: audio,
    switcherBus: bus,
    ndiCatalog: ndi,
    protocolVersion: () => 7,
    disconnectHandle: (handle) async => disconnected.add(handle),
    clearRemoteTally: (handle) async => clearedTallies.add(handle),
    prepareForRemoval: prepared.add,
    deleteCredential: (cameraId) async {
      if (failCredentialDelete) throw StateError('private vault detail');
    },
    markAvailable: available.add,
    reconnect: (cameraId) async => reconnected.add(cameraId),
    cancelMix: () => events.add('cancelMix'),
    cancelFadeToBlack: () => events.add('cancelFade'),
    syncTallies: () => events.add('syncTallies'),
    emit: () => events.add('emit'),
    broadcast: (source) => events.add('broadcast:$source'),
    schedulePersistence: () => events.add('persist'),
  );
}
