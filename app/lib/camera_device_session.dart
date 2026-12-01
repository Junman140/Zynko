import 'dart:async';
import 'dart:convert';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'camera_shell_platform.dart';

class CameraDeviceSnapshot {
  const CameraDeviceSnapshot({
    required this.inventory,
    required this.capabilities,
    required this.capabilitiesJson,
    required this.initialStateJson,
    required this.hardwareLabel,
  });

  final Map<String, dynamic> inventory;
  final Map<String, dynamic> capabilities;
  final String capabilitiesJson;
  final String initialStateJson;
  final String hardwareLabel;

  Map<String, dynamic>? get activePreviewFormat {
    final format = inventory['active_preview_format'];
    return format is Map ? Map<String, dynamic>.from(format) : null;
  }
}

/// Reads the native camera inventory and owns the live camera-state stream.
class CameraDeviceSession {
  CameraDeviceSession({
    required this.platform,
    this.normalizeCapabilities,
    this.initialState,
    this.stateStream,
    DiagnosticsService? diagnostics,
  }) : _logger = diagnostics == null
           ? null
           : ZynkoLogger(diagnostics: diagnostics, name: 'camera.device');

  final CameraShellPlatform platform;
  final String Function(String inputJson)? normalizeCapabilities;
  final String Function(String capabilitiesJson)? initialState;
  final Stream<String>? stateStream;
  final ZynkoLogger? _logger;

  StreamSubscription<String>? _stateSubscription;

  Future<ZynkoResult<CameraDeviceSnapshot>> loadCapabilities() async {
    try {
      final inventory = await platform.getCapabilities();
      final payload = inventory['capabilities'];
      if (payload is! Map<String, dynamic>) {
        throw const FormatException(
          'Native camera returned an invalid capability payload',
        );
      }
      final encoded = jsonEncode(payload);
      final normalized = normalizeCapabilities != null
          ? normalizeCapabilities!(encoded)
          : normalizeCameraCapabilities(inputJson: encoded);
      final capabilities = jsonDecode(normalized) as Map<String, dynamic>;
      final state = initialState != null
          ? initialState!(normalized)
          : initialCameraState(capabilitiesJson: normalized);
      final hardwareLabel =
          inventory['hardware_label']?.toString() ??
          (inventory['camera2_level'] == null
              ? 'Camera hardware'
              : 'Camera2 ${inventory['camera2_level']}');
      return ZynkoResult.success(
        CameraDeviceSnapshot(
          inventory: inventory,
          capabilities: capabilities,
          capabilitiesJson: normalized,
          initialStateJson: state,
          hardwareLabel: hardwareLabel,
        ),
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'camera.capabilities_load_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'camera.capabilities_load_failed',
          message: 'Camera capabilities could not be loaded.',
        ),
      );
    }
  }

  void subscribeState({
    required void Function(String stateJson) onState,
    required void Function(Object error) onError,
  }) {
    if (_stateSubscription != null) return;
    _stateSubscription = (stateStream ?? subscribeCameraState()).listen(
      onState,
      onError: onError,
    );
  }

  Future<void> dispose() async {
    await _stateSubscription?.cancel();
    _stateSubscription = null;
  }
}
