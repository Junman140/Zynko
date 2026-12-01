import 'package:zynko_shared/zynko_shared.dart';

import 'hub_audio_settings.dart';
import 'hub_camera.dart';
import 'hub_camera_catalog.dart';
import 'hub_switcher_authority.dart';
import 'hub_switcher_bus.dart';
import 'hub_switcher_state_repository.dart';

typedef HubManualEndpointRestorer = void Function(
  String cameraId,
  String host,
  int port, {
  required String name,
  required bool paired,
  required bool secure,
  String? fingerprint,
});

/// Restores persisted switcher, audio, endpoint, and NDI input state.
class HubSwitcherStateRestorer {
  HubSwitcherStateRestorer({
    required this.repository,
    required this.bus,
    required this.audioSettings,
    required this.authority,
    required this.cameraCatalog,
    required this.ndiInputs,
    required this.ndiCameraMappings,
    required this.protocolVersion,
    required this.setProgramOutputRequested,
    required this.resetProgramOutputDefaults,
    required this.addManualEndpoint,
    required this.syncTallies,
    required this.emit,
    required this.broadcast,
    required this.setRestoring,
    DiagnosticsService? diagnostics,
  }) : _logger = diagnostics == null
           ? null
           : ZynkoLogger(diagnostics: diagnostics, name: 'hub.state_restorer');

  final HubSwitcherStateRepository repository;
  final HubSwitcherBus bus;
  final HubAudioSettings audioSettings;
  final HubSwitcherAuthority authority;
  final HubCameraCatalog cameraCatalog;
  final Map<String, bool> ndiInputs;
  final Map<String, String> ndiCameraMappings;
  final int Function() protocolVersion;
  final void Function(bool value) setProgramOutputRequested;
  final void Function() resetProgramOutputDefaults;
  final HubManualEndpointRestorer addManualEndpoint;
  final void Function() syncTallies;
  final void Function() emit;
  final void Function({required String source}) broadcast;
  final void Function(bool value) setRestoring;
  final ZynkoLogger? _logger;

  Future<ZynkoResult<void>> restore() async {
    var restorationStarted = false;
    try {
      final state = await repository.load();
      if (state == null) return const ZynkoResult<void>.success(null);
      _validatePersistedState(state);
      setRestoring(true);
      restorationStarted = true;
      bus.restorePersistedState(
        preview: state['previewCameraId']?.toString(),
        program: state['programCameraId']?.toString(),
        restoredMode: state['mode']?.toString() ?? 'direct',
        durationMs: ((state['transitionDurationMs'] as num?) ?? 500).toDouble(),
        fadeActive: state['fadeToBlackActive'] == true,
      );
      resetProgramOutputDefaults();
      audioSettings.restore(state);
      setProgramOutputRequested(state['programOutputRequested'] == true);
      authority.switchLockout = state['controllerSwitchLockout'] == true;
      authority.readOnlyMode = state['controllerReadOnlyMode'] == true;
      authority.controllerId = null;
      authority.pendingControllerId = null;

      final savedManualEndpoints = state['manualEndpoints'];
      if (savedManualEndpoints is List) {
        for (final value in savedManualEndpoints) {
          if (value is! Map) continue;
          final endpoint = Map<String, dynamic>.from(value);
          final id = endpoint['cameraId']?.toString();
          final host = endpoint['host']?.toString();
          final port = (endpoint['port'] as num?)?.toInt();
          if (id == null ||
              host == null ||
              port == null ||
              cameraCatalog.cameras.containsKey(id)) {
            continue;
          }
          addManualEndpoint(
            id,
            host,
            port,
            name: endpoint['name']?.toString() ?? 'Manual camera',
            paired: endpoint['paired'] == true,
            secure: endpoint['secure'] == true,
            fingerprint: endpoint['fingerprint']?.toString(),
          );
        }
      }

      final removedCameras = state['removedCameras'];
      if (removedCameras is List) {
        for (final value in removedCameras) {
          if (value is! Map) continue;
          final endpoint = Map<String, dynamic>.from(value);
          final id = endpoint['cameraId']?.toString();
          final host = endpoint['host']?.toString();
          final port = (endpoint['port'] as num?)?.toInt();
          if (id == null || host == null || port == null) continue;
          cameraCatalog.restoreRemovedSnapshot(
            HubCamera(
              cameraId: id,
              name: endpoint['name']?.toString() ?? id,
              host: host,
              port: port,
              source: endpoint['source']?.toString() ?? 'mdns',
              model: endpoint['model']?.toString() ?? 'unknown',
              platform: endpoint['platform']?.toString() ?? 'unknown',
              proto: (endpoint['proto'] as num?)?.toInt() ?? protocolVersion(),
              paired: endpoint['paired'] == true,
              secure: endpoint['secure'] == true,
              fingerprint: endpoint['fingerprint']?.toString(),
            )..pinnedFingerprint = endpoint['fingerprint']?.toString(),
          );
        }
      }

      final savedNdiSources = state['ndiSourceNames'];
      if (savedNdiSources is List) {
        for (final source in savedNdiSources.whereType<String>()) {
          ndiInputs.putIfAbsent(inputIdForSource(source), () => false);
        }
      }
      final savedNdiMappings = state['ndiCameraMappings'];
      if (savedNdiMappings is Map) {
        for (final entry in savedNdiMappings.entries) {
          if (entry.key is String && entry.value is String) {
            ndiCameraMappings[entry.key as String] = entry.value as String;
          }
        }
      }
      syncTallies();
      emit();
      broadcast(source: 'restore');
      return const ZynkoResult<void>.success(null);
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'switcher.state_restore_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'switcher.state_restore_failed',
          message: 'Saved switcher state could not be fully restored.',
        ),
      );
    } finally {
      if (restorationStarted) setRestoring(false);
    }
  }

  static String inputIdForSource(String sourceName) => 'ndi:$sourceName';

  /// Checks fields that are cast during restore before changing live state.
  /// Invalid persisted data therefore fails atomically instead of leaving a
  /// partially restored switcher, audio, or camera catalog.
  static void _validatePersistedState(Map<String, dynamic> state) {
    _requireNumber(state, 'transitionDurationMs');
    _requireNumber(state, 'programMasterAudioGain');
    _validateEndpointList(state['manualEndpoints'], 'manualEndpoints');
    _validateEndpointList(state['removedCameras'], 'removedCameras');

    final controls = state['ndiAudioControls'];
    if (controls is Map) {
      for (final entry in controls.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final control = entry.value as Map;
        _requireNumber(control, 'gain');
        _requireNumber(control, 'delayMs');
      }
    }
  }

  static void _validateEndpointList(Object? value, String field) {
    if (value is! List) return;
    for (final entry in value) {
      if (entry is! Map) continue;
      for (final key in entry.keys) {
        if (key is! String) {
          throw FormatException('Invalid $field entry key.');
        }
      }
      _requireNumber(entry, 'port');
      _requireNumber(entry, 'proto');
    }
  }

  static void _requireNumber(Map<dynamic, dynamic> state, String key) {
    final value = state[key];
    if (value != null && value is! num) {
      throw FormatException('Invalid persisted numeric field: $key.');
    }
  }
}
