import 'dart:convert';

import 'package:control_hub/hub_ndi_diagnostics_publisher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  group('HubNdiDiagnosticsPublisher', () {
    test('publishes diagnostics to the active endpoint', () async {
      final diagnostics = DiagnosticsService();
      final received = <Map<String, dynamic>>[];
      final publisher = HubNdiDiagnosticsPublisher(
        serverIsActive: () => true,
        payloadFor: () => {'source': 'ndi-diagnostics'},
        sendRemote: (stateJson) async {
          received.add(jsonDecode(stateJson) as Map<String, dynamic>);
        },
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      );

      publisher.publish();
      await Future<void>.delayed(Duration.zero);

      expect(received, [
        {'source': 'ndi-diagnostics'},
      ]);
      expect(diagnostics.events, isEmpty);
    });

    test('skips publication while the endpoint is inactive', () {
      final diagnostics = DiagnosticsService();
      var payloadCalls = 0;
      var sendCalls = 0;
      final publisher = HubNdiDiagnosticsPublisher(
        serverIsActive: () => false,
        payloadFor: () {
          payloadCalls++;
          return {};
        },
        sendRemote: (_) async {
          sendCalls++;
        },
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      );

      publisher.publish();

      expect(payloadCalls, 0);
      expect(sendCalls, 0);
      expect(diagnostics.events, isEmpty);
    });

    test('isolates payload and remote-send failures in diagnostics', () async {
      final diagnostics = DiagnosticsService();
      final logger = ZynkoLogger(diagnostics: diagnostics, name: 'test');
      final payloadFailure = HubNdiDiagnosticsPublisher(
        serverIsActive: () => true,
        payloadFor: () => throw StateError('bad payload'),
        sendRemote: (_) async {},
        logger: logger,
      );
      final sendFailure = HubNdiDiagnosticsPublisher(
        serverIsActive: () => true,
        payloadFor: () => {'source': 'ndi-diagnostics'},
        sendRemote: (_) async => throw StateError('endpoint closed'),
        logger: logger,
      );

      payloadFailure.publish();
      sendFailure.publish();
      await Future<void>.delayed(Duration.zero);

      expect(
        diagnostics.events.map((event) => event.event),
        containsAll([
          'ndi.diagnostics_payload_failed',
          'ndi.diagnostics_publish_failed',
        ]),
      );
    });
  });
}
