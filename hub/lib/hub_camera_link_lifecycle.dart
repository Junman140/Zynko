import 'dart:async';

import 'package:zynko_core/zynko_core.dart';

/// Owns per-camera event subscriptions, connection guards, and reconnect timers.
/// Camera state remains in [HubCameraCatalog]; this service owns only the
/// transient resources and retry policy for a live link.
class HubCameraLinkLifecycle {
  HubCameraLinkLifecycle({
    required this.canReconnect,
    required this.onReconnect,
    this.retryDelay = _exponentialRetryDelay,
  });

  final bool Function(String cameraId) canReconnect;
  final void Function(String cameraId) onReconnect;
  final Duration Function(int attempt) retryDelay;

  final Map<String, StreamSubscription<HubEvent>> _eventSubscriptions = {};
  final Map<String, Timer> _reconnectTimers = {};
  final Map<String, int> _reconnectAttempts = {};
  final Set<String> _connecting = {};
  final Set<String> _manualDisconnects = {};
  bool _disposed = false;

  bool get isDisposed => _disposed;

  bool isManualDisconnect(String cameraId) =>
      _manualDisconnects.contains(cameraId);

  bool beginConnect(String cameraId) => !_disposed && _connecting.add(cameraId);

  void endConnect(String cameraId) => _connecting.remove(cameraId);

  bool hasEventSubscription(String cameraId) =>
      _eventSubscriptions.containsKey(cameraId);

  void replaceEventSubscription(
    String cameraId,
    StreamSubscription<HubEvent> subscription,
  ) {
    unawaited(_eventSubscriptions.remove(cameraId)?.cancel());
    if (_disposed) {
      unawaited(subscription.cancel());
      return;
    }
    _eventSubscriptions[cameraId] = subscription;
  }

  Future<void> cancelEventSubscription(String cameraId) async {
    await _eventSubscriptions.remove(cameraId)?.cancel();
  }

  void clearEventSubscription(String cameraId) {
    unawaited(cancelEventSubscription(cameraId));
  }

  void markConnected(String cameraId) {
    _reconnectTimers.remove(cameraId)?.cancel();
    _reconnectAttempts.remove(cameraId);
    _manualDisconnects.remove(cameraId);
  }

  void markAvailable(String cameraId) => _manualDisconnects.remove(cameraId);

  void markManualDisconnect(String cameraId) {
    _manualDisconnects.add(cameraId);
    cancelReconnect(cameraId, resetAttempts: true);
  }

  void cancelReconnect(String cameraId, {bool resetAttempts = false}) {
    _reconnectTimers.remove(cameraId)?.cancel();
    if (resetAttempts) _reconnectAttempts.remove(cameraId);
  }

  void scheduleReconnect(String cameraId) {
    if (_disposed ||
        !canReconnect(cameraId) ||
        _manualDisconnects.contains(cameraId) ||
        _reconnectTimers.containsKey(cameraId)) {
      return;
    }
    final attempt = (_reconnectAttempts[cameraId] ?? 0) + 1;
    _reconnectAttempts[cameraId] = attempt;
    _reconnectTimers[cameraId] = Timer(retryDelay(attempt), () {
      _reconnectTimers.remove(cameraId);
      if (!_disposed &&
          !_manualDisconnects.contains(cameraId) &&
          canReconnect(cameraId)) {
        onReconnect(cameraId);
      }
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final timer in _reconnectTimers.values) {
      timer.cancel();
    }
    _reconnectTimers.clear();
    _reconnectAttempts.clear();
    _connecting.clear();
    _manualDisconnects.clear();
    final subscriptions = _eventSubscriptions.values.toList();
    _eventSubscriptions.clear();
    await Future.wait(
      subscriptions.map((subscription) => subscription.cancel()),
    );
  }

  static Duration _exponentialRetryDelay(int attempt) {
    final seconds = (1 << (attempt - 1).clamp(0, 5).toInt())
        .clamp(1, 30)
        .toInt();
    return Duration(seconds: seconds);
  }
}
