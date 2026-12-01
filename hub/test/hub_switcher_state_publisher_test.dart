import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'package:control_hub/hub_switcher_state_publisher.dart';

void main() {
  test(
    'broadcasts the same snapshot locally and remotely, then persists',
    () async {
      final stateOut = StreamController<Map<String, dynamic>>.broadcast();
      final diagnostics = DiagnosticsService();
      final logger = ZynkoLogger(diagnostics: diagnostics, name: 'test');
      final received = <Map<String, dynamic>>[];
      final subscription = stateOut.stream.listen(received.add);
      final remotePayloads = <Map<String, dynamic>>[];
      var persistCalls = 0;
      final publisher = HubSwitcherStatePublisher(
        stateOut: stateOut,
        payloadFor: ({source = 'hub'}) => {
          'source': source,
          'program': 'cam-1',
        },
        serverIsActive: () => true,
        sendRemote: (stateJson) async =>
            remotePayloads.add(jsonDecode(stateJson) as Map<String, dynamic>),
        schedulePersistence: () => persistCalls++,
        logger: logger,
      );

      publisher.broadcast(source: 'camera-join');
      await Future<void>.delayed(Duration.zero);

      expect(received, [
        {'source': 'camera-join', 'program': 'cam-1'},
      ]);
      expect(remotePayloads, received);
      expect(persistCalls, 1);
      expect(diagnostics.events, isEmpty);
      await subscription.cancel();
      await stateOut.close();
    },
  );

  test(
    'remote publication failure is logged without breaking local state',
    () async {
      final stateOut = StreamController<Map<String, dynamic>>.broadcast();
      final diagnostics = DiagnosticsService();
      final logger = ZynkoLogger(diagnostics: diagnostics, name: 'test');
      final received = <Map<String, dynamic>>[];
      final subscription = stateOut.stream.listen(received.add);
      var persistCalls = 0;
      final publisher = HubSwitcherStatePublisher(
        stateOut: stateOut,
        payloadFor: ({source = 'hub'}) => {'source': source},
        serverIsActive: () => true,
        sendRemote: (_) async => throw StateError('endpoint is closing'),
        schedulePersistence: () => persistCalls++,
        logger: logger,
      );

      publisher.broadcast(source: 'hub');
      await Future<void>.delayed(Duration.zero);

      expect(received, [
        {'source': 'hub'},
      ]);
      expect(persistCalls, 1);
      expect(
        diagnostics.events.map((event) => event.event),
        contains('switcher.publish_failed'),
      );
      await subscription.cancel();
      await stateOut.close();
    },
  );

  test(
    'does not send remote snapshots when the controller server is inactive',
    () async {
      final stateOut = StreamController<Map<String, dynamic>>.broadcast();
      final diagnostics = DiagnosticsService();
      var remoteCalls = 0;
      var persistCalls = 0;
      final publisher = HubSwitcherStatePublisher(
        stateOut: stateOut,
        payloadFor: ({source = 'hub'}) => {'source': source},
        serverIsActive: () => false,
        sendRemote: (_) async {
          remoteCalls++;
        },
        schedulePersistence: () => persistCalls++,
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      );

      publisher.broadcast(source: 'hub');

      expect(remoteCalls, 0);
      expect(persistCalls, 1);
      expect(diagnostics.events, isEmpty);
      await stateOut.close();
    },
  );
}
