class HubSwitcherState {
  const HubSwitcherState({
    required this.previewCameraId,
    required this.programCameraId,
    required this.mode,
    required this.transition,
    required this.durationMs,
    required this.transitionFromCameraId,
    required this.transitionToCameraId,
    required this.transitionProgress,
    required this.fadeBlackAmount,
    required this.fadeToBlackActive,
    required this.programOutputName,
    required this.programOutputFormat,
    required this.programOutputPath,
  });

  final String? previewCameraId;
  final String? programCameraId;
  final String mode;
  final String transition;
  final double durationMs;
  final String? transitionFromCameraId;
  final String? transitionToCameraId;
  final double transitionProgress;
  final double fadeBlackAmount;
  final bool fadeToBlackActive;
  final String programOutputName;
  final String programOutputFormat;
  final String programOutputPath;

  String get previewLabel => previewCameraId ?? 'none';
  String get programLabel => programCameraId ?? 'none';
  String get modeLabel => switch (mode.toLowerCase()) {
    'preview' => 'preview',
    'mix' => 'mix',
    _ => 'direct',
  };
  String get transitionLabel => switch (transition.toLowerCase()) {
    'mix' => 'mix ${durationMs.round()}ms',
    'ftb' => fadeToBlackActive ? 'fade to black' : 'fade in',
    _ => 'cut',
  };

  String get summary =>
      'Preview: $previewLabel • Program: $programLabel • $modeLabel • $transitionLabel • Output: $programOutputName ($programOutputFormat, $programOutputPath)';
}

class HubSwitcherAuditEvent {
  const HubSwitcherAuditEvent({
    required this.at,
    required this.actor,
    required this.action,
    this.inputId,
  });

  final DateTime at;
  final String actor;
  final String action;
  final String? inputId;
}
