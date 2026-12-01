import 'package:flutter/foundation.dart';

import 'camera_runtime_state.dart';

/// Flutter's Android texture includes the sensor quarter-turn in its image.
/// Remove that turn before rotating the texture into the monitor viewport.
int cameraMonitorTextureRotation(
  CameraRuntimeState runtime,
  TargetPlatform platform,
) {
  final rotation = cameraPreviewRotation(runtime);
  if (platform != TargetPlatform.android) return rotation;
  final sensor =
      (_selectedLens(runtime)['sensor_orientation'] as num?)?.toInt() ?? 0;
  return (rotation - sensor + 360) % 360;
}

/// Resolves the preview texture rotation from native and camera metadata.
int cameraPreviewRotation(CameraRuntimeState runtime) {
  final nativeRotation =
      (runtime.actualValues['preview_rotation_degrees'] as num?)?.toInt();
  if (nativeRotation != null) return nativeRotation % 360;
  final lens = _selectedLens(runtime);
  final diagnostics = runtime.diagnostics;
  final sensor = (lens['sensor_orientation'] as num?)?.toInt() ?? 0;
  final display =
      (diagnostics['display_rotation_degrees'] as num?)?.toInt() ?? 0;
  final front = lens['facing'] == 'front';
  return front ? (sensor + display) % 360 : (sensor - display + 360) % 360;
}

Map<String, dynamic> _selectedLens(CameraRuntimeState runtime) {
  final diagnostics = runtime.diagnostics;
  final capabilityData = diagnostics['capabilities'];
  final lenses = capabilityData is Map ? capabilityData['lenses'] : null;
  final primaryCameraId = diagnostics['primary_camera_id']?.toString();
  final selectedLensId =
      runtime.actualValues['lens_id'] as String? ??
      runtime.actualValues['lens'] as String? ??
      (primaryCameraId == null ? null : 'camera-$primaryCameraId');
  return lenses is List
      ? lenses.whereType<Map>().cast<Map<String, dynamic>>().firstWhere(
          (value) => value['id'] == selectedLensId,
          orElse: () => const {},
        )
      : const <String, dynamic>{};
}
