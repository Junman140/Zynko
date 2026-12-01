import 'dart:async';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

typedef CameraServerCommandHandler = void Function(String command);
typedef CameraServerErrorHandler = void Function(Object error);

abstract interface class CameraHubConnectionPlatform {
  Future<CameraServerInfo> start({
    required String cameraId,
    required String name,
    required String platform,
    required String model,
    required String capabilitiesJson,
    required String stateJson,
    required int port,
  });

  Future<void> stop();
  Stream<String> commands();
}

class ZynkoCameraHubConnectionPlatform implements CameraHubConnectionPlatform {
  const ZynkoCameraHubConnectionPlatform();

  @override
  Future<CameraServerInfo> start({
    required String cameraId,
    required String name,
    required String platform,
    required String model,
    required String capabilitiesJson,
    required String stateJson,
    required int port,
  }) => startCameraServer(
    cameraId: cameraId,
    name: name,
    platform: platform,
    model: model,
    capabilitiesJson: capabilitiesJson,
    stateJson: stateJson,
    port: port,
  );

  @override
  Future<void> stop() => stopCameraServer();

  @override
  Stream<String> commands() => subscribeRemoteCameraCommands();
}

/// Owns the camera-to-hub endpoint and its remote-command/health lifecycles.
class CameraHubConnectionSession {
  CameraHubConnectionSession({
    required this.connectionPlatform,
    required this.onCommand,
    required this.onCommandError,
    required this.publishHealth,
    void Function()? onChanged,
    DiagnosticsService? diagnostics,
  }) : onChanged = onChanged ?? _noop,
       _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'camera.hub_connection',
             );

  final CameraHubConnectionPlatform connectionPlatform;
  final CameraServerCommandHandler onCommand;
  final CameraServerErrorHandler onCommandError;
  final Future<void> Function() publishHealth;
  final void Function() onChanged;
  final ZynkoLogger? _logger;

  CameraServerInfo? info;
  StreamSubscription<String>? _commandSubscription;
  Timer? _healthTimer;

  Future<CameraServerInfo> start({
    required String cameraId,
    required String name,
    required String platform,
    required String model,
    required String capabilitiesJson,
    required String stateJson,
    int port = 9471,
  }) async {
    final existing = info;
    if (existing != null) return existing;
    try {
      final server = await connectionPlatform.start(
        cameraId: cameraId,
        name: name,
        platform: platform,
        model: model,
        capabilitiesJson: capabilitiesJson,
        stateJson: stateJson,
        port: port,
      );
      info = server;
      onChanged();
      _commandSubscription = connectionPlatform.commands().listen(
        onCommand,
        onError: (Object error) => onCommandError(error),
      );
      _healthTimer?.cancel();
      _healthTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(publishHealth()),
      );
      return server;
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'hub_endpoint.startup_failed',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        await stop(force: true);
      } catch (cleanupError, cleanupStackTrace) {
        _logger?.log(
          Level.WARNING,
          'hub_endpoint.startup_rollback_failed',
          error: cleanupError,
          stackTrace: cleanupStackTrace,
        );
        // Preserve the startup error while attempting endpoint cleanup.
      }
      rethrow;
    }
  }

  Future<void> stop({bool force = false}) async {
    if (info == null && !force) return;
    _healthTimer?.cancel();
    _healthTimer = null;
    await _commandSubscription?.cancel();
    _commandSubscription = null;
    try {
      await connectionPlatform.stop();
    } finally {
      info = null;
      onChanged();
    }
  }

  void dispose() {
    _healthTimer?.cancel();
    _healthTimer = null;
    unawaited(_commandSubscription?.cancel());
    _commandSubscription = null;
    if (info != null) unawaited(connectionPlatform.stop());
    info = null;
  }

  static void _noop() {}
}
