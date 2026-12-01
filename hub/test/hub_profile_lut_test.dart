import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:control_hub/hub_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('profiles preserve their optional LUT content hash', () {
    final hash = 'ab' * 32;
    final profile = HubProfile(
      id: 'look-1',
      name: 'Warm studio',
      fields: const {'iso': 800},
      updatedAt: DateTime.utc(2026),
      lutSha256: hash,
    );

    final decoded = HubProfile.fromJson(profile.toJson());

    expect(decoded.lutSha256, hash);
    expect(decoded.fields['iso'], 800);
  });

  test(
    'applying a LUT profile uploads verified bytes before requesting apply',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'zynko-profile-lut-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = ContentAddressedAssetStore(directory, extension: 'cube');
      final bytes = Uint8List.fromList(
        utf8.encode('LUT_3D_SIZE 17\nprofile asset'),
      );
      final hash = await store.save(bytes);
      final events = StreamController<HubEvent>.broadcast();
      final requests = <String>[];
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (url, token) async => BigInt.from(605),
        eventStreamOverride: (_) => events.stream,
        lutAssetStoreOverride: store,
        cameraRequestOverride: (handle, name, payload) async {
          if (name == 'lut.apply') {
            events.add(
              HubEvent.message(
                json: jsonEncode({
                  'v': 1,
                  'id': 'lut-result',
                  'kind': 'evt',
                  'name': 'lut.changed',
                  'ts': 3,
                  'payload': {'status': 'applied', 'sha256': hash},
                }),
              ),
            );
          }
          requests.add(name);
          final data = name == 'lut.upload.begin'
              ? {'accepted': true, 'sha256': hash}
              : name == 'lut.apply'
              ? {'accepted': true}
              : <String, dynamic>{};
          return jsonEncode({
            'v': 1,
            'id': 'lut-test',
            'kind': 'res',
            'name': name,
            'ts': 1,
            'ok': true,
            'payload': data,
          });
        },
        cameraBinaryOverride: (handle, sentBytes) async {
          expect(sentBytes, bytes);
          events.add(
            HubEvent.message(
              json: jsonEncode({
                'v': 1,
                'id': 'binary-ack',
                'kind': 'res',
                'name': 'bin',
                'ts': 2,
                'ok': true,
                'payload': {'accepted': true, 'sha256': hash},
              }),
            ),
          );
        },
      );
      controller.addManual('lut-camera', '10.0.0.20', 9471);
      await controller.connect('lut-camera', token: 'test-token');
      await controller.saveProfile(
        'Warm look',
        fields: const {},
        lutSha256: hash,
      );

      final applied = await controller.applyProfile(
        controller.profileList.single.id,
        cameraIds: const ['lut-camera'],
      );

      final appliedCameraIds = applied.fold(
        success: (report) => report.appliedCameraIds,
        failure: (failure) => throw StateError(failure.message),
      );
      expect(appliedCameraIds, ['lut-camera']);
      expect(requests, contains('lut.upload.begin'));
      expect(requests, contains('lut.apply'));
      await events.close();
      controller.dispose();
    },
  );
}
