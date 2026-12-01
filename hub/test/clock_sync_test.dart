import 'dart:convert';

import 'package:control_hub/clock_sync.dart';
import 'package:control_hub/hub_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('four timestamps estimate camera-minus-hub offset and network RTT', () {
    final sample = ClockSyncSample.fromFourTimestamps(
      hubSendMs: 1000,
      cameraReceiveMs: 1010,
      cameraSendMs: 1012,
      hubReceiveMs: 1008,
    );
    expect(sample.cameraMinusHubOffsetMs, 7);
    expect(sample.roundTripMs, 6);
  });

  test('best-of-ten retains the sample with the lowest network RTT', () {
    final samples = [
      const ClockSyncSample(cameraMinusHubOffsetMs: 45, roundTripMs: 40),
      const ClockSyncSample(cameraMinusHubOffsetMs: 12, roundTripMs: 8),
      const ClockSyncSample(cameraMinusHubOffsetMs: 31, roundTripMs: 22),
    ];
    final estimate = ClockSyncEstimate.bestOf(samples);
    expect(estimate.cameraMinusHubOffsetMs, 12);
    expect(estimate.roundTripMs, 8);
    expect(estimate.sampleCount, 3);
  });

  test('rejects non-monotonic local timestamps', () {
    expect(
      () => ClockSyncSample.fromFourTimestamps(
        hubSendMs: 100,
        cameraReceiveMs: 105,
        cameraSendMs: 110,
        hubReceiveMs: 90,
      ),
      throwsArgumentError,
    );
  });

  test(
    'controller samples time.sync ten times and stores the best estimate',
    () async {
      var syncRequests = 0;
      final appliedOffsets = <double>[];
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (_, _) async => BigInt.from(15),
        cameraRequestOverride: (handle, name, payloadJson) async {
          expect(handle, BigInt.from(15));
          final payload = jsonDecode(payloadJson) as Map<String, dynamic>;
          if (name == 'time.sync') {
            syncRequests++;
            final hubSend = (payload['client_send_ms'] as num).toInt();
            return jsonEncode({
              'client_send_ms': hubSend,
              'server_receive_ms': hubSend + 5,
              'server_send_ms': hubSend + 6,
            });
          }
          expect(name, 'clock.offset.set');
          appliedOffsets.add((payload['offset_ms'] as num).toDouble());
          return jsonEncode({'accepted': true});
        },
      );
      controller.addManual('clock-camera', '10.0.0.8', 9200);
      await controller.connect('clock-camera', token: 'test-token');

      final syncResult = await controller.synchronizeCameraClock(
        'clock-camera',
      );

      expect(syncRequests, 10);
      expect(appliedOffsets, hasLength(1));
      expect(syncResult, isA<ZynkoSuccess<ClockSyncEstimate?>>());
      final estimate = (syncResult as ZynkoSuccess<ClockSyncEstimate?>).value!;
      expect(estimate.sampleCount, 10);
      expect(estimate.cameraMinusHubOffsetMs, greaterThan(0));
      expect(estimate.roundTripMs, greaterThanOrEqualTo(0));
      expect(appliedOffsets.single, estimate.cameraMinusHubOffsetMs);
      expect(controller.clockSyncFor('clock-camera'), same(estimate));
      controller.dispose();
    },
  );

  test(
    'clock sync returns a safe typed failure when every sample fails',
    () async {
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (_, _) async => BigInt.from(15),
        cameraRequestOverride: (_, name, _) async {
          if (name == 'time.sync') {
            throw StateError('private timing transport detail');
          }
          return '{"ok":true,"payload":{}}';
        },
      );
      controller.addManual('clock-offline', '10.0.0.9', 9200);
      await controller.connect('clock-offline', token: 'test-token');

      final result = await controller.synchronizeCameraClock(
        'clock-offline',
        sampleCount: 2,
      );

      expect(result, isA<ZynkoFailureResult<ClockSyncEstimate?>>());
      expect(
        (result as ZynkoFailureResult<ClockSyncEstimate?>).failure.code,
        'camera.clock_sync_no_valid_samples',
      );
      expect(result.failure.message, isNot(contains('private timing')));
      expect(controller.clockSyncFor('clock-offline'), isNull);
      controller.dispose();
    },
  );
}
