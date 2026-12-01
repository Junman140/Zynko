import 'hub_camera.dart';

/// Resolves a single camera name embedded in an NDI source name.
String? resolveNdiSourceCameraId(
  String sourceName,
  Iterable<HubCamera> cameras,
) {
  final normalizedSource = _normalizeName(sourceName);
  final matches = cameras.where((camera) {
    final normalizedCamera = _normalizeName(camera.name);
    return normalizedCamera.isNotEmpty &&
        (normalizedSource == normalizedCamera ||
            normalizedSource.endsWith(' $normalizedCamera') ||
            normalizedSource.contains(' $normalizedCamera '));
  });
  if (matches.length != 1) return null;
  return matches.single.cameraId;
}

String _normalizeName(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
