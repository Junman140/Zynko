import 'dart:async';
import 'dart:convert';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'camera_control_state_mapper.dart';
import 'camera_look_library_repository.dart';
import 'camera_shell_platform.dart';
import 'lut/cube_lut.dart';

typedef CameraRemoteStateUpdate = Future<void> Function(
  Map<String, dynamic> applied,
  Map<String, dynamic> requested,
);
typedef CameraRemoteLutUpdate = void Function(
  CubeLut lut, {
  required bool enabled,
  required double intensity,
});
typedef CameraRemoteHealthPublisher = Future<void> Function({
  required String healthJson,
});
typedef CameraRemoteLutStatusPublisher = Future<void> Function({
  required String lutJson,
});

/// Applies validated remote commands to the camera platform and app state.
class CameraRemoteCommandSession {
  CameraRemoteCommandSession({
    required this.platform,
    required this.lookLibrary,
    required this.currentStateJson,
    required this.updateCameraState,
    required this.publishActualState,
    required this.focusDistanceMax,
    required this.isMounted,
    required this.isRunning,
    required this.hasHubConnection,
    required this.updateLutState,
    required this.setActiveLutSha256,
    required this.showNotice,
    required this.showError,
    CameraRemoteHealthPublisher? publishHealth,
    CameraRemoteLutStatusPublisher? publishLutStatus,
    this.identifyDuration = const Duration(seconds: 3),
    DiagnosticsService? diagnostics,
  }) : _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'camera.remote_commands',
             ),
       _publishHealth = publishHealth ?? publishCameraServerHealth,
       _publishLutStatus = publishLutStatus ?? publishCameraServerLutStatus;

  final CameraShellPlatform platform;
  final CameraLookLibraryRepository lookLibrary;
  final String? Function() currentStateJson;
  final CameraRemoteStateUpdate updateCameraState;
  final Future<void> Function(Map<String, dynamic> state) publishActualState;
  final double Function() focusDistanceMax;
  final bool Function() isMounted;
  final bool Function() isRunning;
  final bool Function() hasHubConnection;
  final CameraRemoteLutUpdate updateLutState;
  final void Function(String sha256) setActiveLutSha256;
  final void Function(String message) showNotice;
  final void Function(String message) showError;
  final CameraRemoteHealthPublisher _publishHealth;
  final CameraRemoteLutStatusPublisher _publishLutStatus;
  final Duration identifyDuration;
  final ZynkoLogger? _logger;

  Timer? _identifyTimer;

  Future<void> applyTally(Map<String, dynamic> payload) async {
    final previous = currentStateJson();
    if (previous == null) return;
    final state = Map<String, dynamic>.from(jsonDecode(previous) as Map);
    state['tally'] = payload['tally']?.toString() ?? 'off';
    await publishActualState(state);
  }

  Future<void> setIdentify(bool enabled) async {
    try {
      await platform.setIdentify(enabled);
      _identifyTimer?.cancel();
      if (enabled) {
        _identifyTimer = Timer(identifyDuration, () {
          unawaited(_expireIdentify());
        });
      }
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'camera.remote_identify_failed',
        fields: {'enabled': enabled},
        error: error,
        stackTrace: stackTrace,
      );
      await _publishIdentifyFailure();
      rethrow;
    }
  }

  Future<void> _expireIdentify() async {
    try {
      await platform.setIdentify(false);
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'camera.remote_identify_expiry_failed',
        error: error,
        stackTrace: stackTrace,
      );
      await _publishIdentifyFailure();
    }
  }

  Future<void> _publishIdentifyFailure() async {
    if (!hasHubConnection()) return;
    try {
      final health = await platform.getHealth();
      health['warnings'] = ['Identify could not be changed on the camera.'];
      await _publishHealth(healthJson: jsonEncode(health));
    } catch (publishError, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'camera.identify_failure_status_publish_failed',
        error: publishError,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> applyFormat(int width, int height, int fps) async {
    final controls = {
      'format_w': width,
      'format_h': height,
      'fps': fps,
      'force': true,
    };
    final applied = await platform.applyControls(controls);
    await updateCameraState(applied, controls);
    await publishCameraServerFormat(
      formatJson: jsonEncode({
        'w': applied['format_w'] ?? width,
        'h': applied['format_h'] ?? height,
        'fps_current': applied['fps'] ?? fps,
      }),
    );
  }

  Future<void> applyControls(Map<String, dynamic> controls) async {
    final nativeControls = CameraControlStateMapper.toNativeControls(
      controls,
      focusDistanceMax: focusDistanceMax(),
    );
    final applied = await platform.applyControls(nativeControls);
    if (!isMounted()) return;
    await updateCameraState(applied, nativeControls);
  }

  Future<void> installLut(Map<String, dynamic> payload) async {
    final expectedHash = payload['sha256']?.toString();
    final encoded = payload['data_base64']?.toString();
    if (expectedHash == null || encoded == null) {
      throw const FormatException(
        'Remote LUT upload is missing its hash or bytes',
      );
    }
    final bytes = base64Decode(encoded);
    CubeLut.parse(utf8.decode(bytes));
    final actualHash = await lookLibrary.saveLutAsset(bytes);
    if (actualHash != expectedHash) {
      throw StateError('Remote LUT bytes do not match the advertised SHA-256');
    }
    if (isMounted()) {
      setActiveLutSha256(actualHash);
      showNotice('Color look received from the hub.');
    }
  }

  Future<void> applyLut(Map<String, dynamic> payload) async {
    final hash = payload['sha256']?.toString();
    if (hash == null) {
      throw const FormatException('Remote LUT apply requires a SHA-256');
    }
    try {
      final lut = await lookLibrary.loadLut(hash);
      if (lut == null) {
        throw StateError('Requested LUT asset $hash is not installed');
      }
      final enabled = payload['enabled'] as bool? ?? true;
      final intensity = (payload['intensity'] as num?)?.toDouble() ?? 1.0;
      if (isRunning()) {
        await platform.setCubeLut(lut, enabled: enabled, intensity: intensity);
      }
      if (!isMounted()) return;
      updateLutState(lut, enabled: enabled, intensity: intensity);
      setActiveLutSha256(hash);
      await lookLibrary.saveActiveLut(
        sha256: hash,
        enabled: enabled,
        intensity: intensity,
      );
      if (hasHubConnection()) {
        await _publishLutStatus(
          lutJson: jsonEncode({
            'status': 'applied',
            'sha256': hash,
            'enabled': enabled,
            'intensity': intensity,
          }),
        );
      }
      showNotice('Color look applied.');
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'camera.remote_lut_apply_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (hasHubConnection()) {
        try {
          await _publishLutStatus(
            lutJson: jsonEncode({
              'status': 'error',
              'sha256': hash,
              'detail': 'The requested LUT could not be applied.',
            }),
          );
        } catch (publishError, stackTrace) {
          _logger?.log(
            Level.WARNING,
            'lut.failure_status_publish_failed',
            error: publishError,
            stackTrace: stackTrace,
          );
        }
      }
      rethrow;
    }
  }

  Future<void> onCommandError(String? commandName, Object error) async {
    _logger?.log(
      Level.WARNING,
      'camera.remote_command_failed',
      fields: {'commandName': commandName ?? 'unknown'},
      error: error,
    );
    if (isMounted()) showError('Remote camera command failed. Please retry.');
    if (hasHubConnection() &&
        (commandName == 'lut.install' || commandName == 'lut.apply')) {
      await _publishLutCommandFailure(error);
    }
  }

  Future<void> _publishLutCommandFailure(Object error) async {
    try {
      final health = await platform.getHealth();
      health['warnings'] = ['A remote LUT operation failed. Please retry.'];
      await _publishHealth(healthJson: jsonEncode(health));
    } catch (publishError, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'lut.failure_status_publish_failed',
        error: publishError,
        stackTrace: stackTrace,
      );
    }
  }

  void dispose() {
    _identifyTimer?.cancel();
    _identifyTimer = null;
  }
}
