import 'hub_switcher_bus.dart';
import 'hub_switcher_transition_service.dart';

typedef HubSwitcherCanAct = bool Function({String? controllerId});
typedef HubSwitcherIsOnline = bool Function(String cameraId);
typedef HubSwitcherSyncTallies = void Function({String source, bool force});
typedef HubSwitcherActionRecorder = void Function(
  String source, {
  required String action,
  String? inputId,
});
typedef HubSwitcherBroadcast = void Function({required String source});

/// Coordinates authorized switcher commands, transitions, audit, and updates.
class HubSwitcherCommandService {
  HubSwitcherCommandService({
    required this.bus,
    required this.transitions,
    required this.canAct,
    required this.isOnline,
    required this.syncTallies,
    required this.recordAction,
    required this.emit,
    required this.broadcast,
    required this.mixActionSource,
    required this.fadeActionSource,
    required this.fadeBlackAmount,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final HubSwitcherBus bus;
  final HubSwitcherTransitionService transitions;
  final HubSwitcherCanAct canAct;
  final HubSwitcherIsOnline isOnline;
  final HubSwitcherSyncTallies syncTallies;
  final HubSwitcherActionRecorder recordAction;
  final void Function() emit;
  final HubSwitcherBroadcast broadcast;
  final String Function() mixActionSource;
  final String Function() fadeActionSource;
  final double Function() fadeBlackAmount;
  final DateTime Function() _clock;

  bool setPreviewCamera(String cameraId, {String? controllerId}) {
    if (!canAct(controllerId: controllerId) || !isOnline(cameraId)) {
      return false;
    }
    if (bus.selectPreview(cameraId)) transitions.cancelMix();
    syncTallies();
    recordAction(
      controllerId ?? 'hub',
      action: 'set-preview',
      inputId: cameraId,
    );
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool setProgramCamera(String cameraId, {String? controllerId}) {
    if (!canAct(controllerId: controllerId) || !isOnline(cameraId)) {
      return false;
    }
    transitions.cancelMix();
    bus.selectProgram(cameraId, isOnline: isOnline);
    syncTallies();
    recordAction(
      controllerId ?? 'hub',
      action: 'set-program',
      inputId: cameraId,
    );
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool selectInput(String cameraId, {String? controllerId}) {
    if (!canAct(controllerId: controllerId) || !isOnline(cameraId)) {
      return false;
    }
    return switch (bus.actionForInput()) {
      HubSwitcherInputAction.preview => setPreviewOnly(
        cameraId,
        controllerId: controllerId,
      ),
      HubSwitcherInputAction.mixPreview => setPreviewCamera(
        cameraId,
        controllerId: controllerId,
      ),
      HubSwitcherInputAction.program => setProgramCamera(
        cameraId,
        controllerId: controllerId,
      ),
    };
  }

  void setMode(String mode, {String? controllerId}) {
    if (!canAct(controllerId: controllerId)) return;
    if (bus.setMode(mode, isOnline: isOnline)) transitions.cancelMix();
    syncTallies();
    recordAction(controllerId ?? 'hub', action: 'set-mode');
    emit();
    broadcast(source: controllerId ?? 'hub');
  }

  void setDuration(double milliseconds, {String? controllerId}) {
    if (!canAct(controllerId: controllerId)) return;
    final currentFadeAmount = fadeBlackAmount();
    bus.transitionDurationMs = bus.clampTransitionDuration(milliseconds);
    if (bus.transition == 'mix') {
      bus.transitionStartedAt = _clock();
      _scheduleMixCompletion();
    } else if (bus.transition == 'ftb') {
      bus.fadeStartAmount = currentFadeAmount;
      bus.fadeTargetAmount = bus.fadeToBlackActive ? 1 : 0;
      bus.fadeTransitionStartedAt = _clock();
      _scheduleFadeCompletion();
    }
    recordAction(controllerId ?? 'hub', action: 'set-transition-duration');
    emit();
    broadcast(source: controllerId ?? 'hub');
  }

  void _scheduleMixCompletion() {
    transitions.scheduleMix(
      Duration(milliseconds: bus.transitionDurationMs.round()),
      _completeMix,
    );
  }

  void cancelPendingMix({bool restorePreview = false}) {
    transitions.cancelMix();
    bus.cancelPendingMix(restorePreview: restorePreview, isOnline: isOnline);
  }

  void _completeMix() {
    final result = bus.completeMix(isOnline: isOnline);
    if (result == HubSwitcherMixCompletion.ignored) return;
    syncTallies();
    final actor = mixActionSource();
    recordAction(
      actor,
      action: result == HubSwitcherMixCompletion.cancelledOffline
          ? 'mix-cancelled-offline'
          : 'mix-complete',
    );
    emit();
    broadcast(source: actor);
  }

  bool cutToProgram({String? previewCamera, String? controllerId}) {
    if (!canAct(controllerId: controllerId)) return false;
    final nextPreview = previewCamera ?? bus.previewCameraId;
    if (nextPreview == null || !isOnline(nextPreview)) return false;
    cancelPendingMix();
    cancelFadeToBlack(fadeInImmediately: true);
    bus.cutToProgram(nextPreview);
    syncTallies();
    recordAction(controllerId ?? 'hub', action: 'cut', inputId: nextPreview);
    emit();
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool mixToProgram({
    String? previewCamera,
    double? durationMs,
    String? controllerId,
  }) {
    if (!canAct(controllerId: controllerId)) return false;
    final nextPreview = previewCamera ?? bus.previewCameraId;
    if (nextPreview == null || !isOnline(nextPreview)) return false;
    if (nextPreview == bus.programCameraId) return false;
    if (bus.transition == 'mix') cancelPendingMix();
    cancelFadeToBlack(fadeInImmediately: true);
    bus.beginMix(
      cameraId: nextPreview,
      durationMs: durationMs,
      startedAt: _clock(),
    );
    _scheduleMixCompletion();
    syncTallies();
    recordAction(controllerId ?? 'hub', action: 'mix', inputId: nextPreview);
    emit();
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool setPreviewOnly(String cameraId, {String? controllerId}) {
    if (!canAct(controllerId: controllerId) || !isOnline(cameraId)) {
      return false;
    }
    cancelPendingMix();
    bus.selectPreviewOnly(cameraId);
    syncTallies();
    recordAction(
      controllerId ?? 'hub',
      action: 'preview-only',
      inputId: cameraId,
    );
    emit();
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool clearPreview({String? controllerId}) {
    if (!canAct(controllerId: controllerId) || bus.previewCameraId == null) {
      return false;
    }
    cancelPendingMix();
    bus.clearPreview();
    syncTallies();
    if (bus.hasNoBusSelection) {
      cancelFadeToBlack(fadeInImmediately: true);
      bus.clearBuses();
    }
    recordAction(controllerId ?? 'hub', action: 'clear-preview');
    emit();
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool clearProgram({String? controllerId}) {
    if (!canAct(controllerId: controllerId) || bus.programCameraId == null) {
      return false;
    }
    cancelPendingMix();
    bus.clearProgram();
    syncTallies();
    if (bus.hasNoBusSelection) {
      cancelFadeToBlack(fadeInImmediately: true);
      bus.clearBuses();
    }
    recordAction(controllerId ?? 'hub', action: 'clear-program');
    emit();
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool clearBuses({String? controllerId}) {
    if (!canAct(controllerId: controllerId)) return false;
    var didChange = false;
    if (bus.previewCameraId != null) {
      didChange = clearPreview(controllerId: controllerId) || didChange;
    }
    if (bus.programCameraId != null) {
      didChange = clearProgram(controllerId: controllerId) || didChange;
    }
    if (didChange) {
      bus.clearBuses();
      recordAction(controllerId ?? 'hub', action: 'clear-buses');
      emit();
      broadcast(source: controllerId ?? 'hub');
    }
    return didChange;
  }

  bool moveProgramToPreview({String? controllerId}) {
    if (!canAct(controllerId: controllerId) || bus.programCameraId == null) {
      return false;
    }
    final previousProgram = bus.programCameraId!;
    cancelPendingMix();
    cancelFadeToBlack(fadeInImmediately: true);
    bus.moveProgramToPreview();
    syncTallies();
    recordAction(
      controllerId ?? 'hub',
      action: 'program-to-preview',
      inputId: previousProgram,
    );
    emit();
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  bool setFadeToBlack({bool active = true, String? controllerId}) {
    if (!canAct(controllerId: controllerId)) return false;
    if (active && bus.previewCameraId == null && bus.programCameraId == null) {
      return false;
    }
    if (active == bus.fadeToBlackActive && bus.transition != 'ftb') {
      return false;
    }
    final currentAmount = fadeBlackAmount();
    if (active) cancelPendingMix(restorePreview: true);
    transitions.cancelFade();
    bus.beginFade(
      active: active,
      currentAmount: currentAmount,
      startedAt: _clock(),
    );
    _scheduleFadeCompletion();
    syncTallies();
    recordAction(controllerId ?? 'hub', action: 'fade-to-black');
    emit();
    broadcast(source: controllerId ?? 'hub');
    return true;
  }

  void _scheduleFadeCompletion() {
    transitions.scheduleFade(
      Duration(milliseconds: bus.transitionDurationMs.round()),
      _completeFadeToBlack,
    );
  }

  void _completeFadeToBlack() {
    if (!bus.completeFade()) return;
    final actor = fadeActionSource();
    recordAction(actor, action: 'fade-complete');
    emit();
    broadcast(source: actor);
  }

  void cancelFadeToBlack({bool fadeInImmediately = false}) {
    transitions.cancelFade();
    bus.cancelFade(fadeInImmediately: fadeInImmediately);
  }
}
