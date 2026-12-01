import 'dart:async';

import 'package:zynko_core/zynko_core.dart';

typedef CameraDiscoveryPoll = Future<DiscoveredCamera?> Function({
  required BigInt timeoutMs,
});

/// Owns the polling loop for native LAN discovery.
class HubCameraDiscovery {
  HubCameraDiscovery({
    CameraDiscoveryPoll? poll,
    this.interval = const Duration(milliseconds: 100),
  }) : _poll = poll ?? browseNextCamera;

  final CameraDiscoveryPoll _poll;
  final Duration interval;
  StreamSubscription<void>? _subscription;
  bool _isScanning = false;
  bool _pollInFlight = false;
  int _generation = 0;

  bool get isScanning => _isScanning;

  Future<void> start({
    required int pollTimeoutMs,
    required void Function(DiscoveredCamera camera) onCamera,
    required Future<void> Function(Object error) onError,
  }) async {
    if (_isScanning) return;
    _isScanning = true;
    final generation = ++_generation;
    _subscription = Stream<void>.periodic(interval).listen((_) async {
      if (!_isCurrentGeneration(generation) || _pollInFlight) return;
      _pollInFlight = true;
      try {
        final camera = await _poll(timeoutMs: BigInt.from(pollTimeoutMs));
        if (_isCurrentGeneration(generation) && camera != null) {
          onCamera(camera);
        }
      } catch (error) {
        if (!_isCurrentGeneration(generation)) return;
        _isScanning = false;
        await stop();
        await onError(error);
      } finally {
        _pollInFlight = false;
      }
    });
  }

  Future<void> stop() async {
    _generation++;
    _isScanning = false;
    await _subscription?.cancel();
    _subscription = null;
  }

  bool _isCurrentGeneration(int generation) =>
      _isScanning && generation == _generation;
}
