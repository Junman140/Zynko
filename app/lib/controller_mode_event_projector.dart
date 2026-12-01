import 'dart:convert';
import 'dart:typed_data';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

enum ControllerModeEventKind {
  ignored,
  connected,
  disconnected,
  state,
  thumbnail,
}

/// Decoded, UI-independent update from the remote Hub event stream.
class ControllerModeEventProjection {
  const ControllerModeEventProjection({
    required this.kind,
    this.state,
    this.connected,
    this.clearError = false,
    this.inputIds,
    this.inputId,
    this.thumbnail,
  });

  final ControllerModeEventKind kind;
  final Map<String, dynamic>? state;
  final bool? connected;
  final bool clearError;
  final Set<String>? inputIds;
  final String? inputId;
  final Uint8List? thumbnail;
}

/// Decodes controller protocol events before they reach widget state.
class ControllerModeEventProjector {
  ControllerModeEventProjector({DiagnosticsService? diagnostics})
    : _logger = diagnostics == null
          ? null
          : ZynkoLogger(
              diagnostics: diagnostics,
              name: 'camera.controller_events',
            );

  final ZynkoLogger? _logger;

  ZynkoResult<Map<String, dynamic>> responsePayloadResult(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return const ZynkoResult.failure(
          ZynkoFailure(
            code: 'controller.response_invalid',
            message: 'The Hub returned an invalid response.',
          ),
        );
      }
      final envelope = Map<String, dynamic>.from(decoded);
      if (envelope['ok'] == false) {
        _logger?.log(Level.WARNING, 'controller.response_rejected');
        return const ZynkoResult.failure(
          ZynkoFailure(
            code: 'controller.request_rejected',
            message: 'The Hub declined the request.',
          ),
        );
      }
      final payload = envelope['payload'];
      return ZynkoResult.success(
        payload is Map ? Map<String, dynamic>.from(payload) : envelope,
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'controller.response_invalid',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.response_invalid',
          message: 'The Hub returned an invalid response.',
        ),
      );
    }
  }

  Map<String, dynamic> responsePayload(String raw) =>
      responsePayloadResult(raw).fold(
        success: (payload) => payload,
        failure: (failure) => throw StateError(failure.message),
      );

  ControllerModeEventProjection project(
    HubEvent event, {
    required bool thumbnailsEnabled,
  }) {
    if (event is HubEvent_Connected) {
      return const ControllerModeEventProjection(
        kind: ControllerModeEventKind.connected,
        connected: true,
        clearError: true,
      );
    }
    if (event is HubEvent_Disconnected) {
      return const ControllerModeEventProjection(
        kind: ControllerModeEventKind.disconnected,
        connected: false,
      );
    }
    if (event is HubEvent_StateSync) {
      try {
        return ControllerModeEventProjection(
          kind: ControllerModeEventKind.state,
          state: responsePayload(event.stateJson),
        );
      } catch (error, stackTrace) {
        _logger?.log(
          Level.FINE,
          'controller.state_event_ignored',
          error: error,
          stackTrace: stackTrace,
        );
        return const ControllerModeEventProjection(
          kind: ControllerModeEventKind.ignored,
        );
      }
    }
    if (event is HubEvent_Thumbnail) {
      return _projectThumbnail(event.data, thumbnailsEnabled);
    }
    if (event is HubEvent_Message) return _projectMessage(event.json);
    return const ControllerModeEventProjection(
      kind: ControllerModeEventKind.ignored,
    );
  }

  ControllerModeEventProjection _projectMessage(String raw) {
    try {
      final envelope = jsonDecode(raw);
      if (envelope is! Map || envelope['name'] != 'switcher.state.changed') {
        return const ControllerModeEventProjection(
          kind: ControllerModeEventKind.ignored,
        );
      }
      final payload = envelope['payload'];
      if (payload is! Map) {
        return const ControllerModeEventProjection(
          kind: ControllerModeEventKind.ignored,
        );
      }
      final state = Map<String, dynamic>.from(payload);
      return ControllerModeEventProjection(
        kind: ControllerModeEventKind.state,
        state: state,
        connected: true,
        inputIds: {
          for (final input
              in (state['inputs'] as List<dynamic>? ?? const [])
                  .whereType<Map>())
            if (input['cameraId'] != null) input['cameraId'].toString(),
        },
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.FINE,
        'controller.message_event_ignored',
        error: error,
        stackTrace: stackTrace,
      );
      return const ControllerModeEventProjection(
        kind: ControllerModeEventKind.ignored,
      );
    }
  }

  ControllerModeEventProjection _projectThumbnail(
    Uint8List bytes,
    bool thumbnailsEnabled,
  ) {
    if (!thumbnailsEnabled || bytes.length < 3) {
      return const ControllerModeEventProjection(
        kind: ControllerModeEventKind.ignored,
      );
    }
    final headerLength = bytes[0] | (bytes[1] << 8);
    final payloadStart = 2 + headerLength;
    if (headerLength <= 0 || payloadStart >= bytes.length) {
      return const ControllerModeEventProjection(
        kind: ControllerModeEventKind.ignored,
      );
    }
    try {
      final header = jsonDecode(utf8.decode(bytes.sublist(2, payloadStart)));
      if (header is! Map || header['type'] != 'thumbnail') {
        return const ControllerModeEventProjection(
          kind: ControllerModeEventKind.ignored,
        );
      }
      final inputId = header['inputId']?.toString();
      if (inputId == null || inputId.isEmpty) {
        return const ControllerModeEventProjection(
          kind: ControllerModeEventKind.ignored,
        );
      }
      return ControllerModeEventProjection(
        kind: ControllerModeEventKind.thumbnail,
        inputId: inputId,
        thumbnail: Uint8List.sublistView(bytes, payloadStart),
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.FINE,
        'controller.thumbnail_ignored',
        error: error,
        stackTrace: stackTrace,
      );
      return const ControllerModeEventProjection(
        kind: ControllerModeEventKind.ignored,
      );
    }
  }
}
