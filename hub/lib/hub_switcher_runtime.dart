import 'dart:async';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_audio_routing_service.dart';
import 'hub_audio_settings.dart';
import 'hub_camera.dart';
import 'hub_ndi_input_catalog.dart';
import 'hub_program_output_service.dart';
import 'hub_switcher_audit_trail.dart';
import 'hub_switcher_authority.dart';
import 'hub_switcher_bus.dart';
import 'hub_switcher_command_service.dart';
import 'hub_switcher_models.dart';
import 'hub_switcher_rights_coordinator.dart';
import 'hub_switcher_state_projector.dart';
import 'hub_switcher_state_publisher.dart';
import 'hub_switcher_tally_service.dart';
import 'hub_switcher_transition_service.dart';
import 'hub_remote_controller_command_router.dart';
import 'hub_remote_controller_server_session.dart';

typedef HubSwitcherCameraRequest = Future<String> Function(
  BigInt handle,
  String name,
  String payloadJson,
);
typedef HubSwitcherHealthUpdate = void Function(
  String cameraId, {
  required String tally,
  required String source,
});

/// Runtime policy and state for the hub switcher, with camera/NDI effects
/// injected at the controller boundary.
class HubSwitcherRuntime {
  HubSwitcherRuntime({
    required this.bus,
    required this.transitions,
    required this.audioSettings,
    required this.initialOutputName,
    required this.cameraList,
    required this.cameraFor,
    required this.sourceIsOnline,
    required this.updateCameraHealth,
    required this.requestCamera,
    required this.ndiCatalog,
    required this.serverIsActive,
    required this.sendRemote,
    required this.schedulePersistence,
    required this.notify,
    required this.logger,
    required this.remoteControllerPlatform,
    required this.ensureHubId,
    required this.hubId,
  });

  final List<HubCamera> Function() cameraList;
  final HubCamera? Function(String cameraId) cameraFor;
  final bool Function(String cameraId) sourceIsOnline;
  final HubSwitcherHealthUpdate updateCameraHealth;
  final HubSwitcherCameraRequest requestCamera;
  final HubNdiInputCatalog ndiCatalog;
  final bool Function() serverIsActive;
  final HubSwitcherStateSend sendRemote;
  final void Function() schedulePersistence;
  final void Function() notify;
  final ZynkoLogger logger;
  final HubRemoteControllerServerPlatform remoteControllerPlatform;
  final Future<void> Function() ensureHubId;
  final String Function() hubId;

  final HubSwitcherBus bus;
  final HubSwitcherTransitionService transitions;
  final HubAudioSettings audioSettings;
  final String initialOutputName;
  final HubSwitcherAuditTrail auditTrail = HubSwitcherAuditTrail();
  final HubSwitcherAuthority authority = HubSwitcherAuthority();
  final StreamController<Map<String, dynamic>> _stateOut =
      StreamController<Map<String, dynamic>>.broadcast();
  String _activeActionSource = '';

  Stream<Map<String, dynamic>> get state => _stateOut.stream;

  String get mixActionSource => auditTrail.mixActionSource;
  String get fadeActionSource => auditTrail.fadeActionSource;

  bool canSwitch({String? controllerId}) =>
      authority.canSwitch(controllerId: controllerId);

  T runWithActionSource<T>(String source, T Function() action) {
    final previous = _activeActionSource;
    _activeActionSource = source.trim().isEmpty ? 'hub' : source.trim();
    try {
      return action();
    } finally {
      _activeActionSource = previous;
    }
  }

  void recordAction(
    String source, {
    String action = 'switcher.action',
    String? inputId,
  }) {
    auditTrail.record(
      source: source,
      activeSource: _activeActionSource,
      action: action,
      inputId: inputId,
    );
  }

  late final HubSwitcherCommandService commands = HubSwitcherCommandService(
    bus: bus,
    transitions: transitions,
    canAct: canSwitch,
    isOnline: sourceIsOnline,
    syncTallies: ({source = 'switcher', force = false}) =>
        syncTallies(source: source, force: force),
    recordAction: recordAction,
    emit: notify,
    broadcast: ({required source}) => broadcast(source: source),
    mixActionSource: () => mixActionSource,
    fadeActionSource: () => fadeActionSource,
    fadeBlackAmount: () => fadeBlackAmount,
  );

  late final HubSwitcherRightsCoordinator rights = HubSwitcherRightsCoordinator(
    authority: authority,
    recordAction: (actor, {required action}) =>
        recordAction(actor, action: action),
    notify: notify,
    broadcast: ({required source}) => broadcast(source: source),
  );

  late final HubSwitcherTallyService tally = HubSwitcherTallyService(
    cameraFor: cameraFor,
    cameras: cameraList,
    ndiInputs: ndiCatalog.inputs,
    ndiTallies: ndiCatalog.tallies,
    ndiCameraMappings: ndiCatalog.cameraMappings,
    canSwitch: canSwitch,
    actionsBlocked: () => authority.actionsBlocked,
    previewCameraId: () => bus.previewCameraId,
    programCameraId: () => bus.programCameraId,
    transition: () => bus.transition,
    transitionToCameraId: () => bus.transitionToCameraId,
    updateHealth: updateCameraHealth,
    request: requestCamera,
    recordAction: recordAction,
    broadcast: ({required source}) => broadcast(source: source),
    logger: logger,
  );

  late final HubAudioRoutingService audioRouting = HubAudioRoutingService(
    settings: audioSettings,
    actionsBlocked: () => authority.actionsBlocked,
    sourceIsOnline: sourceIsOnline,
    broadcast: (source) => broadcast(source: source),
  );

  late final HubProgramOutputService programOutput = HubProgramOutputService(
    initialName: initialOutputName,
    canAct: (controllerId) => canSwitch(controllerId: controllerId),
    recordAction: (source, {required action}) =>
        recordAction(source, action: action),
    emit: notify,
    broadcast: (source) => broadcast(source: source),
  );

  late final HubRemoteControllerServerSession remoteServer =
      HubRemoteControllerServerSession(
        platform: remoteControllerPlatform,
        onCommand: (raw) => commandRouter.handle(raw),
        onChanged: notify,
        onStarted: () => broadcast(source: 'hub'),
        logger: logger,
      );

  late final HubRemoteControllerCommandRouter commandRouter =
      HubRemoteControllerCommandRouter(
        requestRights: (controllerId) => rights.request(controllerId),
        releaseRights: (controllerId) =>
            rights.release(controllerId: controllerId),
        cancelRightsRequest: (controllerId) =>
            rights.deny(controllerId: controllerId),
        switchAction:
            ({
              required action,
              required controllerId,
              inputId,
              durationMs,
              required fadeActive,
            }) => switch (action) {
              'select_program' when inputId != null =>
                commands.setProgramCamera(inputId, controllerId: controllerId),
              'select_preview' when inputId != null =>
                commands.setPreviewCamera(inputId, controllerId: controllerId),
              'cut' => commands.cutToProgram(
                previewCamera: inputId,
                controllerId: controllerId,
              ),
              'mix' => commands.mixToProgram(
                previewCamera: inputId,
                durationMs: durationMs,
                controllerId: controllerId,
              ),
              'fade' => commands.setFadeToBlack(
                active: fadeActive,
                controllerId: controllerId,
              ),
              _ => false,
            },
        recordRejectedSwitch: (controllerId) =>
            recordAction(controllerId, action: 'controller-command-rejected'),
        onCommandHandled: (controllerId) {
          broadcast(source: controllerId);
          notify();
        },
        onError: (error) => remoteServer.setError(error),
      );

  ControllerServerInfo? get remoteServerInfo => remoteServer.info;
  String? get remoteServerError => remoteServer.error;

  Future<ZynkoResult<ControllerServerInfo>> startRemoteControllerEndpoint({
    int port = 0,
  }) async {
    try {
      await ensureHubId();
    } catch (error, stackTrace) {
      logger.log(
        Level.WARNING,
        'controller.server_identity_failed',
        error: error,
        stackTrace: stackTrace,
      );
      const failure = ZynkoFailure(
        code: 'controller.server_identity_failed',
        message: 'Could not prepare the controller endpoint identity.',
      );
      remoteServer.reportFailure(failure);
      return const ZynkoResult.failure(failure);
    }
    return remoteServer.start(hubId: hubId(), port: port);
  }

  Future<ZynkoResult<void>> stopRemoteControllerEndpoint() =>
      remoteServer.stop();

  double get transitionProgress {
    if (bus.transition == 'ftb' && bus.fadeTransitionStartedAt != null) {
      return transitions.progress(
        bus.fadeTransitionStartedAt,
        bus.transitionDurationMs,
      );
    }
    if (bus.transition != 'mix') return 0;
    return transitions.progress(
      bus.transitionStartedAt,
      bus.transitionDurationMs,
    );
  }

  double get fadeBlackAmount => transitions.fadeAmount(
    transitioning: bus.transition == 'ftb',
    active: bus.fadeToBlackActive,
    startedAt: bus.fadeTransitionStartedAt,
    durationMs: bus.transitionDurationMs,
    startAmount: bus.fadeStartAmount,
    targetAmount: bus.fadeTargetAmount,
  );

  HubSwitcherState snapshot() => HubSwitcherState(
    previewCameraId: bus.previewCameraId,
    programCameraId: bus.programCameraId,
    mode: bus.mode,
    transition: bus.transition,
    durationMs: bus.transitionDurationMs,
    transitionFromCameraId: bus.transitionFromCameraId,
    transitionToCameraId: bus.transitionToCameraId,
    transitionProgress: transitionProgress,
    fadeBlackAmount: fadeBlackAmount,
    fadeToBlackActive: bus.fadeToBlackActive,
    programOutputName: programOutput.name,
    programOutputFormat: programOutput.format,
    programOutputPath: programOutput.path,
  );

  Map<String, dynamic> payload({
    required String source,
    required String? switcherControllerId,
    required String? pendingSwitcherControllerId,
    required bool controllerSwitchLockout,
    required bool controllerReadOnlyMode,
  }) => HubSwitcherStateProjector.payload(
    state: snapshot(),
    source: source,
    lastActionSource: auditTrail.lastActionSource,
    lastActionAt: auditTrail.lastActionAt,
    switcherControllerId: switcherControllerId,
    pendingSwitcherControllerId: pendingSwitcherControllerId,
    controllerSwitchLockout: controllerSwitchLockout,
    controllerReadOnlyMode: controllerReadOnlyMode,
    programOutputRequested: programOutput.requested,
    audioSettings: audioSettings,
    auditTrail: auditTrail.recentPayload(),
    cameras: cameraList(),
    ndiInputs: ndiCatalog.inputs,
    ndiTallies: ndiCatalog.tallies,
    ndiCameraMappings: ndiCatalog.cameraMappings,
    ndiInputDiagnostics: ndiCatalog.diagnostics,
  );

  late final HubSwitcherStatePublisher publisher = HubSwitcherStatePublisher(
    stateOut: _stateOut,
    payloadFor: ({source = 'hub'}) => payload(
      source: source,
      switcherControllerId: authority.controllerId,
      pendingSwitcherControllerId: authority.pendingControllerId,
      controllerSwitchLockout: authority.switchLockout,
      controllerReadOnlyMode: authority.readOnlyMode,
    ),
    serverIsActive: serverIsActive,
    sendRemote: sendRemote,
    schedulePersistence: schedulePersistence,
    logger: logger,
  );

  void broadcast({String source = 'hub'}) =>
      publisher.broadcast(source: source);

  void syncTallies({String source = 'switcher', bool force = false}) =>
      tally.sync(source: source, force: force);

  void setTally(String cameraId, String value, {String? controllerId}) =>
      tally.setTally(cameraId, value, controllerId: controllerId);

  void dispose() {
    transitions.dispose();
    unawaited(_stateOut.close());
  }
}
