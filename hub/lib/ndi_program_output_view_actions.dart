import 'ndi_program_output_session.dart';

/// Owns program-output actions and their operator feedback for the receive UI.
class NdiProgramOutputViewActions {
  NdiProgramOutputViewActions({
    required this.session,
    required this.programSourceName,
    required this.hasReceiver,
    required this.outputName,
    required this.masterGain,
    required this.masterMuted,
    required this.framePlan,
    required this.setRequested,
    required this.isMounted,
    required this.onChanged,
    required this.showError,
  });

  final NdiProgramOutputSession session;
  final String? Function() programSourceName;
  final bool Function(String sourceName) hasReceiver;
  final String Function() outputName;
  final double Function() masterGain;
  final bool Function() masterMuted;
  final NdiProgramOutputFramePlan? Function() framePlan;
  final void Function(bool requested) setRequested;
  final bool Function() isMounted;
  final void Function() onChanged;
  final void Function(String? message) showError;

  bool isActive = false;

  void start() {
    final sourceName = programSourceName();
    if (isActive || sourceName == null || !hasReceiver(sourceName)) return;

    session
        .start(
          sourceName: outputName(),
          masterGain: masterGain(),
          masterMuted: masterMuted(),
          framePlan: framePlan,
          onFailure: (_) {
            if (!isMounted()) return;
            showError('NDI program output stopped unexpectedly.');
            stop(updateState: false);
            onChanged();
          },
        )
        .fold(
          success: (_) {
            isActive = true;
            showError(null);
            setRequested(true);
            onChanged();
          },
          failure: (failure) {
            if (isMounted()) showError(failure.message);
          },
        );
  }

  void stop({bool updateState = true, bool clearIntent = true}) {
    session.stop().fold(
      success: (_) {},
      failure: (failure) => showError(failure.message),
    );
    isActive = false;
    if (clearIntent) setRequested(false);
    if (updateState && isMounted()) onChanged();
  }

  void dispose() {
    if (isActive) setRequested(true);
    session.dispose();
    isActive = false;
  }
}
