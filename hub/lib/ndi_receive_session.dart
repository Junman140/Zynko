import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

abstract interface class NdiReceivePlatform {
  bool get isAvailable;
  String? get error;

  Future<List<NdiSource>> listSources({required int timeoutMs});
  Future<BigInt> startReceive({required String sourceName});
  void stopReceive({required BigInt handle});
  NdiReceiveStatus receiveStatus({required BigInt handle});
  void setAudioControl({
    required BigInt handle,
    required double gain,
    required bool muted,
    required int delayMs,
  });
  Future<NdiVideoFrame?> latestThumbnail({
    required BigInt handle,
    required int maxWidth,
    required int maxHeight,
  });
}

class NativeNdiReceivePlatform implements NdiReceivePlatform {
  const NativeNdiReceivePlatform();

  @override
  bool get isAvailable => ndiSdkAvailable();

  @override
  String? get error => ndiSdkError();

  @override
  Future<List<NdiSource>> listSources({required int timeoutMs}) =>
      ndiListSources(timeoutMs: timeoutMs);

  @override
  Future<BigInt> startReceive({required String sourceName}) =>
      ndiStartReceive(sourceName: sourceName);

  @override
  void stopReceive({required BigInt handle}) => ndiStopReceive(handle: handle);

  @override
  NdiReceiveStatus receiveStatus({required BigInt handle}) =>
      ndiReceiveStatus(handle: handle);

  @override
  void setAudioControl({
    required BigInt handle,
    required double gain,
    required bool muted,
    required int delayMs,
  }) => ndiSetAudioControl(
    handle: handle,
    gain: gain,
    muted: muted,
    delayMs: delayMs,
  );

  @override
  Future<NdiVideoFrame?> latestThumbnail({
    required BigInt handle,
    required int maxWidth,
    required int maxHeight,
  }) => ndiLatestThumbnail(
    handle: handle,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}

class NdiReceiveStatusSnapshot {
  const NdiReceiveStatusSnapshot({
    required this.statuses,
    required this.disconnectedSources,
    this.error,
  });

  final Map<String, NdiReceiveStatus> statuses;
  final List<String> disconnectedSources;
  final String? error;
}

/// Owns active NDI receiver handles and samples signal status/FPS independently
/// of widget lifecycle and frame rendering.
class NdiReceiveSession {
  NdiReceiveSession({
    required this.platform,
    this.logger,
    this.maxReceivers = 5,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final NdiReceivePlatform platform;
  final ZynkoLogger? logger;
  final int maxReceivers;
  final DateTime Function() _clock;
  final Map<String, BigInt> receivers = {};
  final Map<String, NdiReceiveStatus> statuses = {};
  final Map<String, int> receiveFps = {};
  final Map<String, BigInt> _lastThumbnailFrames = {};
  final Map<String, int> _lastStatusFrames = {};
  final Map<String, DateTime> _lastStatusSampleAt = {};
  final Set<String> _startingSources = {};
  final Set<String> _cancelledStarts = {};
  bool _disposed = false;

  bool get isAvailable => !_disposed && platform.isAvailable;
  String? get platformError => platform.error;

  Future<List<NdiSource>> listSources({int timeoutMs = 100}) =>
      platform.listSources(timeoutMs: timeoutMs);

  Future<ZynkoResult<BigInt>> startReceive(String sourceName) async {
    if (_disposed) {
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'ndi.receive_session_disposed',
          message: 'NDI receiver is unavailable. Reopen the Inputs view.',
        ),
      );
    }
    final current = receivers[sourceName];
    if (current != null) return ZynkoResult.success(current);
    if (!_startingSources.add(sourceName)) {
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'ndi.receiver_start_in_progress',
          message: 'This NDI source is already starting.',
        ),
      );
    }
    if (receivers.length + _startingSources.length > maxReceivers) {
      _startingSources.remove(sourceName);
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'ndi.receiver_capacity_reached',
          message:
              'All NDI receiver slots are in use. Stop an input and retry.',
        ),
      );
    }
    try {
      final handle = await platform.startReceive(sourceName: sourceName);
      if (_disposed || _cancelledStarts.remove(sourceName)) {
        platform.stopReceive(handle: handle);
        if (_disposed) {
          return const ZynkoResult.failure(
            ZynkoFailure(
              code: 'ndi.receive_session_disposed',
              message: 'NDI receiver is unavailable. Reopen the Inputs view.',
            ),
          );
        }
        return const ZynkoResult.failure(
          ZynkoFailure(
            code: 'ndi.receiver_start_cancelled',
            message: 'NDI receiver startup was cancelled.',
          ),
        );
      }
      receivers[sourceName] = handle;
      return ZynkoResult.success(handle);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'ndi.receiver_start_failed',
        fields: {'source': sourceName},
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'ndi.receiver_start_failed',
          message:
              'Could not start the NDI receiver. Check the source and retry.',
        ),
      );
    } finally {
      _startingSources.remove(sourceName);
    }
  }

  ZynkoResult<bool> stopReceive(String sourceName) {
    final handle = receivers[sourceName];
    if (handle == null) {
      if (_startingSources.contains(sourceName)) {
        _cancelledStarts.add(sourceName);
        return const ZynkoResult.success(true);
      }
      return const ZynkoResult.success(false);
    }
    try {
      platform.stopReceive(handle: handle);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'ndi.receiver_stop_failed',
        fields: {'source': sourceName},
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'ndi.receiver_stop_failed',
          message: 'Could not stop the NDI receiver cleanly.',
        ),
      );
    }
    receivers.remove(sourceName);
    statuses.remove(sourceName);
    receiveFps.remove(sourceName);
    _lastThumbnailFrames.remove(sourceName);
    _lastStatusFrames.remove(sourceName);
    _lastStatusSampleAt.remove(sourceName);
    return const ZynkoResult.success(true);
  }

  bool setAudioControl(
    String sourceName, {
    required double gain,
    required bool muted,
    required int delayMs,
  }) {
    final handle = receivers[sourceName];
    if (_disposed || handle == null) return false;
    platform.setAudioControl(
      handle: handle,
      gain: gain,
      muted: muted,
      delayMs: delayMs,
    );
    return true;
  }

  NdiReceiveStatusSnapshot refreshStatuses() {
    final sampledAt = _clock();
    final updated = <String, NdiReceiveStatus>{};
    String? firstError;
    for (final entry in receivers.entries) {
      try {
        final current = platform.receiveStatus(handle: entry.value);
        updated[entry.key] = current;
        final frames = current.framesReceived.toInt();
        final previousFrames = _lastStatusFrames[entry.key];
        final previousAt = _lastStatusSampleAt[entry.key];
        if (!current.connected) {
          _resetMeasurements(entry.key);
        } else if (previousFrames != null && previousAt != null) {
          final elapsedMs = sampledAt.difference(previousAt).inMilliseconds;
          if (elapsedMs >= 900 && frames >= previousFrames) {
            receiveFps[entry.key] =
                ((frames - previousFrames) * 1000 / elapsedMs).round();
            _lastStatusFrames[entry.key] = frames;
            _lastStatusSampleAt[entry.key] = sampledAt;
          }
        } else {
          _lastStatusFrames[entry.key] = frames;
          _lastStatusSampleAt[entry.key] = sampledAt;
        }
      } catch (error) {
        logger?.log(
          Level.WARNING,
          'ndi.receiver_status_failed',
          fields: {'source': entry.key},
          error: error,
        );
        firstError ??= 'NDI receiver status is temporarily unavailable.';
      }
    }
    statuses
      ..clear()
      ..addAll(updated);
    final disconnected = updated.entries
        .where((entry) => !entry.value.connected)
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final sourceName in disconnected) {
      _resetMeasurements(sourceName);
    }
    return NdiReceiveStatusSnapshot(
      statuses: Map.unmodifiable(statuses),
      disconnectedSources: disconnected,
      error: firstError,
    );
  }

  void _resetMeasurements(String sourceName) {
    _lastStatusFrames.remove(sourceName);
    _lastStatusSampleAt.remove(sourceName);
    receiveFps.remove(sourceName);
    _lastThumbnailFrames.remove(sourceName);
  }

  Future<NdiVideoFrame?> latestThumbnail(
    String sourceName, {
    int maxWidth = 480,
    int maxHeight = 270,
  }) async {
    final handle = receivers[sourceName];
    if (_disposed || handle == null) return null;
    return platform.latestThumbnail(
      handle: handle,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
  }

  bool hasNewThumbnailFrame(String sourceName, BigInt frameNumber) {
    if (_lastThumbnailFrames[sourceName] == frameNumber) return false;
    _lastThumbnailFrames[sourceName] = frameNumber;
    return true;
  }

  void clearThumbnailFrame(String sourceName) {
    _lastThumbnailFrames.remove(sourceName);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final entry in receivers.entries) {
      try {
        platform.stopReceive(handle: entry.value);
      } catch (error, stackTrace) {
        logger?.log(
          Level.WARNING,
          'ndi.receiver_dispose_failed',
          fields: {'source': entry.key},
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    receivers.clear();
    statuses.clear();
    receiveFps.clear();
    _lastThumbnailFrames.clear();
    _lastStatusFrames.clear();
    _lastStatusSampleAt.clear();
    _startingSources.clear();
    _cancelledStarts.clear();
  }
}
