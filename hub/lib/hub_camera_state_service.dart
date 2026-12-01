import 'dart:convert';

import 'hub_camera.dart';

/// Applies camera state and health snapshots without owning controller streams.
class HubCameraStateService {
  HubCameraStateService({
    required Map<String, HubCamera> cameras,
    required void Function() notify,
    DateTime Function()? now,
  }) : this._(cameras, notify, now);

  HubCameraStateService._(this._cameras, this._notify, DateTime Function()? now)
    : _now = now ?? DateTime.now;

  final Map<String, HubCamera> _cameras;
  final void Function() _notify;
  final DateTime Function() _now;

  void setState(
    String cameraId,
    Map<String, dynamic> state, {
    String source = 'camera',
  }) {
    final camera = _cameras[cameraId];
    if (camera == null) return;
    _cameras[cameraId] = camera.copyWith(
      state: jsonEncode(state),
      lastStateChangeAt: _now(),
      lastStateSource: source,
      clearError: true,
    );
    _notify();
  }

  void updateHealth(
    String cameraId, {
    int? batteryPercent,
    String? thermal,
    String? networkQuality,
    String? warning,
    String? outputStatus,
    String? tally,
    bool? identify,
    String source = 'hub',
    DateTime? stateChangedAt,
    bool clearBatteryPercent = false,
    bool clearThermal = false,
    bool clearNetworkQuality = false,
    bool clearWarning = false,
    bool clearOutputStatus = false,
    bool clearTally = false,
    bool clearIdentify = false,
  }) {
    final camera = _cameras[cameraId];
    if (camera == null) return;
    _cameras[cameraId] = camera.copyWith(
      batteryPercent: batteryPercent,
      clearBatteryPercent: clearBatteryPercent,
      thermal: thermal,
      clearThermal: clearThermal,
      networkQuality: networkQuality,
      clearNetworkQuality: clearNetworkQuality,
      warning: warning,
      clearWarning: clearWarning,
      outputStatus: outputStatus,
      clearOutputStatus: clearOutputStatus,
      tally: tally,
      clearTally: clearTally,
      identify: identify,
      clearIdentify: clearIdentify,
      lastStateChangeAt: stateChangedAt ?? _now(),
      lastStateSource: source,
      clearError: true,
    );
    _notify();
  }
}
