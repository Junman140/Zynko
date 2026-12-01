import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

/// Parses remote-controller messages and delegates policy/action decisions.
/// Transport, authorization, state mutation, and broadcasts remain injected.
class HubRemoteControllerCommandRouter {
  const HubRemoteControllerCommandRouter({
    required this.requestRights,
    required this.releaseRights,
    required this.cancelRightsRequest,
    required this.switchAction,
    required this.recordRejectedSwitch,
    required this.onCommandHandled,
    required this.onError,
  });

  final void Function(String controllerId) requestRights;
  final void Function(String controllerId) releaseRights;
  final bool Function(String controllerId) cancelRightsRequest;
  final bool Function({
    required String action,
    required String controllerId,
    String? inputId,
    double? durationMs,
    required bool fadeActive,
  })
  switchAction;
  final void Function(String controllerId) recordRejectedSwitch;
  final void Function(String controllerId) onCommandHandled;
  final void Function(Object error) onError;

  ZynkoResult<void> handle(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const ZynkoResult.success(null);
      final command = Map<String, dynamic>.from(decoded);
      final controllerId = command['controllerId']?.toString();
      final name = command['name']?.toString();
      final payloadValue = command['payload'];
      final payload = payloadValue is Map
          ? Map<String, dynamic>.from(payloadValue)
          : <String, dynamic>{};
      if (controllerId == null || name == null) {
        return const ZynkoResult.success(null);
      }

      var accepted = false;
      if (name == 'controller.rights.request') {
        requestRights(controllerId);
        accepted = true;
      } else if (name == 'controller.rights.release') {
        releaseRights(controllerId);
        accepted = true;
      } else if (name == 'controller.rights.cancel') {
        accepted = cancelRightsRequest(controllerId);
      } else if (name == 'controller.switch') {
        final action = payload['action']?.toString();
        accepted = switchAction(
          action: action ?? '',
          controllerId: controllerId,
          inputId: payload['inputId']?.toString(),
          durationMs: (payload['durationMs'] as num?)?.toDouble(),
          fadeActive: payload['active'] as bool? ?? true,
        );
      }
      if (!accepted && name == 'controller.switch') {
        recordRejectedSwitch(controllerId);
      }
      onCommandHandled(controllerId);
      return const ZynkoResult.success(null);
    } catch (error) {
      onError(error);
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.command_invalid',
          message: 'A controller command could not be processed.',
        ),
      );
    }
  }
}
