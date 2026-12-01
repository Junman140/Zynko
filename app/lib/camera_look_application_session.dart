import 'package:zynko_shared/zynko_shared.dart';

import 'camera_look_library_repository.dart';
import 'camera_look_profile.dart';
import 'camera_shell_platform.dart';
import 'lut/cube_lut.dart';

typedef CameraLookStateUpdate = Future<void> Function(
  Map<String, dynamic> applied,
  Map<String, dynamic> requested,
);
typedef CameraLookLutUpdate = void Function(
  CubeLut lut, {
  required bool enabled,
  required double intensity,
});

/// Applies a saved camera look and reports partial support to the app surface.
class CameraLookApplicationSession {
  CameraLookApplicationSession({
    required this.platform,
    required this.lookLibrary,
    required this.updateCameraState,
    required this.isMounted,
    required this.isRunning,
    required this.updateLutState,
    required this.setActiveLutSha256,
    required this.showNotice,
    DiagnosticsService? diagnostics,
  }) : _logger = diagnostics == null
           ? null
           : ZynkoLogger(diagnostics: diagnostics, name: 'camera.look_apply');

  final CameraShellPlatform platform;
  final CameraLookLibraryRepository lookLibrary;
  final CameraLookStateUpdate updateCameraState;
  final bool Function() isMounted;
  final bool Function() isRunning;
  final CameraLookLutUpdate updateLutState;
  final void Function(String sha256) setActiveLutSha256;
  final void Function(String message) showNotice;
  final ZynkoLogger? _logger;

  Future<void> apply(CameraLookProfile profile) async {
    final controls = Map<String, dynamic>.from(profile.settings)
      ..remove('lut_enabled')
      ..remove('lut_intensity');
    final applied = <String, dynamic>{};
    final appliedRequests = <String, dynamic>{};
    final skipped = <String>[];
    for (final entry in controls.entries) {
      try {
        final fieldResult = await platform.applyControls({
          entry.key: entry.value,
        });
        if (fieldResult.containsKey(entry.key)) {
          applied.addAll(fieldResult);
          appliedRequests[entry.key] = entry.value;
        } else {
          skipped.add(entry.key);
        }
      } catch (error, stackTrace) {
        _logger?.log(
          Level.WARNING,
          'look.apply_control_failed',
          fields: {'field': entry.key},
          error: error,
          stackTrace: stackTrace,
        );
        skipped.add(entry.key);
      }
    }
    if (!isMounted()) return;
    if (applied.isNotEmpty) await updateCameraState(applied, appliedRequests);

    final lutHash = profile.lutSha256;
    if (lutHash != null) {
      try {
        final lut = await lookLibrary.loadLut(lutHash);
        if (lut == null) {
          skipped.add('LUT asset missing');
        } else {
          final enabled = profile.settings['lut_enabled'] as bool? ?? true;
          final intensity =
              (profile.settings['lut_intensity'] as num?)?.toDouble() ?? 1.0;
          if (isRunning()) {
            await platform.setCubeLut(
              lut,
              enabled: enabled,
              intensity: intensity,
            );
          }
          if (!isMounted()) return;
          updateLutState(lut, enabled: enabled, intensity: intensity);
          setActiveLutSha256(lutHash);
          await lookLibrary.saveActiveLut(
            sha256: lutHash,
            enabled: enabled,
            intensity: intensity,
          );
        }
      } catch (error, stackTrace) {
        _logger?.log(
          Level.WARNING,
          'look.apply_lut_failed',
          fields: {'sha256': lutHash},
          error: error,
          stackTrace: stackTrace,
        );
        skipped.add('LUT');
      }
    }

    if (!isMounted()) return;
    showNotice(
      skipped.isEmpty
          ? 'Look applied.'
          : 'Look applied with unsupported settings.',
    );
  }
}
