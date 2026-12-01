import 'dart:async';
import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

typedef HubSwitcherPayloadFactory = Map<String, dynamic> Function({
  String source,
});
typedef HubSwitcherStateSend = Future<void> Function(String stateJson);

/// Publishes switcher snapshots locally and to the remote controller endpoint.
class HubSwitcherStatePublisher {
  HubSwitcherStatePublisher({
    required this.stateOut,
    required this.payloadFor,
    required this.serverIsActive,
    required this.sendRemote,
    required this.schedulePersistence,
    required this.logger,
  });

  final StreamController<Map<String, dynamic>> stateOut;
  final HubSwitcherPayloadFactory payloadFor;
  final bool Function() serverIsActive;
  final HubSwitcherStateSend sendRemote;
  final void Function() schedulePersistence;
  final ZynkoLogger logger;

  void broadcast({String source = 'hub'}) {
    final payload = payloadFor(source: source);
    if (!stateOut.isClosed) stateOut.add(payload);
    if (serverIsActive()) unawaited(_sendRemote(payload, source));
    schedulePersistence();
  }

  Future<void> _sendRemote(Map<String, dynamic> payload, String source) async {
    try {
      await sendRemote(jsonEncode(payload));
    } catch (error, stackTrace) {
      logger.log(
        Level.WARNING,
        'switcher.publish_failed',
        fields: {'source': source},
        error: error,
        stackTrace: stackTrace,
      );
      // A closing controller endpoint must not interrupt local switching.
    }
  }
}
