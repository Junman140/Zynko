import 'dart:convert';
import 'dart:typed_data';

import 'package:camera_app/controller_mode_event_projector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('projects lifecycle and state-sync events into view updates', () {
    final projector = ControllerModeEventProjector();

    expect(
      projector
          .project(const HubEvent_Connected(), thumbnailsEnabled: false)
          .kind,
      ControllerModeEventKind.connected,
    );
    expect(
      projector
          .project(
            const HubEvent_Disconnected(reason: 'closed'),
            thumbnailsEnabled: false,
          )
          .connected,
      isFalse,
    );
    final state = projector.project(
      const HubEvent_StateSync(
        stateJson: '{"ok":true,"payload":{"programCameraId":"camera-1"}}',
      ),
      thumbnailsEnabled: false,
    );
    expect(state.state, {'programCameraId': 'camera-1'});
    expect(state.connected, isNull);
  });

  test('projects switcher messages and identifies active input ids', () {
    final projection = ControllerModeEventProjector().project(
      const HubEvent_Message(
        json: '{"name":"switcher.state.changed","payload":{"inputs":[{"cameraId":"camera-1"},{"cameraId":"ndi:stage"}]}}',
      ),
      thumbnailsEnabled: false,
    );

    expect(projection.kind, ControllerModeEventKind.state);
    expect(projection.connected, isTrue);
    expect(projection.inputIds, {'camera-1', 'ndi:stage'});
  });

  test('decodes bounded thumbnails only when thumbnail mode is enabled', () {
    final projector = ControllerModeEventProjector();
    final event = HubEvent_Thumbnail(data: _thumbnail('ndi:stage', [1, 2, 3]));

    expect(
      projector.project(event, thumbnailsEnabled: false).kind,
      ControllerModeEventKind.ignored,
    );
    final projection = projector.project(event, thumbnailsEnabled: true);
    expect(projection.kind, ControllerModeEventKind.thumbnail);
    expect(projection.inputId, 'ndi:stage');
    expect(projection.thumbnail, [1, 2, 3]);
  });

  test('ignores malformed messages and logs a structured diagnostic', () {
    final diagnostics = DiagnosticsService();
    final projection = ControllerModeEventProjector(diagnostics: diagnostics)
        .project(
          const HubEvent_Message(json: '{broken'),
          thumbnailsEnabled: false,
        );

    expect(projection.kind, ControllerModeEventKind.ignored);
    expect(diagnostics.events.single.event, 'controller.message_event_ignored');
  });

  test('maps rejected Hub responses to a safe typed result', () {
    final projector = ControllerModeEventProjector();

    final result = projector.responsePayloadResult(
      '{"ok":false,"error":"private token detail"}',
    );

    expect(result, isA<ZynkoFailureResult<Map<String, dynamic>>>());
    final failure =
        (result as ZynkoFailureResult<Map<String, dynamic>>).failure;
    expect(failure.code, 'controller.request_rejected');
    expect(failure.message, 'The Hub declined the request.');
    expect(failure.message, isNot(contains('private token detail')));
  });

  test('maps malformed Hub responses to a safe typed result and logs', () {
    final diagnostics = DiagnosticsService();
    final projector = ControllerModeEventProjector(diagnostics: diagnostics);

    final result = projector.responsePayloadResult('{bad json');

    expect(result, isA<ZynkoFailureResult<Map<String, dynamic>>>());
    final failure =
        (result as ZynkoFailureResult<Map<String, dynamic>>).failure;
    expect(failure.code, 'controller.response_invalid');
    expect(failure.message, 'The Hub returned an invalid response.');
    expect(diagnostics.events.single.event, 'controller.response_invalid');
  });
}

Uint8List _thumbnail(String inputId, List<int> payload) {
  final header = utf8.encode(
    jsonEncode({'type': 'thumbnail', 'inputId': inputId}),
  );
  return Uint8List.fromList([
    header.length & 0xff,
    (header.length >> 8) & 0xff,
    ...header,
    ...payload,
  ]);
}
