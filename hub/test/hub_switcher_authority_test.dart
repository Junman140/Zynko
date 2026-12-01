import 'package:control_hub/hub_switcher_authority.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rights requests preserve the active holder until approval', () {
    final authority = HubSwitcherAuthority()..controllerId = 'camera-op-1';

    expect(authority.canSwitch(controllerId: 'camera-op-1'), isTrue);
    expect(
      authority.request('camera-op-2'),
      ControllerRightsRequestResult.requested,
    );
    expect(authority.controllerId, 'camera-op-1');
    expect(authority.pendingControllerId, 'camera-op-2');
    expect(
      authority.request('camera-op-3'),
      ControllerRightsRequestResult.rejected,
    );
    expect(authority.approvePending(), isTrue);
    expect(authority.controllerId, 'camera-op-2');
    expect(authority.pendingControllerId, isNull);
  });

  test('read-only and lockout modes block new switching rights', () {
    final authority = HubSwitcherAuthority();

    expect(
      authority.request('operator'),
      ControllerRightsRequestResult.requested,
    );
    authority.updateRights(switchLockout: true);
    expect(authority.pendingControllerId, isNull);
    expect(
      authority.request('operator-2'),
      ControllerRightsRequestResult.rejected,
    );
    expect(authority.approvePending(), isFalse);

    authority.updateRights(switchLockout: false, readOnlyMode: true);
    expect(authority.canSwitch(), isFalse);
    expect(
      authority.request('operator-2'),
      ControllerRightsRequestResult.rejected,
    );
  });

  test('rights update and release enforce controller ownership', () {
    final authority = HubSwitcherAuthority();
    authority.request('operator');
    authority.updateRights(controllerId: 'operator');

    expect(authority.pendingControllerId, isNull);
    expect(authority.canSwitch(controllerId: 'operator'), isTrue);
    expect(authority.release(controllerId: 'other'), isFalse);
    expect(authority.release(controllerId: 'operator'), isTrue);
    expect(authority.controllerId, isNull);
  });

  test('matching active controller already holds switching rights', () {
    final authority = HubSwitcherAuthority()..controllerId = 'operator';

    expect(
      authority.request(' operator '),
      ControllerRightsRequestResult.alreadyGranted,
    );
  });
}
