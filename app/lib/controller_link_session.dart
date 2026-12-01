// ignore_for_file: prefer_initializing_formals

import 'dart:async';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'controller_mode_platform.dart';

/// Owns the controller's native Hub handle and event subscription lifecycle.
class ControllerLinkSession {
  ControllerLinkSession({
    required ControllerModePlatform platform,
    required void Function(HubEvent event) onEvent,
    required void Function(Object error) onEventError,
    DiagnosticsService? diagnostics,
  }) : _platform = platform,
       _onEvent = onEvent,
       _onEventError = onEventError,
       _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'camera.controller_link',
             );

  final ControllerModePlatform _platform;
  final void Function(HubEvent event) _onEvent;
  final void Function(Object error) _onEventError;
  final ZynkoLogger? _logger;

  BigInt? _handle;
  StreamSubscription<HubEvent>? _events;

  BigInt? get handle => _handle;

  Future<ZynkoResult<BigInt>> connect({
    required String url,
    required String token,
    required String pinnedFingerprint,
  }) async {
    await disconnect();
    try {
      final handle = await _platform.connect(
        url: url,
        token: token,
        pinnedFingerprint: pinnedFingerprint,
      );
      _handle = handle;
      _events = _platform
          .events(handle)
          .listen(_onEvent, onError: _handleEventError);
      return ZynkoResult.success(handle);
    } catch (error, stackTrace) {
      final failedHandle = _handle;
      _events = null;
      _handle = null;
      if (failedHandle != null) {
        try {
          await _platform.disconnect(failedHandle);
        } catch (cleanupError, cleanupStackTrace) {
          _logger?.log(
            Level.WARNING,
            'controller.link_connect_rollback_failed',
            error: cleanupError,
            stackTrace: cleanupStackTrace,
          );
        }
      }
      _logger?.log(
        Level.WARNING,
        'controller.link_connect_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.link_connect_failed',
          message: 'Could not connect to the Hub.',
        ),
      );
    }
  }

  Future<ZynkoResult<void>> disconnect() async {
    final subscription = _events;
    _events = null;
    if (subscription != null) {
      try {
        await subscription.cancel();
      } catch (error, stackTrace) {
        _logger?.log(
          Level.WARNING,
          'controller.event_subscription_cancel_failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    final handle = _handle;
    _handle = null;
    if (handle == null) return const ZynkoResult.success(null);
    try {
      await _platform.disconnect(handle);
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'controller.link_disconnect_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.link_disconnect_failed',
          message: 'The Hub connection could not be closed cleanly.',
        ),
      );
    }
  }

  Future<void> dispose() async {
    await disconnect();
  }

  void _handleEventError(Object error, StackTrace stackTrace) {
    _logger?.log(
      Level.WARNING,
      'controller.event_stream_failed',
      error: error,
      stackTrace: stackTrace,
    );
    _onEventError(error);
  }
}
