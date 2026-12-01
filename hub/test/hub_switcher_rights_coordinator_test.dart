import 'package:control_hub/hub_switcher_authority.dart';
import 'package:control_hub/hub_switcher_rights_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('records and broadcasts rights requests and approvals', () {
    final events = <String>[];
    var notifications = 0;
    final coordinator = HubSwitcherRightsCoordinator(
      authority: HubSwitcherAuthority(),
      recordAction: (actor, {required action}) => events.add('$actor:$action'),
      notify: () => notifications++,
      broadcast: ({required source}) => events.add('broadcast:$source'),
    );

    expect(coordinator.request(' operator-1 '), isFalse);
    expect(coordinator.request('operator-2'), isFalse);
    expect(coordinator.deny(controllerId: 'operator-1'), isTrue);
    expect(coordinator.request('operator-2'), isFalse);
    expect(coordinator.approve(), isTrue);
    expect(coordinator.authority.controllerId, 'operator-2');
    expect(coordinator.request('operator-2'), isTrue);
    coordinator.release(controllerId: 'operator-1');
    expect(coordinator.authority.controllerId, 'operator-2');

    expect(events, [
      'operator-1:controller-rights-requested',
      'broadcast:operator-1',
      'hub:controller-rights-denied',
      'broadcast:hub',
      'operator-2:controller-rights-requested',
      'broadcast:operator-2',
      'hub:controller-rights-approved',
      'broadcast:hub',
    ]);
    expect(notifications, 4);
  });

  test('rights updates clear pending requests and record one state change', () {
    final authority = HubSwitcherAuthority();
    final events = <String>[];
    final coordinator = HubSwitcherRightsCoordinator(
      authority: authority,
      recordAction: (actor, {required action}) => events.add('$actor:$action'),
      notify: () {},
      broadcast: ({required source}) => events.add('broadcast:$source'),
    );

    coordinator.request('operator-1');
    coordinator.update(readOnlyMode: true);

    expect(authority.pendingControllerId, isNull);
    expect(authority.readOnlyMode, isTrue);
    expect(events.last, 'broadcast:hub');
  });
}
