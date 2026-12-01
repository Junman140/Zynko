import 'dart:typed_data';

import 'package:camera_app/camera_look_application_session.dart';
import 'package:camera_app/camera_look_library_repository.dart';
import 'package:camera_app/camera_look_profile.dart';
import 'package:camera_app/camera_shell_platform.dart';
import 'package:camera_app/lut/cube_lut.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test(
    'applies controls independently and excludes saved LUT metadata',
    () async {
      final platform = _LookPlatform();
      platform.apply = (controls) async => controls;
      final updates = <(Map<String, dynamic>, Map<String, dynamic>)>[];
      final notices = <String>[];
      final session = _session(
        platform,
        updateCameraState: (applied, requested) async {
          updates.add((applied, requested));
        },
        showNotice: notices.add,
      );

      await session.apply(
        const CameraLookProfile(
          name: 'Studio',
          settings: {
            'iso': 400,
            'wb_kelvin': 4500,
            'lut_enabled': false,
            'lut_intensity': 0.8,
          },
        ),
      );

      expect(platform.controls, [
        {'iso': 400},
        {'wb_kelvin': 4500},
      ]);
      expect(updates, hasLength(1));
      expect(updates.single.$1, <String, dynamic>{
        'iso': 400,
        'wb_kelvin': 4500,
      });
      expect(updates.single.$2, <String, dynamic>{
        'iso': 400,
        'wb_kelvin': 4500,
      });
      expect(notices, ['Look applied.']);
    },
  );

  test('logs failed fields and reports partial application', () async {
    final diagnostics = DiagnosticsService();
    final platform = _LookPlatform();
    platform.apply = (controls) async {
      if (controls.containsKey('iso')) throw StateError('camera busy');
      return const {};
    };
    final notices = <String>[];
    final session = _session(
      platform,
      diagnostics: diagnostics,
      showNotice: notices.add,
    );

    await session.apply(
      const CameraLookProfile(
        name: 'Partial',
        settings: {'iso': 400, 'wb_kelvin': 4500},
      ),
    );

    expect(
      diagnostics.events.map((event) => event.event),
      contains('look.apply_control_failed'),
    );
    expect(notices, ['Look applied with unsupported settings.']);
  });

  test('stops before updating UI state when the owner is unmounted', () async {
    final platform = _LookPlatform();
    platform.apply = (controls) async => controls;
    var mounted = true;
    var updateCalls = 0;
    final notices = <String>[];
    final session = _session(
      platform,
      isMounted: () => mounted,
      updateCameraState: (_, _) async {
        updateCalls++;
      },
      showNotice: notices.add,
    );
    mounted = false;

    await session.apply(
      const CameraLookProfile(name: 'Unmounted', settings: {'iso': 400}),
    );

    expect(platform.controls, [
      {'iso': 400},
    ]);
    expect(updateCalls, 0);
    expect(notices, isEmpty);
  });

  test(
    'applies and persists the saved LUT when the asset is available',
    () async {
      final lut = CubeLut(
        size: 17,
        title: 'Warm',
        domainMin: const [0, 0, 0],
        domainMax: const [1, 1, 1],
        rgba32F: Uint8List(0),
      );
      final library = _LookLibrary(lut);
      final platform = _LookPlatform();
      platform.apply = (controls) async => controls;
      final lutUpdates = <(CubeLut, bool, double)>[];
      final activeHashes = <String>[];
      final session = _session(
        platform,
        lookLibrary: library,
        isRunning: () => true,
        updateLutState: (value, {required enabled, required intensity}) {
          lutUpdates.add((value, enabled, intensity));
        },
        setActiveLutSha256: activeHashes.add,
      );

      await session.apply(
        const CameraLookProfile(
          name: 'Warm',
          settings: {'lut_enabled': false, 'lut_intensity': 0.35},
          lutSha256: 'abc123',
        ),
      );

      expect(platform.luts, [(lut, false, 0.35)]);
      expect(lutUpdates, [(lut, false, 0.35)]);
      expect(activeHashes, ['abc123']);
      expect(library.savedActiveLut, {
        'sha256': 'abc123',
        'enabled': false,
        'intensity': 0.35,
      });
    },
  );
}

CameraLookApplicationSession _session(
  _LookPlatform platform, {
  CameraLookLibraryRepository? lookLibrary,
  CameraLookStateUpdate? updateCameraState,
  bool Function()? isMounted,
  bool Function()? isRunning,
  CameraLookLutUpdate? updateLutState,
  void Function(String)? setActiveLutSha256,
  void Function(String)? showNotice,
  DiagnosticsService? diagnostics,
}) => CameraLookApplicationSession(
  platform: platform,
  lookLibrary: lookLibrary ?? CameraLookLibraryRepository(),
  updateCameraState: updateCameraState ?? (_, _) async {},
  isMounted: isMounted ?? () => true,
  isRunning: isRunning ?? () => false,
  updateLutState:
      updateLutState ?? (_, {required enabled, required intensity}) {},
  setActiveLutSha256: setActiveLutSha256 ?? (_) {},
  showNotice: showNotice ?? (_) {},
  diagnostics: diagnostics,
);

class _LookPlatform implements CameraShellPlatform {
  Future<Map<String, dynamic>> Function(Map<String, dynamic> controls)? apply;
  final controls = <Map<String, dynamic>>[];
  final luts = <(CubeLut, bool, double)>[];

  @override
  Future<Map<String, dynamic>> applyControls(
    Map<String, dynamic> controls,
  ) async {
    this.controls.add(controls);
    return await apply?.call(controls) ?? controls;
  }

  @override
  Future<void> setCubeLut(
    CubeLut lut, {
    required bool enabled,
    required double intensity,
  }) async {
    luts.add((lut, enabled, intensity));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LookLibrary extends CameraLookLibraryRepository {
  _LookLibrary(this.lut);

  final CubeLut lut;
  Map<String, Object?>? savedActiveLut;

  @override
  Future<CubeLut?> loadLut(String sha256) async =>
      sha256 == 'abc123' ? lut : null;

  @override
  Future<void> saveActiveLut({
    required String sha256,
    required bool enabled,
    required double intensity,
  }) async {
    savedActiveLut = {
      'sha256': sha256,
      'enabled': enabled,
      'intensity': intensity,
    };
  }
}
