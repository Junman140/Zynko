import 'dart:async';
import 'dart:typed_data';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_audio_settings.dart';
import 'hub_camera.dart';
import 'hub_camera_bridge.dart';
import 'hub_camera_catalog.dart';
import 'hub_camera_clock_sync_service.dart';
import 'hub_camera_control_service.dart';
import 'hub_camera_event_router.dart';
import 'hub_camera_inventory_coordinator.dart';
import 'hub_camera_link_lifecycle.dart';
import 'hub_camera_lut_service.dart';
import 'hub_camera_pairing.dart';
import 'hub_camera_response_mapper.dart';
import 'hub_camera_session_coordinator.dart';
import 'hub_camera_state_service.dart';
import 'hub_camera_status_service.dart';
import 'hub_credential_store.dart';
import 'hub_ndi_input_catalog.dart';
import 'hub_switcher_bus.dart';
import 'hub_switcher_transition_service.dart';

typedef HubCameraTallySync = void Function({
  required String source,
  bool force,
});

/// Composes the camera bridge, domain services, catalog, and link lifecycle.
/// Cross-domain effects are injected so HubController remains the boundary
/// between camera operations and switcher publication/persistence.
class HubCameraSubsystem {
  HubCameraSubsystem({
    required HubCameraBridge? bridge,
    HubBridgeConnectOverride? connectOverride,
    HubBridgeDisconnectOverride? disconnectOverride,
    HubBridgeRequestOverride? requestOverride,
    HubBridgeEventStreamOverride? eventStreamOverride,
    HubBridgeBinaryOverride? binaryOverride,
    required this.pairOverride,
    required this.audioSettings,
    required this.switcherBus,
    required this.ndiCatalog,
    required this.transitions,
    required this.protocolVersion,
    required this.ensureHubId,
    required this.hubId,
    required this.isProgramCamera,
    required this.syncTallies,
    required this.clearFadeToBlack,
    required this.broadcast,
    required this.schedulePersistence,
    required this.notify,
    required this.loadLutAsset,
    required this.logger,
    required this.credentialStore,
  }) : bridge =
           bridge ??
           NativeHubCameraBridge(
             connectOverride: connectOverride,
             disconnectOverride: disconnectOverride,
             requestOverride: requestOverride,
             eventStreamOverride: eventStreamOverride,
             binaryOverride: binaryOverride,
           );

  final HubCameraBridge bridge;
  final Future<PairingResult> Function(String url, String hubId, String pin)?
  pairOverride;
  final HubAudioSettings audioSettings;
  final HubSwitcherBus switcherBus;
  final HubNdiInputCatalog ndiCatalog;
  final HubSwitcherTransitionService transitions;
  final int Function() protocolVersion;
  final Future<void> Function() ensureHubId;
  final String Function() hubId;
  final bool Function(String cameraId) isProgramCamera;
  final HubCameraTallySync syncTallies;
  final void Function() clearFadeToBlack;
  final void Function(String source) broadcast;
  final void Function() schedulePersistence;
  final void Function() notify;
  final Future<Uint8List?> Function(String sha256) loadLutAsset;
  final ZynkoLogger logger;
  final HubCredentialStore credentialStore;

  final HubCameraCatalog catalog = HubCameraCatalog();
  Map<String, HubCamera> get cameras => catalog.cameras;
  Map<String, HubCamera> get removedCameras => catalog.removedCameras;

  late final HubCameraStateService state = HubCameraStateService(
    cameras: cameras,
    notify: notify,
  );

  Future<String> request(BigInt handle, String name, String payloadJson) =>
      bridge.request(handle, name, payloadJson);

  Future<void> disconnectHandle(BigInt handle) => bridge.disconnect(handle);

  void applyHealthPayload(String cameraId, Map<String, dynamic> health) {
    final values = HubCameraResponseMapper.health(health);
    state.updateHealth(
      cameraId,
      batteryPercent: values.batteryPercent,
      clearBatteryPercent: values.clearBatteryPercent,
      thermal: values.thermal,
      clearThermal: values.clearThermal,
      warning: values.warning,
      clearWarning: values.clearWarning,
      networkQuality: values.networkQuality,
      clearNetworkQuality: values.clearNetworkQuality,
      source: 'camera',
    );
  }

  void recordError(String cameraId, Object error, [StackTrace? stackTrace]) {
    final camera = cameras[cameraId];
    if (camera == null) return;
    if (error is! String) {
      logger.log(
        Level.WARNING,
        'camera.operation_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
    }
    cameras[cameraId] = camera.copyWith(
      error: error is String ? error : 'The camera operation failed.',
    );
    notify();
  }

  late final HubCameraClockSyncService clockSync = HubCameraClockSyncService(
    cameras: cameras,
    request: request,
    emit: notify,
    logger: logger,
  );

  late final HubCameraLinkLifecycle linkLifecycle = HubCameraLinkLifecycle(
    canReconnect: (cameraId) {
      final camera = cameras[cameraId];
      return camera != null && camera.paired && camera.token != null;
    },
    onReconnect: (cameraId) => unawaited(connect(cameraId).then<void>((_) {})),
  );

  late final HubCameraPairingService pairing = HubCameraPairingService(
    pairOverride: pairOverride,
    logger: logger,
    connectWithIdentity: (url, token, fingerprint) =>
        bridge.connect(url: url, token: token, pinnedFingerprint: fingerprint),
  );

  late final HubCameraControlService control = HubCameraControlService(
    cameraFor: (cameraId) => cameras[cameraId],
    saveCamera: (camera) {
      cameras[camera.cameraId] = camera;
      notify();
    },
    request: request,
    requestState: status.requestState,
    updateHealth: (cameraId, {outputStatus, identify, required source}) =>
        state.updateHealth(
          cameraId,
          outputStatus: outputStatus,
          identify: identify,
          source: source,
        ),
    recordFailure: (cameraId, message) => recordError(cameraId, message),
    logger: logger,
  );

  late final HubCameraStatusService status = HubCameraStatusService(
    cameraFor: (cameraId) => cameras[cameraId],
    saveCamera: (camera) => cameras[camera.cameraId] = camera,
    request: request,
    applyHealth: applyHealthPayload,
    applyOutputStatus: (cameraId, status) =>
        state.updateHealth(cameraId, outputStatus: status, source: 'camera'),
    isProgramCamera: isProgramCamera,
    recordFailure: (cameraId, message) => recordError(cameraId, message),
    notify: notify,
    logger: logger,
  );

  late final HubCameraLutService lut = HubCameraLutService(
    cameraFor: (cameraId) => cameras[cameraId],
    bridge: bridge,
    lifecycle: linkLifecycle,
    request: request,
    loadAsset: loadLutAsset,
    recordError: recordError,
  );

  late final HubCameraEventRouter eventRouter = HubCameraEventRouter(
    cameras: cameras,
    binaryUploadWaiters: lut.binaryUploadWaiters,
    lutApplyWaiters: lut.lutApplyWaiters,
    onDisconnected: (cameraId, reason) =>
        session.handleDisconnected(cameraId, reason),
    setCameraState: state.setState,
    applyCameraHealth: applyHealthPayload,
    updateHealth: (cameraId, {outputStatus, source = 'hub'}) => state
        .updateHealth(cameraId, outputStatus: outputStatus, source: source),
    emit: notify,
    logger: logger,
  );

  late final HubCameraSessionCoordinator session = HubCameraSessionCoordinator(
    cameraFor: (cameraId) => cameras[cameraId],
    cameraIds: () => cameras.keys.toList(growable: false),
    saveCamera: (camera) => cameras[camera.cameraId] = camera,
    bridge: bridge,
    pairing: pairing,
    lifecycle: linkLifecycle,
    status: status,
    clockSync: clockSync,
    onEvent: eventRouter.handle,
    ensureHubId: ensureHubId,
    hubId: hubId,
    protocolVersion: protocolVersion,
    credentialStore: credentialStore,
    syncTallies: syncTallies,
    notify: notify,
    logger: logger,
  );

  late final HubCameraInventoryCoordinator inventory =
      HubCameraInventoryCoordinator(
        catalog: catalog,
        audioSettings: audioSettings,
        switcherBus: switcherBus,
        ndiCatalog: ndiCatalog,
        protocolVersion: protocolVersion,
        clearRemoteTally: (handle) async {
          await request(handle, 'camera.tally', '{"tally":"off"}');
        },
        disconnectHandle: disconnectHandle,
        prepareForRemoval: session.prepareForRemoval,
        deleteCredential: session.forgetCredential,
        markAvailable: linkLifecycle.markAvailable,
        reconnect: (cameraId) => connect(cameraId).then<void>((_) {}),
        cancelMix: transitions.cancelMix,
        cancelFadeToBlack: clearFadeToBlack,
        syncTallies: () => syncTallies(source: 'switcher'),
        emit: notify,
        broadcast: broadcast,
        schedulePersistence: schedulePersistence,
        logger: logger,
      );

  Future<ZynkoResult<void>> connect(String cameraId, {String? token}) =>
      session.connect(cameraId, token: token);

  Future<ZynkoResult<void>> pair(String cameraId, String pin) =>
      session.pair(cameraId, pin);

  void reconnectPairedCameras() => session.reconnectPairedCameras();

  Future<ZynkoResult<void>> disconnect(String cameraId) =>
      session.disconnect(cameraId);

  Future<ZynkoResult<void>> unpair(String cameraId) => session.unpair(cameraId);

  Future<void> dispose() async {
    await linkLifecycle.dispose();
    lut.dispose();
    control.dispose();
    await session.dispose();
  }
}
