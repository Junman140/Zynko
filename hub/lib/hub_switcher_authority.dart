enum ControllerRightsRequestResult { rejected, alreadyGranted, requested }

/// Holds switching-rights ownership and applies its request/approval rules.
class HubSwitcherAuthority {
  String? controllerId;
  String? pendingControllerId;
  bool switchLockout = false;
  bool readOnlyMode = false;

  bool get actionsBlocked => readOnlyMode;

  bool canSwitch({String? controllerId}) {
    if (controllerId == null) return !readOnlyMode;
    return !readOnlyMode && !switchLockout && this.controllerId == controllerId;
  }

  void updateRights({
    String? controllerId,
    bool? switchLockout,
    bool? readOnlyMode,
  }) {
    if (controllerId != null) {
      final normalizedControllerId = controllerId.trim();
      this.controllerId = normalizedControllerId.isEmpty
          ? null
          : normalizedControllerId;
      if (pendingControllerId == this.controllerId) {
        pendingControllerId = null;
      }
    }
    if (switchLockout != null) {
      this.switchLockout = switchLockout;
      if (switchLockout) pendingControllerId = null;
    }
    if (readOnlyMode != null) {
      this.readOnlyMode = readOnlyMode;
      if (readOnlyMode) pendingControllerId = null;
    }
  }

  ControllerRightsRequestResult request(String controllerId) {
    final candidate = controllerId.trim();
    if (candidate.isEmpty || readOnlyMode || switchLockout) {
      return ControllerRightsRequestResult.rejected;
    }
    if (this.controllerId == candidate) {
      return ControllerRightsRequestResult.alreadyGranted;
    }
    if (pendingControllerId != null && pendingControllerId != candidate) {
      return ControllerRightsRequestResult.rejected;
    }
    pendingControllerId = candidate;
    return ControllerRightsRequestResult.requested;
  }

  bool approvePending() {
    final pending = pendingControllerId;
    if (pending == null || readOnlyMode || switchLockout) return false;
    controllerId = pending;
    pendingControllerId = null;
    return true;
  }

  bool denyPending({String? controllerId}) {
    final pending = pendingControllerId;
    if (pending == null || (controllerId != null && pending != controllerId)) {
      return false;
    }
    pendingControllerId = null;
    return true;
  }

  bool release({String? controllerId}) {
    if (controllerId != null && this.controllerId != controllerId) return false;
    if (this.controllerId == null && pendingControllerId == null) return false;
    this.controllerId = null;
    pendingControllerId = null;
    return true;
  }
}
