import 'dart:async';

import 'package:control_hub/hub_camera_link_lifecycle.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

void main() {
  test('only one connection attempt can be in flight per camera', () async {
    final lifecycle = HubCameraLinkLifecycle(
      canReconnect: (_) => true,
      onReconnect: (_) {},
    );

    expect(lifecycle.beginConnect('camera-a'), isTrue);
    expect(lifecycle.beginConnect('camera-a'), isFalse);
    expect(lifecycle.beginConnect('camera-b'), isTrue);
    lifecycle.endConnect('camera-a');
    expect(lifecycle.beginConnect('camera-a'), isTrue);

    await lifecycle.dispose();
    expect(lifecycle.beginConnect('camera-c'), isFalse);
  });

  test(
    'reconnect uses exponential delay and allows one timer per camera',
    () async {
      final delays = <Duration>[];
      final callbacks = <String>[];
      final lifecycle = HubCameraLinkLifecycle(
        canReconnect: (_) => true,
        onReconnect: callbacks.add,
        retryDelay: (attempt) {
          final delay = Duration(milliseconds: attempt * 10);
          delays.add(delay);
          return delay;
        },
      );

      lifecycle.scheduleReconnect('camera-a');
      lifecycle.scheduleReconnect('camera-a');
      expect(delays, [const Duration(milliseconds: 10)]);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(callbacks, ['camera-a']);

      lifecycle.scheduleReconnect('camera-a');
      expect(delays.last, const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(callbacks, ['camera-a', 'camera-a']);
      await lifecycle.dispose();
    },
  );

  test(
    'manual disconnect and eligibility prevent delayed reconnects',
    () async {
      var eligible = true;
      final callbacks = <String>[];
      final lifecycle = HubCameraLinkLifecycle(
        canReconnect: (_) => eligible,
        onReconnect: callbacks.add,
        retryDelay: (_) => const Duration(milliseconds: 10),
      );

      lifecycle.scheduleReconnect('manual');
      lifecycle.markManualDisconnect('manual');
      lifecycle.scheduleReconnect('manual');
      lifecycle.scheduleReconnect('removed');
      eligible = false;
      await Future<void>.delayed(const Duration(milliseconds: 15));

      expect(callbacks, isEmpty);
      await lifecycle.dispose();
    },
  );

  test(
    'marking a link connected resets retry backoff and manual suppression',
    () async {
      final delays = <Duration>[];
      var calls = 0;
      final lifecycle = HubCameraLinkLifecycle(
        canReconnect: (_) => true,
        onReconnect: (_) => calls++,
        retryDelay: (attempt) {
          final delay = Duration(milliseconds: attempt * 10);
          delays.add(delay);
          return delay;
        },
      );

      lifecycle.markManualDisconnect('camera');
      lifecycle.scheduleReconnect('camera');
      expect(delays, isEmpty);
      lifecycle.markConnected('camera');
      lifecycle.scheduleReconnect('camera');
      expect(delays, [const Duration(milliseconds: 10)]);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(calls, 1);
      await lifecycle.dispose();
    },
  );

  test('dispose cancels subscriptions and pending reconnects', () async {
    final events = StreamController<HubEvent>();
    final lifecycle = HubCameraLinkLifecycle(
      canReconnect: (_) => true,
      onReconnect: (_) => fail('disposed reconnect must not run'),
      retryDelay: (_) => const Duration(milliseconds: 20),
    );
    lifecycle.replaceEventSubscription('camera', events.stream.listen((_) {}));
    lifecycle.scheduleReconnect('camera');

    await lifecycle.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(lifecycle.hasEventSubscription('camera'), isFalse);
    expect(events.hasListener, isFalse);
    await events.close();
  });
}
