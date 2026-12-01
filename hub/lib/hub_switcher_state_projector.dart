import 'hub_audio_settings.dart';
import 'hub_camera.dart';
import 'hub_switcher_models.dart';

/// Projects the domain switcher state into the controller protocol payload.
class HubSwitcherStateProjector {
  const HubSwitcherStateProjector._();

  static Map<String, dynamic> payload({
    required HubSwitcherState state,
    required String source,
    required String lastActionSource,
    required DateTime? lastActionAt,
    required String? switcherControllerId,
    required String? pendingSwitcherControllerId,
    required bool controllerSwitchLockout,
    required bool controllerReadOnlyMode,
    required bool programOutputRequested,
    required HubAudioSettings audioSettings,
    required List<Map<String, dynamic>> auditTrail,
    required Iterable<HubCamera> cameras,
    required Map<String, bool> ndiInputs,
    required Map<String, String> ndiTallies,
    required Map<String, String> ndiCameraMappings,
    required Map<String, Map<String, dynamic>> ndiInputDiagnostics,
    DateTime? now,
  }) {
    final eventSource = source.trim().isNotEmpty ? source : 'hub';
    final updatedAt = now ?? DateTime.now();
    final actionAt = lastActionAt ?? updatedAt;
    String? sourceName(String inputId) =>
        inputId.startsWith('ndi:') ? inputId.substring('ndi:'.length) : null;

    return {
      'source': eventSource,
      'lastActionSource': lastActionSource,
      'lastActionAt': actionAt.toUtc().toIso8601String(),
      'switcherControllerId': switcherControllerId,
      'pendingSwitcherControllerId': pendingSwitcherControllerId,
      'controllerSwitchLockout': controllerSwitchLockout,
      'controllerReadOnlyMode': controllerReadOnlyMode,
      'previewCameraId': state.previewCameraId,
      'programCameraId': state.programCameraId,
      'mode': state.modeLabel,
      'transition': state.transition,
      'durationMs': state.durationMs.round(),
      'transitionFromCameraId': state.transitionFromCameraId,
      'transitionToCameraId': state.transitionToCameraId,
      'transitionProgress': state.transitionProgress,
      'fadeBlackAmount': state.fadeBlackAmount,
      'fadeToBlackActive': state.fadeToBlackActive,
      'programOutputName': state.programOutputName,
      'programOutputFormat': state.programOutputFormat,
      'programOutputPath': state.programOutputPath,
      'programOutputRequested': programOutputRequested,
      'programMasterAudioGain': audioSettings.programMasterGain,
      'programMasterAudioMuted': audioSettings.programMasterMuted,
      'audioFollowsVideo': audioSettings.followsVideo,
      'programAudioInputId': audioSettings.programInputId,
      'auditTrail': auditTrail,
      'inputs': [
        ...cameras.map(
          (camera) => {
            'cameraId': camera.cameraId,
            'name': camera.name,
            'sourceType': 'camera',
            'tally': camera.tally,
            'online': camera.linkHandle != null,
            'controlConnected': camera.linkHandle != null,
            'videoOutputStatus': camera.outputStatus ?? 'unknown',
            'networkQuality': camera.networkQuality ?? 'unknown',
            'lastCameraStateAt': camera.lastStateChangeAt
                ?.toUtc()
                .toIso8601String(),
          },
        ),
        ...ndiInputs.entries.map((entry) {
          final source = sourceName(entry.key) ?? entry.key;
          return {
            'cameraId': entry.key,
            'name': source,
            'sourceType': 'ndi',
            'tally': ndiTallies[entry.key] ?? 'off',
            'online': entry.value,
            'audioGain': audioSettings.gainFor(source),
            'audioMuted': audioSettings.mutedFor(source),
            'audioDelayMs': audioSettings.delayFor(source),
            'mappedCameraId': ndiCameraMappings[source],
            ...?ndiInputDiagnostics[entry.key],
          };
        }),
      ],
      'captureCardInput': {'supported': false, 'status': 'not-integrated'},
      'updatedAt': updatedAt.toUtc().toIso8601String(),
    };
  }
}
