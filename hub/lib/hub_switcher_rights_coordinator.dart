import 'hub_switcher_authority.dart';

typedef HubSwitcherRightsAction = void Function(
  String actor, {
  required String action,
});

class HubSwitcherRightsCoordinator {
  const HubSwitcherRightsCoordinator({
    required this.authority,
    required this.recordAction,
    required this.notify,
    required this.broadcast,
  });

  final HubSwitcherAuthority authority;
  final HubSwitcherRightsAction recordAction;
  final void Function() notify;
  final void Function({required String source}) broadcast;

  void update({String? controllerId, bool? switchLockout, bool? readOnlyMode}) {
    authority.updateRights(
      controllerId: controllerId,
      switchLockout: switchLockout,
      readOnlyMode: readOnlyMode,
    );
    _changed('hub', 'controller-rights-updated');
  }

  bool request(String controllerId) {
    final result = authority.request(controllerId);
    if (result == ControllerRightsRequestResult.alreadyGranted) return true;
    if (result == ControllerRightsRequestResult.rejected) return false;
    final candidate = controllerId.trim();
    _changed(candidate, 'controller-rights-requested');
    return false;
  }

  bool approve() {
    if (!authority.approvePending()) return false;
    _changed('hub', 'controller-rights-approved');
    return true;
  }

  bool deny({String? controllerId}) {
    if (!authority.denyPending(controllerId: controllerId)) return false;
    _changed('hub', 'controller-rights-denied');
    return true;
  }

  void release({String? controllerId}) {
    if (!authority.release(controllerId: controllerId)) return;
    _changed('hub', 'controller-rights-released');
  }

  void _changed(String actor, String action) {
    recordAction(actor, action: action);
    notify();
    broadcast(source: actor);
  }
}
