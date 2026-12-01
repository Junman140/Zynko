import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_switcher_tally_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  HubCamera camera(String id, {String tally = 'off'}) => HubCamera(
    cameraId: id,
    name: id,
    host: '127.0.0.1',
    port: 9471,
    source: 'manual',
    model: 'test',
    platform: 'android',
    proto: 1,
    paired: true,
    tally: tally,
  );

  test('sync applies bus and mapped NDI tallies to cameras', () {
    final cameras = [camera('camera-1'), camera('camera-2')];
    final ndiInputs = {'ndi:stage': true};
    final ndiTallies = <String, String>{};
    final updates = <String, String>{};
    final sent = <String>[];
    final service = HubSwitcherTallyService(
      cameraFor: (_) => null,
      cameras: () => cameras,
      ndiInputs: ndiInputs,
      ndiTallies: ndiTallies,
      ndiCameraMappings: const {'stage': 'camera-1'},
      canSwitch: ({controllerId}) => true,
      actionsBlocked: () => false,
      previewCameraId: () => 'camera-1',
      programCameraId: () => 'camera-2',
      transition: () => 'mix',
      transitionToCameraId: () => 'ndi:stage',
      updateHealth: (id, {required tally, required source}) =>
          updates[id] = tally,
      request: (_, _, _) async => '{}',
      recordAction: (_, {required action, inputId}) => sent.add(action),
      broadcast: ({required source}) => sent.add('broadcast:$source'),
    );

    service.sync();

    expect(ndiTallies['ndi:stage'], 'program');
    expect(updates, {'camera-1': 'preview', 'camera-2': 'program'});
    expect(sent, isEmpty);
  });

  test('setTally normalizes NDI state and records/broadcasts the action', () {
    final tallies = <String, String>{};
    final events = <String>[];
    final service = HubSwitcherTallyService(
      cameraFor: (_) => null,
      cameras: () => const [],
      ndiInputs: const {'ndi:stage': false},
      ndiTallies: tallies,
      ndiCameraMappings: const {},
      canSwitch: ({controllerId}) => controllerId == 'controller-1',
      actionsBlocked: () => false,
      previewCameraId: () => null,
      programCameraId: () => null,
      transition: () => 'cut',
      transitionToCameraId: () => null,
      updateHealth: (_, {required tally, required source}) =>
          fail('NDI tally must not update camera health'),
      request: (_, _, _) async => '{}',
      recordAction: (actor, {required action, inputId}) =>
          events.add('$actor:$action:$inputId'),
      broadcast: ({required source}) => events.add('broadcast:$source'),
    );

    service.setTally('ndi:stage', 'PREVIEW', controllerId: 'controller-1');
    service.setTally('ndi:stage', 'program', controllerId: 'denied');

    expect(tallies, {'ndi:stage': 'preview'});
    expect(events, [
      'broadcast:switcher',
      'controller-1:set-tally:ndi:stage',
      'broadcast:controller-1',
    ]);
  });
}
