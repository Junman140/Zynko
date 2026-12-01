import 'package:control_hub/hub_switcher_bus.dart';
import 'package:control_hub/hub_switcher_command_service.dart';
import 'package:control_hub/hub_switcher_transition_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mix command updates bus, tallies, audit, and broadcast', () {
    final bus = HubSwitcherBus()
      ..previewCameraId = 'camera-2'
      ..programCameraId = 'camera-1';
    final transitions = HubSwitcherTransitionService();
    final online = {'camera-1', 'camera-2'};
    final actions = <String>[];
    final effects = <String>[];
    final service = HubSwitcherCommandService(
      bus: bus,
      transitions: transitions,
      canAct: ({controllerId}) => controllerId == 'operator-1',
      isOnline: online.contains,
      syncTallies: ({source = 'switcher', force = false}) =>
          effects.add('tally:$source:$force'),
      recordAction: (actor, {required action, inputId}) =>
          actions.add('$actor:$action:$inputId'),
      emit: () => effects.add('emit'),
      broadcast: ({required source}) => effects.add('broadcast:$source'),
      mixActionSource: () => 'operator-1',
      fadeActionSource: () => 'operator-1',
      fadeBlackAmount: () => 0,
      clock: () => DateTime.utc(2026, 11, 27),
    );

    expect(service.mixToProgram(controllerId: 'operator-1'), isTrue);
    expect(bus.transition, 'mix');
    expect(bus.transitionFromCameraId, 'camera-1');
    expect(bus.transitionToCameraId, 'camera-2');
    expect(actions, ['operator-1:mix:camera-2']);
    expect(effects, ['tally:switcher:false', 'emit', 'broadcast:operator-1']);
    transitions.dispose();
  });

  test('unauthorized commands and empty-bus fades have no side effects', () {
    final bus = HubSwitcherBus();
    final transitions = HubSwitcherTransitionService();
    final effects = <String>[];
    final service = HubSwitcherCommandService(
      bus: bus,
      transitions: transitions,
      canAct: ({controllerId}) => false,
      isOnline: (_) => true,
      syncTallies: ({source = 'switcher', force = false}) =>
          effects.add('tally'),
      recordAction: (_, {required action, inputId}) => effects.add('audit'),
      emit: () => effects.add('emit'),
      broadcast: ({required source}) => effects.add('broadcast'),
      mixActionSource: () => 'hub',
      fadeActionSource: () => 'hub',
      fadeBlackAmount: () => 0,
    );

    expect(service.setPreviewCamera('camera-1'), isFalse);
    expect(service.setFadeToBlack(), isFalse);
    expect(effects, isEmpty);
    transitions.dispose();
  });
}
