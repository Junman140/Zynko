import 'dart:async';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

abstract interface class HubRemoteControllerServerPlatform {
  Future<ControllerServerInfo> start({
    required String hubId,
    required String name,
    required int port,
  });

  Stream<String> commands();
  Future<void> stop();
}

class NativeHubRemoteControllerServerPlatform
    implements HubRemoteControllerServerPlatform {
  const NativeHubRemoteControllerServerPlatform();

  @override
  Future<ControllerServerInfo> start({
    required String hubId,
    required String name,
    required int port,
  }) => startControllerServer(hubId: hubId, name: name, port: port);

  @override
  Stream<String> commands() => subscribeControllerCommands();

  @override
  Future<void> stop() => stopControllerServer();
}

/// Owns the controller endpoint's socket lifecycle and incoming command stream.
class HubRemoteControllerServerSession {
  HubRemoteControllerServerSession({
    required this.platform,
    required this.onCommand,
    required this.onChanged,
    required this.onStarted,
    this.logger,
  });

  final HubRemoteControllerServerPlatform platform;
  final void Function(String command) onCommand;
  final void Function() onChanged;
  final void Function() onStarted;
  final ZynkoLogger? logger;

  ControllerServerInfo? info;
  String? error;
  bool isStarting = false;
  StreamSubscription<String>? _subscription;

  void setError(Object value) {
    logger?.log(Level.WARNING, 'controller.command_failed', error: value);
    _setSafeError('A controller command could not be processed.');
  }

  void reportFailure(ZynkoFailure failure) {
    _setSafeError(failure.message);
  }

  void _setSafeError(String message) {
    error = message;
    onChanged();
  }

  Future<ZynkoResult<ControllerServerInfo>> start({
    required String hubId,
    int port = 0,
  }) async {
    if (isStarting) {
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.server_start_in_progress',
          message: 'The controller endpoint is already starting.',
        ),
      );
    }
    final currentInfo = info;
    if (currentInfo != null) return ZynkoResult.success(currentInfo);
    isStarting = true;
    error = null;
    onChanged();
    ControllerServerInfo? startedInfo;
    ZynkoFailure? failure;
    try {
      startedInfo = await platform.start(
        hubId: hubId,
        name: 'Zynko Hub',
        port: port,
      );
      info = startedInfo;
      _subscription = platform.commands().listen(
        onCommand,
        onError: (Object streamError, StackTrace stackTrace) {
          logger?.log(
            Level.WARNING,
            'controller.command_stream_failed',
            error: streamError,
            stackTrace: stackTrace,
          );
          _setSafeError('The controller command stream was interrupted.');
        },
      );
      onStarted();
    } catch (startError, stackTrace) {
      logger?.log(
        Level.WARNING,
        'controller.server_start_failed',
        fields: {'port': port},
        error: startError,
        stackTrace: stackTrace,
      );
      error = 'Could not start the controller endpoint.';
      failure = const ZynkoFailure(
        code: 'controller.server_start_failed',
        message: 'Could not start the controller endpoint.',
      );
      info = null;
      try {
        await platform.stop();
      } catch (cleanupError, cleanupStackTrace) {
        logger?.log(
          Level.FINE,
          'controller.server_start_cleanup_failed',
          error: cleanupError,
          stackTrace: cleanupStackTrace,
        );
      }
    } finally {
      isStarting = false;
      onChanged();
    }
    return failure == null
        ? ZynkoResult.success(startedInfo!)
        : ZynkoResult.failure(failure);
  }

  Future<ZynkoResult<void>> stop() async {
    Object? firstError;
    try {
      await _subscription?.cancel();
    } catch (subscriptionError) {
      logger?.log(
        Level.WARNING,
        'controller.command_stream_cancel_failed',
        error: subscriptionError,
      );
      firstError = subscriptionError;
    }
    _subscription = null;
    try {
      await platform.stop();
    } catch (platformError) {
      logger?.log(
        Level.WARNING,
        'controller.server_stop_failed',
        error: platformError,
      );
      firstError ??= platformError;
    }
    if (firstError != null) {
      error = 'Could not stop the controller endpoint cleanly.';
    }
    info = null;
    onChanged();
    return firstError == null
        ? const ZynkoResult.success(null)
        : const ZynkoResult.failure(
            ZynkoFailure(
              code: 'controller.server_stop_failed',
              message: 'Could not stop the controller endpoint cleanly.',
            ),
          );
  }
}
