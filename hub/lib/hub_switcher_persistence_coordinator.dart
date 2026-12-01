import 'dart:async';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_audio_settings.dart';
import 'hub_camera_catalog.dart';
import 'hub_switcher_authority.dart';
import 'hub_switcher_bus.dart';
import 'hub_switcher_state_persistence.dart';
import 'hub_switcher_state_repository.dart';
import 'hub_switcher_state_restorer.dart';

/// Coordinates debounced persistence and restoration of switcher state.
class HubSwitcherPersistenceCoordinator {
  HubSwitcherPersistenceCoordinator({
    required HubSwitcherStateRepository repository,
    required HubSwitcherBus bus,
    required HubAudioSettings audioSettings,
    required HubSwitcherAuthority authority,
    required HubCameraCatalog cameraCatalog,
    required Map<String, bool> ndiInputs,
    required Map<String, String> ndiCameraMappings,
    required String Function() programOutputName,
    required String Function() programOutputFormat,
    required String Function() programOutputPath,
    required bool Function() programOutputRequested,
    required int Function() protocolVersion,
    required void Function(bool value) setProgramOutputRequested,
    required void Function() resetProgramOutputDefaults,
    required HubManualEndpointRestorer addManualEndpoint,
    required void Function() syncTallies,
    required void Function() emit,
    required void Function({required String source}) broadcast,
    required DiagnosticsService diagnostics,
  }) {
    _persistence = HubSwitcherStatePersistence(
      repository: repository,
      bus: bus,
      audioSettings: audioSettings,
      authority: authority,
      cameraCatalog: cameraCatalog,
      ndiInputs: ndiInputs,
      ndiCameraMappings: ndiCameraMappings,
      programOutputName: programOutputName,
      programOutputFormat: programOutputFormat,
      programOutputPath: programOutputPath,
      programOutputRequested: programOutputRequested,
      diagnostics: diagnostics,
    );
    _restorer = HubSwitcherStateRestorer(
      repository: repository,
      bus: bus,
      audioSettings: audioSettings,
      authority: authority,
      cameraCatalog: cameraCatalog,
      ndiInputs: ndiInputs,
      ndiCameraMappings: ndiCameraMappings,
      protocolVersion: protocolVersion,
      setProgramOutputRequested: setProgramOutputRequested,
      resetProgramOutputDefaults: resetProgramOutputDefaults,
      addManualEndpoint: addManualEndpoint,
      syncTallies: syncTallies,
      emit: emit,
      broadcast: broadcast,
      setRestoring: (value) => _restoring = value,
      diagnostics: diagnostics,
    );
  }

  late final HubSwitcherStatePersistence _persistence;
  late final HubSwitcherStateRestorer _restorer;
  Timer? _persistTimer;
  bool _restoring = false;

  Future<ZynkoResult<void>> restore() => _restorer.restore();
  Future<void> persist() => _persistence.persist();

  void schedulePersist() {
    if (_restoring) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 200), () {
      _persistTimer = null;
      unawaited(persist());
    });
  }

  void dispose() {
    _persistTimer?.cancel();
    _persistTimer = null;
    unawaited(persist());
  }
}
