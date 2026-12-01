import 'dart:async';

/// Owns the transient timers and clock-based progress calculations used by
/// the hub's mix and fade-to-black transitions.
class HubSwitcherTransitionService {
  HubSwitcherTransitionService({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  Timer? _mixTimer;
  Timer? _fadeTimer;
  bool _disposed = false;

  double progress(DateTime? startedAt, double durationMs) {
    if (startedAt == null) return 0;
    return (_clock().difference(startedAt).inMicroseconds / (durationMs * 1000))
        .clamp(0.0, 1.0);
  }

  double fadeAmount({
    required bool transitioning,
    required bool active,
    required DateTime? startedAt,
    required double durationMs,
    required double startAmount,
    required double targetAmount,
  }) {
    if (!transitioning || startedAt == null) return active ? 1 : 0;
    final amountProgress = progress(startedAt, durationMs);
    return startAmount + (targetAmount - startAmount) * amountProgress;
  }

  void scheduleMix(Duration duration, void Function() onComplete) {
    if (_disposed) return;
    _mixTimer?.cancel();
    _mixTimer = Timer(duration, () {
      _mixTimer = null;
      if (!_disposed) onComplete();
    });
  }

  void cancelMix() {
    _mixTimer?.cancel();
    _mixTimer = null;
  }

  void scheduleFade(Duration duration, void Function() onComplete) {
    if (_disposed) return;
    _fadeTimer?.cancel();
    _fadeTimer = Timer(duration, () {
      _fadeTimer = null;
      if (!_disposed) onComplete();
    });
  }

  void cancelFade() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancelMix();
    cancelFade();
  }
}
