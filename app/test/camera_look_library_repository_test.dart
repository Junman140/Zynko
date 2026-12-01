import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'package:camera_app/camera_look_library_repository.dart';
import 'package:camera_app/camera_look_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory assetDirectory;
  late CameraLookLibraryRepository repository;
  late DiagnosticsService diagnostics;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    assetDirectory = await Directory.systemTemp.createTemp('camera-looks-test');
    diagnostics = DiagnosticsService();
    repository = CameraLookLibraryRepository(
      assetStoreProvider: () async =>
          ContentAddressedAssetStore(assetDirectory, extension: 'cube'),
      diagnostics: diagnostics,
    );
  });

  tearDown(() async {
    await assetDirectory.delete(recursive: true);
  });

  test('loads valid profiles and skips malformed profile entries', () async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList('camera_saved_looks', [
      '{"name":"Studio","settings":{"exposure":0.5}}',
      '{bad json',
      '{"settings":"invalid"}',
    ]);

    final snapshot = await repository.load();

    expect(snapshot.profiles, hasLength(2));
    expect(snapshot.profiles.first.name, 'Studio');
    expect(snapshot.profiles.last.name, 'Untitled look');
    expect(snapshot.profiles.last.settings, isEmpty);
    expect(
      diagnostics.events.map((event) => event.event),
      contains('look.profile_restore_failed'),
    );
  });

  test(
    'restores the active LUT and persists profile and LUT settings',
    () async {
      final cube = [
        'LUT_3D_SIZE 17',
        ...List.filled(17 * 17 * 17, '0 0 0'),
      ].join('\n');
      final hash = await repository.saveLutAsset(
        Uint8List.fromList(cube.codeUnits),
      );
      await repository.saveProfiles([
        const CameraLookProfile(name: 'Studio', settings: {'exposure': 0.5}),
      ]);
      await repository.saveActiveLut(
        sha256: hash,
        enabled: false,
        intensity: 0.4,
      );

      final snapshot = await repository.load();

      expect(snapshot.profiles.single.name, 'Studio');
      expect(snapshot.activeLutSha256, hash);
      expect(snapshot.activeLut?.size, 17);
      expect(snapshot.lutEnabled, isFalse);
      expect(snapshot.lutIntensity, 0.4);
      expect(snapshot.restoreIssue, isNull);
    },
  );

  test('reports a missing active LUT while retaining saved looks', () async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList('camera_saved_looks', [
      '{"name":"Studio","settings":{}}',
    ]);
    await preferences.setString('camera_active_lut_sha256', 'missing-hash');

    final snapshot = await repository.load();

    expect(snapshot.profiles.single.name, 'Studio');
    expect(snapshot.restoreIssue, CameraLookRestoreIssue.assetUnavailable);
  });
}
