import 'package:control_hub/hub_camera_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

void main() {
  test(
    'discovery updates existing camera metadata and keeps live link state',
    () {
      final catalog = HubCameraCatalog();
      final manual =
          catalog.addManual(
              cameraId: 'camera-a',
              host: '192.0.2.1',
              port: 9000,
              protocolVersion: 1,
            )
            ..linkHandle = BigInt.from(42)
            ..stateJson = '{"iso":800}'
            ..capabilitiesJson = '{"iso":true}'
            ..token = 'issued-token';

      final changed = catalog.upsertDiscovered(_discoveredCamera('camera-a'));

      expect(changed, isTrue);
      final updated = catalog.cameras['camera-a']!;
      expect(updated.source, 'mdns');
      expect(updated.name, 'camera-a');
      expect(updated.paired, isFalse);
      expect(updated.linkHandle, manual.linkHandle);
      expect(updated.stateJson, manual.stateJson);
      expect(updated.capabilitiesJson, manual.capabilitiesJson);
      expect(updated.token, manual.token);
    },
  );

  test(
    'removed cameras stay removed while discovery refreshes their endpoint',
    () {
      final catalog = HubCameraCatalog();
      catalog.addManual(
        cameraId: 'camera-b',
        host: '192.0.2.2',
        port: 9001,
        protocolVersion: 1,
        secure: true,
        fingerprint: 'old-pin',
      );
      catalog.remove('camera-b');

      final changed = catalog.upsertDiscovered(
        _discoveredCamera(
          'camera-b',
          name: 'camera-b renamed',
          fingerprint: 'new-pin',
        ),
      );

      expect(changed, isFalse);
      expect(catalog.cameras, isEmpty);
      final removed = catalog.removedCameras['camera-b']!;
      expect(removed.name, 'camera-b renamed');
      expect(removed.host, '192.0.2.10');
      expect(removed.secure, isTrue);
      expect(removed.fingerprint, 'new-pin');
      expect(removed.paired, isFalse);
    },
  );

  test('removal clears transient link data and restore returns the record', () {
    final catalog = HubCameraCatalog();
    catalog.addManual(
        cameraId: 'camera-c',
        host: '192.0.2.3',
        port: 9002,
        protocolVersion: 1,
      )
      ..linkHandle = BigInt.from(7)
      ..token = 'token'
      ..stateJson = '{"iso":100}';

    final removed = catalog.remove('camera-c');

    expect(removed?.linkHandle, BigInt.from(7));
    expect(catalog.cameras, isEmpty);
    expect(catalog.removedCameras['camera-c']?.linkHandle, isNull);
    expect(catalog.removedCameras['camera-c']?.token, isNull);
    expect(catalog.removedCameras['camera-c']?.stateJson, isNull);
    expect(catalog.restore('camera-c'), same(catalog.cameras['camera-c']));
    expect(catalog.removedCameras, isEmpty);
  });

  test('manual add replaces a removed camera entry', () {
    final catalog = HubCameraCatalog();
    catalog.addManual(
      cameraId: 'camera-d',
      host: '192.0.2.4',
      port: 9003,
      protocolVersion: 1,
    );
    catalog.remove('camera-d');

    final restored = catalog.addManual(
      cameraId: 'camera-d',
      host: '192.0.2.5',
      port: 9004,
      protocolVersion: 2,
      name: 'Replacement',
    );

    expect(catalog.removedCameras, isEmpty);
    expect(catalog.cameras['camera-d'], same(restored));
    expect(restored.host, '192.0.2.5');
    expect(restored.proto, 2);
  });
}

DiscoveredCamera _discoveredCamera(
  String id, {
  String? name,
  String? fingerprint,
}) => DiscoveredCamera(
  fullName: '$id._zynko._tcp.local',
  host: '192.0.2.10',
  port: 9010,
  cameraId: id,
  name: name ?? id,
  platform: 'android',
  model: 'test-camera',
  proto: 1,
  ndiName: id,
  paired: false,
  secure: false,
  fingerprint: fingerprint,
);
