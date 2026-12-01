enum HubSwitcherInputAction { program, preview, mixPreview }

enum HubSwitcherMixCompletion { ignored, cancelledOffline, completed }

/// Mutable switcher bus state and its deterministic transition rules.
///
/// This class has no Flutter, transport, persistence, or timer dependencies;
/// callers decide authorization and publish side effects after applying a
/// state transition.
class HubSwitcherBus {
  String? previewCameraId;
  String? programCameraId;
  String mode = 'direct';
  String transition = 'none';
  bool fadeToBlackActive = false;
  DateTime? fadeTransitionStartedAt;
  double fadeStartAmount = 0;
  double fadeTargetAmount = 0;
  String? transitionFromCameraId;
  String? transitionToCameraId;
  DateTime? transitionStartedAt;
  double transitionDurationMs = 500;

  HubSwitcherInputAction actionForInput() => switch (mode) {
    'preview' => HubSwitcherInputAction.preview,
    'mix' => HubSwitcherInputAction.mixPreview,
    _ => HubSwitcherInputAction.program,
  };

  String normalizeMode(String value) => switch (value.toLowerCase()) {
    'preview' => 'preview',
    'mix' => 'mix',
    _ => 'direct',
  };

  bool selectPreview(String cameraId) {
    final cancelMix = transition == 'mix' && cameraId != transitionToCameraId;
    if (cancelMix) cancelPendingMix();
    previewCameraId = cameraId;
    return cancelMix;
  }

  void selectProgram(
    String cameraId, {
    required bool Function(String) isOnline,
  }) {
    cancelPendingMix(restorePreview: true, isOnline: isOnline);
    programCameraId = cameraId;
  }

  bool setMode(String value, {required bool Function(String) isOnline}) {
    final normalized = normalizeMode(value);
    final cancelMix = normalized != 'mix' && transition == 'mix';
    if (cancelMix) {
      cancelPendingMix(restorePreview: true, isOnline: isOnline);
    }
    mode = normalized;
    if (normalized != 'mix' && transition != 'ftb') transition = 'none';
    return cancelMix;
  }

  bool beginMix({
    required String cameraId,
    required double? durationMs,
    required DateTime startedAt,
  }) {
    if (cameraId == programCameraId) return false;
    if (transition == 'mix') cancelPendingMix();
    mode = 'mix';
    transition = 'mix';
    transitionFromCameraId = programCameraId;
    transitionToCameraId = cameraId;
    previewCameraId = cameraId;
    transitionDurationMs = (durationMs ?? transitionDurationMs).clamp(
      200.0,
      2000.0,
    );
    transitionStartedAt = startedAt;
    return true;
  }

  HubSwitcherMixCompletion completeMix({
    required bool Function(String) isOnline,
  }) {
    final from = transitionFromCameraId;
    final to = transitionToCameraId;
    if (transition != 'mix' || to == null) {
      return HubSwitcherMixCompletion.ignored;
    }
    if (!isOnline(to)) {
      cancelPendingMix(restorePreview: true, isOnline: isOnline);
      return HubSwitcherMixCompletion.cancelledOffline;
    }
    programCameraId = to;
    previewCameraId = from != null && from != to && isOnline(from)
        ? from
        : null;
    cancelPendingMix();
    fadeToBlackActive = false;
    return HubSwitcherMixCompletion.completed;
  }

  void cancelPendingMix({
    bool restorePreview = false,
    bool Function(String)? isOnline,
  }) {
    final from = transitionFromCameraId;
    if (restorePreview &&
        transition == 'mix' &&
        from != null &&
        (isOnline?.call(from) ?? false)) {
      previewCameraId = from;
    }
    if (transition == 'mix') transition = 'none';
    transitionFromCameraId = null;
    transitionToCameraId = null;
    transitionStartedAt = null;
  }

  void cutToProgram(String cameraId) {
    final previousProgram = programCameraId;
    programCameraId = cameraId;
    previewCameraId = previousProgram == cameraId ? null : previousProgram;
    transition = 'none';
  }

  void selectPreviewOnly(String cameraId) {
    cancelPendingMix();
    previewCameraId = cameraId;
    mode = 'preview';
    transition = 'none';
  }

  bool clearPreview() {
    if (previewCameraId == null) return false;
    cancelPendingMix();
    previewCameraId = null;
    return true;
  }

  bool clearProgram() {
    if (programCameraId == null) return false;
    cancelPendingMix();
    programCameraId = null;
    return true;
  }

  bool get hasNoBusSelection =>
      previewCameraId == null && programCameraId == null;

  void beginFade({
    required bool active,
    required double currentAmount,
    required DateTime startedAt,
  }) {
    fadeStartAmount = currentAmount;
    fadeTargetAmount = active ? 1 : 0;
    fadeTransitionStartedAt = startedAt;
    fadeToBlackActive = active;
    transition = 'ftb';
  }

  bool completeFade() {
    if (transition != 'ftb') return false;
    fadeStartAmount = fadeToBlackActive ? 1 : 0;
    fadeTargetAmount = fadeStartAmount;
    fadeTransitionStartedAt = null;
    transition = 'none';
    return true;
  }

  void cancelFade({bool fadeInImmediately = false}) {
    if (fadeInImmediately) fadeToBlackActive = false;
    fadeStartAmount = fadeToBlackActive ? 1 : 0;
    fadeTargetAmount = fadeStartAmount;
    fadeTransitionStartedAt = null;
    if (transition == 'ftb') transition = 'none';
  }

  void restorePersistedState({
    required String? preview,
    required String? program,
    required String restoredMode,
    required double durationMs,
    required bool fadeActive,
  }) {
    previewCameraId = preview;
    programCameraId = program;
    mode = normalizeMode(restoredMode);
    transitionDurationMs = clampTransitionDuration(durationMs);
    fadeToBlackActive = fadeActive;
    fadeStartAmount = fadeActive ? 1 : 0;
    fadeTargetAmount = fadeStartAmount;
    transition = 'none';
    transitionFromCameraId = null;
    transitionToCameraId = null;
    transitionStartedAt = null;
    fadeTransitionStartedAt = null;
  }

  void clearBuses() {
    cancelPendingMix();
    previewCameraId = null;
    programCameraId = null;
    mode = 'direct';
    transition = 'none';
  }

  bool moveProgramToPreview() {
    final program = programCameraId;
    if (program == null) return false;
    cancelPendingMix();
    programCameraId = null;
    previewCameraId = program;
    mode = 'preview';
    transition = 'none';
    return true;
  }

  bool removeInput(String cameraId) {
    var changed = false;
    if (programCameraId == cameraId) {
      programCameraId = null;
      changed = true;
    }
    if (previewCameraId == cameraId) {
      previewCameraId = null;
      changed = true;
    }
    if (transitionFromCameraId == cameraId ||
        transitionToCameraId == cameraId) {
      cancelPendingMix();
      changed = true;
    }
    if (hasNoBusSelection) {
      mode = 'direct';
      transition = 'none';
    }
    return changed;
  }

  double clampTransitionDuration(double milliseconds) =>
      milliseconds.clamp(200.0, 2000.0);
}
