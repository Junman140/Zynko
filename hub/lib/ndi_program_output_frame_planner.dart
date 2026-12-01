import 'hub_controller.dart';
import 'ndi_program_output_session.dart';

/// Resolves switcher buses and transition state into an NDI output frame plan.
class NdiProgramOutputFramePlanner {
  const NdiProgramOutputFramePlanner._();

  static NdiProgramOutputFramePlan? build({
    required HubController controller,
    required Map<String, BigInt> receivers,
    required bool isActive,
  }) {
    if (!isActive) return null;
    final switcher = controller.snapshotSwitcherState();
    final programName = switcher.programCameraId == null
        ? null
        : controller.ndiSourceNameForInput(switcher.programCameraId!);
    final handle = programName == null ? null : receivers[programName];
    if (handle == null) return null;
    final audioInputId = controller.programAudioInputId;
    final audioSourceName = audioInputId == null
        ? null
        : controller.ndiSourceNameForInput(audioInputId);
    final audioHandle = audioSourceName == null
        ? null
        : receivers[audioSourceName];
    final transitionFrom = switcher.transitionFromCameraId;
    final transitionTo = switcher.transitionToCameraId;
    final transitionFromName = transitionFrom == null
        ? null
        : controller.ndiSourceNameForInput(transitionFrom);
    final transitionToName = transitionTo == null
        ? null
        : controller.ndiSourceNameForInput(transitionTo);
    final fromHandle = transitionFromName == null
        ? null
        : receivers[transitionFromName];
    final toHandle = transitionToName == null
        ? null
        : receivers[transitionToName];
    return NdiProgramOutputFramePlan(
      programHandle: handle,
      audioHandle: audioHandle,
      audioFollowsVideo: controller.audioFollowsVideo,
      targetDelayMs: 33,
      fadeBlackAmount: switcher.fadeBlackAmount,
      outgoingHandle: switcher.transition == 'mix' ? fromHandle : null,
      incomingHandle: switcher.transition == 'mix' ? toHandle : null,
      mixProgress: switcher.transitionProgress,
    );
  }
}
