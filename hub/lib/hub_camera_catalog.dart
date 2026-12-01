import 'package:zynko_core/zynko_core.dart';

import 'hub_camera.dart';

/// Owns active and removed camera records and reconciles discovery updates.
class HubCameraCatalog {
  final Map<String, HubCamera> cameras = {};
  final Map<String, HubCamera> removedCameras = {};

  bool upsertDiscovered(DiscoveredCamera found) {
    final removed = removedCameras[found.cameraId];
    if (removed != null) {
      removedCameras[found.cameraId] = HubCamera(
        cameraId: found.cameraId,
        name: found.name,
        host: found.host,
        port: found.port,
        source: 'mdns',
        model: found.model,
        platform: found.platform,
        proto: found.proto,
        paired: false,
        secure: found.secure || removed.secure,
        fingerprint: found.fingerprint ?? removed.fingerprint,
      )..pinnedFingerprint = found.fingerprint ?? removed.pinnedFingerprint;
      return false;
    }

    final existing = cameras[found.cameraId];
    cameras[found.cameraId] =
        HubCamera(
            cameraId: found.cameraId,
            name: found.name,
            host: found.host,
            port: found.port,
            source: 'mdns',
            model: found.model,
            platform: found.platform,
            proto: found.proto,
            paired: found.paired || (existing?.paired ?? false),
            secure: found.secure || (existing?.secure ?? false),
            fingerprint: found.fingerprint ?? existing?.fingerprint,
          )
          ..linkHandle = existing?.linkHandle
          ..linkError = existing?.linkError
          ..stateJson = existing?.stateJson
          ..capabilitiesJson = existing?.capabilitiesJson
          ..outputJson = existing?.outputJson
          ..formatJson = existing?.formatJson
          ..lutSha256 = existing?.lutSha256
          ..lutStatus = existing?.lutStatus
          ..token = existing?.token
          ..pinnedFingerprint =
              found.fingerprint ?? existing?.pinnedFingerprint;
    return true;
  }

  HubCamera addManual({
    required String cameraId,
    required String host,
    required int port,
    required int protocolVersion,
    String name = 'Manual camera',
    bool paired = false,
    bool secure = false,
    String? fingerprint,
  }) {
    removedCameras.remove(cameraId);
    return cameras[cameraId] = HubCamera(
      cameraId: cameraId,
      name: name,
      host: host,
      port: port,
      source: 'manual',
      model: 'unknown',
      platform: 'unknown',
      proto: protocolVersion,
      paired: paired,
      secure: secure,
      fingerprint: fingerprint,
    )..pinnedFingerprint = fingerprint;
  }

  HubCamera? remove(String cameraId) {
    final camera = cameras.remove(cameraId);
    if (camera == null) return null;
    removedCameras[cameraId] = camera.copyWith(
      clearHandle: true,
      paired: false,
      clearToken: true,
      clearState: true,
      clearCapabilities: true,
      clearOutput: true,
      clearFormat: true,
      clearError: true,
      clearClockSync: true,
      clearOutputStatus: true,
      clearBatteryPercent: true,
      clearNetworkQuality: true,
      clearThermal: true,
      clearWarning: true,
      clearTally: true,
    );
    return camera;
  }

  HubCamera? restore(String cameraId) {
    final camera = removedCameras.remove(cameraId);
    if (camera == null) return null;
    cameras[cameraId] = camera;
    return camera;
  }

  HubCamera restoreRemovedSnapshot(HubCamera camera) {
    cameras.remove(camera.cameraId);
    return removedCameras[camera.cameraId] = camera;
  }
}
