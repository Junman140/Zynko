import 'package:zynko_shared/zynko_shared.dart';

import 'camera_shell_platform.dart';
import 'lut/cube_lut.dart';

class CameraPermissionDenied implements Exception {
  const CameraPermissionDenied();

  @override
  String toString() =>
      'Camera and microphone permissions are required to start preview.';
}

/// Owns preview startup, rollback after partial startup, and shutdown order.
class CameraPreviewSession {
  CameraPreviewSession({
    required this.platform,
    DiagnosticsService? diagnostics,
  }) : _logger = diagnostics == null
           ? null
           : ZynkoLogger(diagnostics: diagnostics, name: 'camera.preview');

  final CameraShellPlatform platform;
  final ZynkoLogger? _logger;

  Future<int> start({
    CubeLut? cubeLut,
    bool lutEnabled = false,
    double lutIntensity = 1,
    bool flatMonitor = false,
  }) async {
    final permissions = await platform.requestPermissions();
    if (!permissions.granted) throw const CameraPermissionDenied();

    final textureId = await platform.startPreview();
    try {
      await platform.setKeepScreenOn(true);
      if (cubeLut != null) {
        await platform.setCubeLut(
          cubeLut,
          enabled: lutEnabled,
          intensity: lutIntensity,
        );
      }
      await platform.setFlatMonitor(flatMonitor);
      return textureId;
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'preview.startup_failed',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        await platform.stopPreview(textureId);
      } catch (cleanupError, cleanupStackTrace) {
        _logger?.log(
          Level.WARNING,
          'preview.rollback_stop_failed',
          error: cleanupError,
          stackTrace: cleanupStackTrace,
        );
        // Preserve the startup error while still attempting remaining cleanup.
      }
      try {
        await platform.setKeepScreenOn(false);
      } catch (cleanupError, cleanupStackTrace) {
        _logger?.log(
          Level.WARNING,
          'preview.rollback_screen_state_failed',
          error: cleanupError,
          stackTrace: cleanupStackTrace,
        );
      }
      rethrow;
    }
  }

  Future<void> stop({required int? textureId, required bool stopNdi}) async {
    Object? firstError;
    StackTrace? firstStack;

    Future<void> attempt(String event, Future<void> Function() action) async {
      try {
        await action();
      } catch (error, stack) {
        _logger?.log(Level.WARNING, event, error: error, stackTrace: stack);
        firstError ??= error;
        firstStack ??= stack;
      }
    }

    if (stopNdi) await attempt('preview.stop_ndi_failed', platform.stopNdi);
    if (textureId != null) {
      await attempt(
        'preview.stop_failed',
        () => platform.stopPreview(textureId),
      );
    }
    await attempt(
      'preview.screen_state_reset_failed',
      () => platform.setKeepScreenOn(false),
    );
    if (firstError != null) Error.throwWithStackTrace(firstError!, firstStack!);
  }
}
