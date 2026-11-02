class ClockSyncSample {
  const ClockSyncSample({
    required this.cameraMinusHubOffsetMs,
    required this.roundTripMs,
  });

  /// NTP-style offset: a positive value means the camera clock is ahead of the hub.
  final double cameraMinusHubOffsetMs;
  final double roundTripMs;

  static ClockSyncSample fromFourTimestamps({
    required int hubSendMs,
    required int cameraReceiveMs,
    required int cameraSendMs,
    required int hubReceiveMs,
  }) {
    if (hubReceiveMs < hubSendMs || cameraSendMs < cameraReceiveMs) {
      throw ArgumentError('Clock timestamps must be monotonic on each device');
    }
    final networkRoundTrip =
        (hubReceiveMs - hubSendMs) - (cameraSendMs - cameraReceiveMs);
    if (networkRoundTrip < -2) {
      throw ArgumentError('Clock sample has an invalid negative round trip');
    }
    final offset =
        ((cameraReceiveMs - hubSendMs) + (cameraSendMs - hubReceiveMs)) / 2.0;
    return ClockSyncSample(
      cameraMinusHubOffsetMs: offset,
      roundTripMs: networkRoundTrip.clamp(0, 1 << 31).toDouble(),
    );
  }
}

class ClockSyncEstimate {
  const ClockSyncEstimate({
    required this.cameraMinusHubOffsetMs,
    required this.roundTripMs,
    required this.sampleCount,
    required this.measuredAt,
  });

  final double cameraMinusHubOffsetMs;
  final double roundTripMs;
  final int sampleCount;
  final DateTime measuredAt;

  factory ClockSyncEstimate.bestOf(Iterable<ClockSyncSample> samples) {
    final collected = samples.toList(growable: false);
    if (collected.isEmpty) {
      throw ArgumentError('At least one clock sample is required');
    }
    final best = collected.reduce(
      (current, candidate) =>
          candidate.roundTripMs < current.roundTripMs ? candidate : current,
    );
    return ClockSyncEstimate(
      cameraMinusHubOffsetMs: best.cameraMinusHubOffsetMs,
      roundTripMs: best.roundTripMs,
      sampleCount: collected.length,
      measuredAt: DateTime.now().toUtc(),
    );
  }

  String get summary =>
      'Clock ${cameraMinusHubOffsetMs >= 0 ? '+' : ''}${cameraMinusHubOffsetMs.toStringAsFixed(1)} ms • RTT ${roundTripMs.toStringAsFixed(1)} ms';
}
