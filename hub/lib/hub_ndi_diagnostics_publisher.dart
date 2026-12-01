import 'dart:async';
import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

/// Publishes NDI diagnostics snapshots to an active remote controller.
class HubNdiDiagnosticsPublisher {
  HubNdiDiagnosticsPublisher({
    required this.serverIsActive,
    required this.payloadFor,
    required this.sendRemote,
    required this.logger,
  });

  final bool Function() serverIsActive;
  final Map<String, dynamic> Function() payloadFor;
  final Future<void> Function(String stateJson) sendRemote;
  final ZynkoLogger logger;

  void publish() {
    if (!serverIsActive()) return;
    try {
      final stateJson = jsonEncode(payloadFor());
      unawaited(
        sendRemote(stateJson).catchError((Object error, StackTrace stackTrace) {
          logger.log(
            Level.WARNING,
            'ndi.diagnostics_publish_failed',
            error: error,
            stackTrace: stackTrace,
          );
        }),
      );
    } catch (error, stackTrace) {
      logger.log(
        Level.WARNING,
        'ndi.diagnostics_payload_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
