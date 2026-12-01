import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';
import 'clock_sync.dart';
import 'hub_camera_response_mapper.dart';

typedef HubCameraRequest = Future<String> Function(
  BigInt handle,
  String name,
  String payloadJson,
);

/// Measures and applies the best camera clock offset from bounded NTP samples.
class HubCameraClockSyncService {
  HubCameraClockSyncService({
    required this.cameras,
    required this.request,
    required this.emit,
    this.logger,
  });

  final Map<String, HubCamera> cameras;
  final HubCameraRequest request;
  final void Function() emit;
  final ZynkoLogger? logger;
  final Set<String> _inFlight = {};

  Future<ZynkoResult<ClockSyncEstimate?>> synchronize(
    String cameraId, {
    int sampleCount = 10,
  }) async {
    final camera = cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null) {
      return const ZynkoResult<ClockSyncEstimate?>.failure(
        ZynkoFailure(
          code: 'camera.not_found',
          message: 'Camera was not found.',
        ),
      );
    }
    if (handle == null) {
      return const ZynkoResult<ClockSyncEstimate?>.failure(
        ZynkoFailure(
          code: 'camera.not_connected',
          message: 'Camera is not connected.',
        ),
      );
    }
    if (!_inFlight.add(cameraId)) {
      return ZynkoSuccess<ClockSyncEstimate?>(camera.clockSync);
    }
    final samples = <ClockSyncSample>[];
    var failedSamples = 0;
    Object? lastSampleError;
    try {
      for (var index = 0; index < sampleCount.clamp(1, 10); index++) {
        final hubSendMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        try {
          final raw = await request(
            handle,
            'time.sync',
            jsonEncode({'client_send_ms': hubSendMs}),
          );
          final hubReceiveMs = DateTime.now().toUtc().millisecondsSinceEpoch;
          final payload = HubCameraResponseMapper.decodePayload(raw);
          final echoedSendMs = (payload['client_send_ms'] as num?)?.toInt();
          final cameraReceiveMs = (payload['server_receive_ms'] as num?)
              ?.toInt();
          final cameraSendMs = (payload['server_send_ms'] as num?)?.toInt();
          if (echoedSendMs != hubSendMs ||
              cameraReceiveMs == null ||
              cameraSendMs == null) {
            continue;
          }
          samples.add(
            ClockSyncSample.fromFourTimestamps(
              hubSendMs: hubSendMs,
              cameraReceiveMs: cameraReceiveMs,
              cameraSendMs: cameraSendMs,
              hubReceiveMs: hubReceiveMs,
            ),
          );
        } catch (error, stackTrace) {
          // Preserve any prior estimate if one exchange is lost or rejected.
          failedSamples++;
          lastSampleError = error;
          logger?.log(
            Level.FINE,
            'camera.clock_sample_failed',
            fields: {'cameraId': cameraId},
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      if (samples.isEmpty) {
        logger?.log(
          Level.WARNING,
          'camera.clock_sync_no_valid_samples',
          fields: {
            'cameraId': cameraId,
            'requestedSamples': sampleCount.clamp(1, 10),
            'failedSamples': failedSamples,
          },
          error: lastSampleError,
        );
        return const ZynkoResult<ClockSyncEstimate?>.failure(
          ZynkoFailure(
            code: 'camera.clock_sync_no_valid_samples',
            message: 'Could not synchronize the camera clock. The previous estimate was kept.',
          ),
        );
      }
      final estimate = ClockSyncEstimate.bestOf(samples);
      try {
        await request(
          handle,
          'clock.offset.set',
          jsonEncode({
            'offset_ms': estimate.cameraMinusHubOffsetMs,
            'round_trip_ms': estimate.roundTripMs,
            'measured_at': estimate.measuredAt.toUtc().toIso8601String(),
          }),
        );
      } catch (error, stackTrace) {
        // An older camera build can keep streaming with its synthesized clock.
        logger?.log(
          Level.WARNING,
          'camera.clock_offset_apply_failed',
          fields: {'cameraId': cameraId, 'sampleCount': estimate.sampleCount},
          error: error,
          stackTrace: stackTrace,
        );
      }
      final current = cameras[cameraId];
      if (current != null) {
        cameras[cameraId] = current.copyWith(clockSync: estimate);
        emit();
      }
      return ZynkoSuccess<ClockSyncEstimate?>(estimate);
    } finally {
      _inFlight.remove(cameraId);
    }
  }
}
