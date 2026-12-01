import 'package:zynko_shared/zynko_shared.dart';

import 'hub_audio_settings.dart';
import 'hub_camera.dart';
import 'hub_camera_catalog.dart';
import 'hub_switcher_authority.dart';
import 'hub_switcher_bus.dart';
import 'hub_switcher_state_repository.dart';

/// Builds and persists the existing switcher-state snapshot.
class HubSwitcherStatePersistence {
  HubSwitcherStatePersistence({
    required this.repository,
    required this.bus,
    required this.audioSettings,
    required this.authority,
    required this.cameraCatalog,
    required this.ndiInputs,
    required this.ndiCameraMappings,
    required this.programOutputName,
    required this.programOutputFormat,
    required this.programOutputPath,
    required this.programOutputRequested,
    DiagnosticsService? diagnostics,
  }) : _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'hub.state_persistence',
             );

  final HubSwitcherStateRepository repository;
  final HubSwitcherBus bus;
  final HubAudioSettings audioSettings;
  final HubSwitcherAuthority authority;
  final HubCameraCatalog cameraCatalog;
  final Map<String, bool> ndiInputs;
  final Map<String, String> ndiCameraMappings;
  final String Function() programOutputName;
  final String Function() programOutputFormat;
  final String Function() programOutputPath;
  final bool Function() programOutputRequested;
  final ZynkoLogger? _logger;

  Future<void> persist() async {
    try {
      await repository.save(snapshot());
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'switcher.state_persist_failed',
        error: error,
        stackTrace: stackTrace,
      );
      // Persistence is best-effort; production video/control remain available.
    }
  }

  Map<String, dynamic> snapshot() => {
    'previewCameraId': bus.previewCameraId,
    'programCameraId': bus.programCameraId,
    'mode': bus.mode,
    'transitionDurationMs': bus.transitionDurationMs,
    'programOutputName': programOutputName(),
    'programOutputFormat': programOutputFormat(),
    'programOutputPath': programOutputPath(),
    ...audioSettings.toJson(),
    'fadeToBlackActive': bus.fadeToBlackActive,
    'programOutputRequested': programOutputRequested(),
    'controllerSwitchLockout': authority.switchLockout,
    'controllerReadOnlyMode': authority.readOnlyMode,
    'ndiSourceNames': ndiInputs.keys
        .where((id) => id.startsWith('ndi:'))
        .map((id) => id.substring('ndi:'.length))
        .toList(growable: false),
    'ndiCameraMappings': Map<String, String>.of(ndiCameraMappings),
    'removedCameras': [
      for (final camera in cameraCatalog.removedCameras.values)
        _removedCameraSnapshot(camera),
    ],
    'manualEndpoints': [
      for (final camera in cameraCatalog.cameras.values)
        if (camera.source == 'manual') _manualEndpointSnapshot(camera),
    ],
  };

  Map<String, dynamic> _removedCameraSnapshot(HubCamera camera) => {
    'cameraId': camera.cameraId,
    'name': camera.name,
    'host': camera.host,
    'port': camera.port,
    'source': camera.source,
    'model': camera.model,
    'platform': camera.platform,
    'proto': camera.proto,
    'paired': camera.paired,
    'secure': camera.secure,
    if (camera.fingerprint != null) 'fingerprint': camera.fingerprint,
  };

  Map<String, dynamic> _manualEndpointSnapshot(HubCamera camera) => {
    'cameraId': camera.cameraId,
    'name': camera.name,
    'host': camera.host,
    'port': camera.port,
    'paired': camera.paired,
    'secure': camera.secure,
    if (camera.fingerprint != null) 'fingerprint': camera.fingerprint,
  };
}
