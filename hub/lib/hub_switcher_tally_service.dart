import 'dart:async';
import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';

typedef HubSwitcherTallyHealthUpdate = void Function(
  String cameraId, {
  required String tally,
  required String source,
});
typedef HubSwitcherTallyAction = void Function(
  String actor, {
  required String action,
  String? inputId,
});
typedef HubSwitcherTallyRequest = Future<String> Function(
  BigInt handle,
  String name,
  String payloadJson,
);

/// Keeps NDI and camera tally state synchronized with switcher bus selection.
class HubSwitcherTallyService {
  const HubSwitcherTallyService({
    required this.cameraFor,
    required this.cameras,
    required this.ndiInputs,
    required this.ndiTallies,
    required this.ndiCameraMappings,
    required this.canSwitch,
    required this.actionsBlocked,
    required this.previewCameraId,
    required this.programCameraId,
    required this.transition,
    required this.transitionToCameraId,
    required this.updateHealth,
    required this.request,
    required this.recordAction,
    required this.broadcast,
    this.logger,
  });

  final HubCamera? Function(String cameraId) cameraFor;
  final Iterable<HubCamera> Function() cameras;
  final Map<String, bool> ndiInputs;
  final Map<String, String> ndiTallies;
  final Map<String, String> ndiCameraMappings;
  final bool Function({String? controllerId}) canSwitch;
  final bool Function() actionsBlocked;
  final String? Function() previewCameraId;
  final String? Function() programCameraId;
  final String Function() transition;
  final String? Function() transitionToCameraId;
  final HubSwitcherTallyHealthUpdate updateHealth;
  final HubSwitcherTallyRequest request;
  final HubSwitcherTallyAction recordAction;
  final void Function({required String source}) broadcast;
  final ZynkoLogger? logger;

  void setTally(String cameraId, String tally, {String? controllerId}) {
    if (!canSwitch(controllerId: controllerId) || actionsBlocked()) return;
    final normalized = switch (tally.toLowerCase()) {
      'program' => 'program',
      'preview' => 'preview',
      _ => 'off',
    };
    if (ndiInputs.containsKey(cameraId)) {
      ndiTallies[cameraId] = normalized;
      broadcast(source: 'switcher');
    } else {
      updateHealth(cameraId, tally: normalized, source: 'switcher');
    }
    _sendCameraTally(cameraId, normalized);
    recordAction(controllerId ?? 'hub', action: 'set-tally', inputId: cameraId);
    broadcast(source: controllerId ?? 'hub');
  }

  void sync({String source = 'switcher', bool force = false}) {
    final preview = previewCameraId();
    final program = programCameraId();
    final mixing = transition() == 'mix';
    final transitionTo = transitionToCameraId();
    for (final inputId in ndiInputs.keys) {
      final tally = inputId == program || (mixing && inputId == transitionTo)
          ? 'program'
          : inputId == preview
          ? 'preview'
          : 'off';
      if (ndiTallies[inputId] != tally) ndiTallies[inputId] = tally;
    }

    final mappedTallies = <String, String>{};
    for (final entry in ndiCameraMappings.entries) {
      final inputId = inputIdForSource(entry.key);
      if (!ndiInputs.containsKey(inputId)) continue;
      final tally = ndiTallies[inputId] ?? 'off';
      if (tally == 'program' ||
          (tally == 'preview' && mappedTallies[entry.value] != 'program')) {
        mappedTallies[entry.value] = tally;
      }
    }

    for (final camera in cameras()) {
      final directBusTally =
          camera.cameraId == program ||
              (mixing && camera.cameraId == transitionTo)
          ? 'program'
          : camera.cameraId == preview
          ? 'preview'
          : null;
      final tally = directBusTally ?? mappedTallies[camera.cameraId] ?? 'off';
      if (force || camera.tally != tally) {
        updateHealth(camera.cameraId, tally: tally, source: source);
        _sendCameraTally(camera.cameraId, tally);
      }
    }
  }

  void _sendCameraTally(String cameraId, String tally) {
    final handle = cameraFor(cameraId)?.linkHandle;
    if (handle == null) return;
    try {
      unawaited(
        request(
          handle,
          'camera.tally',
          jsonEncode({'tally': tally}),
        ).catchError((Object error, StackTrace stackTrace) {
          logger?.log(
            Level.FINE,
            'switcher.camera_tally_failed',
            fields: {'cameraId': cameraId, 'tally': tally},
            error: error,
            stackTrace: stackTrace,
          );
          return '{}';
        }),
      );
    } catch (error, stackTrace) {
      // Keep the local switcher usable if the camera link closes mid-tally.
      logger?.log(
        Level.FINE,
        'switcher.camera_tally_dispatch_failed',
        fields: {'cameraId': cameraId, 'tally': tally},
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  static String inputIdForSource(String sourceName) => 'ndi:$sourceName';
}
