import 'package:zynko_core/zynko_core.dart';

import 'hub_audio_settings.dart';
import 'hub_ndi_input_catalog.dart';
import 'hub_switcher_bus.dart';
import 'hub_switcher_transition_service.dart';

/// Coordinates remembered NDI input lifecycle with the hub's switcher state.
///
/// The catalog owns source metadata; this coordinator owns the side effects
/// required when a source is mapped, changes availability, reports status, or
/// is removed.
class HubNdiInputCoordinator {
  HubNdiInputCoordinator({
    required this.catalog,
    required this.audioSettings,
    required this.switcherBus,
    required this.transitions,
    required this.cameraExists,
    required this.syncTallies,
    required this.emit,
    required this.broadcast,
    required this.cancelFadeToBlack,
    required this.publishDiagnostics,
  });

  final HubNdiInputCatalog catalog;
  final HubAudioSettings audioSettings;
  final HubSwitcherBus switcherBus;
  final HubSwitcherTransitionService transitions;
  final bool Function(String cameraId) cameraExists;
  final void Function() syncTallies;
  final void Function() emit;
  final void Function(String source) broadcast;
  final void Function() cancelFadeToBlack;
  final void Function() publishDiagnostics;

  bool mapToCamera(String sourceName, String? cameraId) {
    if (!catalog.mapToCamera(
      sourceName: sourceName,
      cameraId: cameraId,
      cameraExists: cameraId == null || cameraExists(cameraId),
    )) {
      return false;
    }
    syncTallies();
    broadcast('ndi-map');
    return true;
  }

  void setOnline(String sourceName, bool online) {
    if (!catalog.setOnline(sourceName, online)) return;
    syncTallies();
    broadcast('ndi');
  }

  void updateDiagnostics(String sourceName, NdiReceiveStatus status) {
    if (catalog.updateDiagnostics(sourceName, status)) {
      publishDiagnostics();
    }
  }

  void remove(String sourceName) {
    final inputId = HubNdiInputCatalog.inputId(sourceName);
    if (!catalog.remove(sourceName)) return;
    audioSettings.removeInput(inputId);
    if (audioSettings.programInputId == inputId) {
      audioSettings.setProgramSource(followsVideo: true);
    }
    if (switcherBus.transitionFromCameraId == inputId ||
        switcherBus.transitionToCameraId == inputId) {
      transitions.cancelMix();
    }
    switcherBus.removeInput(inputId);
    if (switcherBus.hasNoBusSelection) {
      cancelFadeToBlack();
    }
    syncTallies();
    emit();
    broadcast('ndi');
  }
}
