import 'dart:async';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'clock_sync.dart';
import 'hub_camera.dart';
import 'hub_camera_bridge.dart';
import 'hub_camera_subsystem.dart';
import 'hub_camera_clock_sync_service.dart';
import 'hub_camera_lut_service.dart';
import 'hub_camera_control_service.dart';
import 'hub_camera_status_service.dart';
import 'hub_camera_discovery.dart';
import 'hub_camera_catalog.dart';
import 'hub_identity_repository.dart';
import 'hub_camera_inventory_coordinator.dart';
import 'hub_camera_state_service.dart';
import 'hub_camera_session_coordinator.dart';
import 'hub_audio_settings.dart';
import 'hub_audio_routing_service.dart';
import 'hub_ndi_input_catalog.dart';
import 'hub_support_link_status_projector.dart';
import 'hub_ndi_input_coordinator.dart';
import 'hub_profile.dart';
import 'hub_profile_catalog.dart';
import 'hub_profile_application_service.dart';
import 'hub_profile_repository.dart';
import 'hub_switcher_models.dart';
import 'hub_switcher_bus.dart';
import 'hub_switcher_transition_service.dart';
import 'hub_switcher_state_repository.dart';
import 'hub_switcher_tally_service.dart';
import 'hub_switcher_rights_coordinator.dart';
import 'hub_switcher_command_service.dart';
import 'hub_switcher_authority.dart';
import 'hub_switcher_audit_trail.dart';
import 'hub_switcher_runtime.dart';
import 'hub_switcher_persistence_coordinator.dart';
import 'hub_program_output_service.dart';
import 'hub_ndi_diagnostics_publisher.dart';
import 'hub_remote_controller_server_session.dart';
import 'hub_credential_store.dart';

export 'hub_camera.dart' show HubCamera;
export 'hub_profile_application_service.dart'
    show HubProfileApplicationReport, HubProfileCameraOutcome;
export 'hub_profile.dart' show HubProfile, ProfileCameraTrim;
export 'hub_switcher_models.dart' show HubSwitcherAuditEvent, HubSwitcherState;

part 'hub_controller_camera_api.dart';
part 'hub_controller_switcher_api.dart';
part 'hub_controller_profile_api.dart';
part 'hub_controller_ndi_audio_api.dart';

/// Wraps the bridge calls so widgets can be driven by an injected controller
/// in tests without touching real mDNS, pairing crypto, or a live socket.
class HubController {
  HubController({
    this.connectOverride,
    this.disconnectOverride,
    this.pairOverride,
    this.protocolVersionOverride,
    this.cameraRequestOverride,
    this.cameraBinaryOverride,
    this.eventStreamOverride,
    this.cameraBridge,
    this.lutAssetStoreOverride,
    HubCameraDiscovery? cameraDiscovery,
    HubIdentityRepository? identityRepository,
    HubProfileRepository? profileRepository,
    HubSwitcherStateRepository? switcherStateRepository,
    HubRemoteControllerServerPlatform? remoteControllerPlatform,
    HubCredentialStore? credentialStore,
    DiagnosticsService? diagnostics,
    String? hubId,
  }) : cameraDiscovery = cameraDiscovery ?? HubCameraDiscovery(),
       hubId = hubId ?? 'hub-${DateTime.now().microsecondsSinceEpoch}',
       profileRepository =
           profileRepository ?? const SharedPreferencesHubProfileRepository(),
       switcherStateRepository =
           switcherStateRepository ??
           const SharedPreferencesHubSwitcherStateRepository(),
       remoteControllerPlatform =
           remoteControllerPlatform ??
           const NativeHubRemoteControllerServerPlatform(),
       _credentialStore = credentialStore ?? FlutterSecureHubCredentialStore(),
       _identityRepositoryOverride = identityRepository,
       diagnostics = diagnostics ?? DiagnosticsService(),
       _hubIdExplicit = hubId != null;

  /// Overrides the live control-link connect call (used by tests).
  final Future<BigInt> Function(String url, String token)? connectOverride;
  final Future<void> Function(BigInt handle)? disconnectOverride;

  /// Overrides the network PAKE call in tests.
  final Future<PairingResult> Function(String url, String hubId, String pin)?
  pairOverride;

  final Future<String> Function(BigInt handle, String name, String payloadJson)?
  cameraRequestOverride;
  final Stream<HubEvent> Function(BigInt handle)? eventStreamOverride;
  final HubCameraBridge? cameraBridge;
  final Future<void> Function(BigInt handle, Uint8List bytes)?
  cameraBinaryOverride;
  final ContentAddressedAssetStore? lutAssetStoreOverride;
  final HubCameraDiscovery cameraDiscovery;
  final HubProfileRepository profileRepository;
  final HubSwitcherStateRepository switcherStateRepository;
  final HubRemoteControllerServerPlatform remoteControllerPlatform;
  final HubCredentialStore _credentialStore;
  final HubIdentityRepository? _identityRepositoryOverride;
  final DiagnosticsService diagnostics;
  late final ZynkoLogger _logger = ZynkoLogger(
    diagnostics: diagnostics,
    name: 'control_hub',
  );
  late final HubIdentityRepository _identityRepository =
      _identityRepositoryOverride ??
      SharedPreferencesHubIdentityRepository(logger: _logger);
  late final HubProfileCatalog _profileCatalog = HubProfileCatalog(
    repository: profileRepository,
    logger: _logger,
  );
  late final HubProfileApplicationService _profileApplication =
      HubProfileApplicationService(
        profileFor: _profileCatalog.byId,
        cameraIds: (requested) =>
            requested?.toList(growable: false) ??
            _cameras.keys.toList(growable: false),
        cameraFor: (cameraId) => _cameras[cameraId],
        saveCamera: (camera) => _cameras[camera.cameraId] = camera,
        applyLut: _applyProfileLut,
        applySettings: applyCameraSettings,
        setLock: setCameraLock,
        notify: _emit,
        logger: _logger,
      );

  Future<ContentAddressedAssetStore> _lutAssetStore() async =>
      lutAssetStoreOverride ??
      await ContentAddressedAssetStore.forApplication(
        pathSegments: const ['zynko', 'luts'],
        extension: 'cube',
      );

  Future<void> ensureHubId() {
    if (_hubIdExplicit) return Future<void>.value();
    return _hubIdLoadFuture ??= _loadPersistentHubId();
  }

  Future<void> _loadPersistentHubId() async {
    hubId = await _identityRepository.loadOrCreate(hubId);
  }

  /// Overrides the protocol version read from the Rust core (used by tests).
  final int? protocolVersionOverride;

  String hubId;
  final bool _hubIdExplicit;
  Future<void>? _hubIdLoadFuture;

  final HubNdiInputCatalog _ndiCatalog = HubNdiInputCatalog();
  late final HubCameraSubsystem _cameraSubsystem = HubCameraSubsystem(
    bridge: cameraBridge,
    connectOverride: connectOverride,
    disconnectOverride: disconnectOverride,
    requestOverride: cameraRequestOverride,
    eventStreamOverride: eventStreamOverride,
    binaryOverride: cameraBinaryOverride,
    pairOverride: pairOverride,
    credentialStore: _credentialStore,
    audioSettings: _audioSettings,
    switcherBus: _switcherBus,
    ndiCatalog: _ndiCatalog,
    transitions: _switcherTransitions,
    isProgramCamera: isProgramCamera,
    protocolVersion: () => this.protocolVersion,
    ensureHubId: ensureHubId,
    hubId: () => hubId,
    syncTallies: ({required source, force = false}) =>
        syncSwitcherTallyState(source: source, force: force),
    clearFadeToBlack: () =>
        _switcherCommands.cancelFadeToBlack(fadeInImmediately: true),
    broadcast: (source) => broadcastSwitcherState(source: source),
    schedulePersistence: _scheduleSwitcherStatePersist,
    notify: _emit,
    loadLutAsset: (sha256) async => (await _lutAssetStore()).load(sha256),
    logger: _logger,
  );

  late final HubNdiInputCoordinator _ndiInputs = HubNdiInputCoordinator(
    catalog: _ndiCatalog,
    audioSettings: _audioSettings,
    switcherBus: _switcherBus,
    transitions: _switcherTransitions,
    cameraExists: (cameraId) => _cameras.containsKey(cameraId),
    syncTallies: syncSwitcherTallyState,
    emit: _emit,
    broadcast: (source) => broadcastSwitcherState(source: source),
    cancelFadeToBlack: () =>
        _switcherCommands.cancelFadeToBlack(fadeInImmediately: true),
    publishDiagnostics: _publishNdiDiagnostics,
  );
  final HubSwitcherTransitionService _switcherTransitions =
      HubSwitcherTransitionService();
  final HubSwitcherBus _switcherBus = HubSwitcherBus();
  late final HubSwitcherRuntime _switcherRuntime = HubSwitcherRuntime(
    bus: _switcherBus,
    transitions: _switcherTransitions,
    audioSettings: _audioSettings,
    initialOutputName: io.Platform.localHostname,
    cameraList: () => cameraList,
    cameraFor: (cameraId) => _cameras[cameraId],
    sourceIsOnline: isSourceOnline,
    updateCameraHealth: (cameraId, {required tally, required source}) =>
        updateHealth(cameraId, tally: tally, source: source),
    requestCamera: _request,
    ndiCatalog: _ndiCatalog,
    serverIsActive: () => this.controllerServerInfo != null,
    sendRemote: (stateJson) => publishSwitcherState(stateJson: stateJson),
    schedulePersistence: _scheduleSwitcherStatePersist,
    notify: _emit,
    logger: _logger,
    remoteControllerPlatform: remoteControllerPlatform,
    ensureHubId: ensureHubId,
    hubId: () => hubId,
  );
  late final HubSwitcherPersistenceCoordinator _switcherPersistence =
      HubSwitcherPersistenceCoordinator(
        repository: switcherStateRepository,
        bus: _switcherBus,
        audioSettings: _audioSettings,
        authority: _switcherAuthority,
        cameraCatalog: _cameraCatalog,
        ndiInputs: _ndiCatalog.inputs,
        ndiCameraMappings: _ndiCatalog.cameraMappings,
        programOutputName: () => programOutputName,
        programOutputFormat: () => programOutputFormat,
        programOutputPath: () => programOutputPath,
        programOutputRequested: () => programOutputRequested,
        protocolVersion: () => this.protocolVersion,
        setProgramOutputRequested: (value) => _programOutput.requested = value,
        resetProgramOutputDefaults: () =>
            _programOutput.resetDefaults(io.Platform.localHostname),
        addManualEndpoint:
            (
              id,
              host,
              port, {
              required name,
              required paired,
              required secure,
              fingerprint,
            }) => addManual(
              id,
              host,
              port,
              name: name,
              paired: paired,
              secure: secure,
              fingerprint: fingerprint,
            ),
        syncTallies: syncSwitcherTallyState,
        emit: _emit,
        broadcast: ({required source}) =>
            broadcastSwitcherState(source: source),
        diagnostics: diagnostics,
      );
  final StreamController<List<HubCamera>> _camerasOut =
      StreamController<List<HubCamera>>.broadcast();
  late final HubNdiDiagnosticsPublisher _ndiDiagnosticsPublisher =
      HubNdiDiagnosticsPublisher(
        serverIsActive: () => this.controllerServerInfo != null,
        payloadFor: () => switcherStatePayload(source: 'ndi-diagnostics'),
        sendRemote: (stateJson) => publishSwitcherState(stateJson: stateJson),
        logger: _logger,
      );
  final HubAudioSettings _audioSettings = HubAudioSettings();

  static String ndiInputId(String sourceName) =>
      HubNdiInputCatalog.inputId(sourceName);

  String? lastDiscoveryError;
}
