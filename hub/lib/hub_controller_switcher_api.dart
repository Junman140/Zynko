part of 'hub_controller.dart';

extension HubControllerSwitcherApi on HubController {
  HubSwitcherCommandService get _switcherCommands => _switcherRuntime.commands;
  HubSwitcherAuditTrail get _auditTrail => _switcherRuntime.auditTrail;
  HubSwitcherAuthority get _switcherAuthority => _switcherRuntime.authority;
  HubSwitcherRightsCoordinator get _switcherRights => _switcherRuntime.rights;
  HubSwitcherTallyService get _switcherTally => _switcherRuntime.tally;
  HubAudioRoutingService get _audioRouting => _switcherRuntime.audioRouting;
  HubProgramOutputService get _programOutput => _switcherRuntime.programOutput;

  void _scheduleSwitcherStatePersist() =>
      _switcherPersistence.schedulePersist();

  int get protocolVersion => protocolVersionOverride ?? hubProtocolVersion();

  String? get previewCameraId => _switcherBus.previewCameraId;
  set previewCameraId(String? value) => _switcherBus.previewCameraId = value;

  String? get programCameraId => _switcherBus.programCameraId;
  set programCameraId(String? value) => _switcherBus.programCameraId = value;

  String get switcherMode => _switcherBus.mode;
  set switcherMode(String value) => _switcherBus.mode = value;

  String get switcherTransition => _switcherBus.transition;
  set switcherTransition(String value) => _switcherBus.transition = value;

  bool get fadeToBlackActive => _switcherBus.fadeToBlackActive;
  set fadeToBlackActive(bool value) => _switcherBus.fadeToBlackActive = value;

  DateTime? get fadeTransitionStartedAt => _switcherBus.fadeTransitionStartedAt;
  set fadeTransitionStartedAt(DateTime? value) =>
      _switcherBus.fadeTransitionStartedAt = value;

  String? get transitionFromCameraId => _switcherBus.transitionFromCameraId;
  set transitionFromCameraId(String? value) =>
      _switcherBus.transitionFromCameraId = value;

  String? get transitionToCameraId => _switcherBus.transitionToCameraId;
  set transitionToCameraId(String? value) =>
      _switcherBus.transitionToCameraId = value;

  DateTime? get transitionStartedAt => _switcherBus.transitionStartedAt;
  set transitionStartedAt(DateTime? value) =>
      _switcherBus.transitionStartedAt = value;

  String? get switcherControllerId => _switcherAuthority.controllerId;
  set switcherControllerId(String? value) =>
      _switcherAuthority.controllerId = value;

  String? get pendingSwitcherControllerId =>
      _switcherAuthority.pendingControllerId;
  set pendingSwitcherControllerId(String? value) =>
      _switcherAuthority.pendingControllerId = value;

  bool get controllerSwitchLockout => _switcherAuthority.switchLockout;
  set controllerSwitchLockout(bool value) =>
      _switcherAuthority.switchLockout = value;

  bool get controllerReadOnlyMode => _switcherAuthority.readOnlyMode;
  set controllerReadOnlyMode(bool value) =>
      _switcherAuthority.readOnlyMode = value;

  bool get switcherActionsBlocked => _switcherAuthority.actionsBlocked;
  List<HubSwitcherAuditEvent> get switcherAuditLog => _auditTrail.events;
  String get lastActionSource => _auditTrail.lastActionSource;
  DateTime? get lastActionAt => _auditTrail.lastActionAt;

  bool _canSwitch({String? controllerId}) =>
      _switcherRuntime.canSwitch(controllerId: controllerId);

  T runWithSwitcherActionSource<T>(String source, T Function() action) =>
      _switcherRuntime.runWithActionSource(source, action);

  bool canControllerSwitch(String controllerId) =>
      _switcherAuthority.canSwitch(controllerId: controllerId);

  String get programOutputName => _programOutput.name;
  set programOutputName(String value) => _programOutput.name = value;
  String get programOutputFormat => _programOutput.format;
  set programOutputFormat(String value) => _programOutput.format = value;
  String get programOutputPath => _programOutput.path;
  set programOutputPath(String value) => _programOutput.path = value;
  double get transitionDurationMs => _switcherBus.transitionDurationMs;
  set transitionDurationMs(double value) =>
      _switcherBus.transitionDurationMs = value;
  bool get programOutputRequested => _programOutput.requested;
  ControllerServerInfo? get controllerServerInfo =>
      _switcherRuntime.remoteServerInfo;
  String? get controllerServerError => _switcherRuntime.remoteServerError;

  double get transitionProgress => _switcherRuntime.transitionProgress;
  double get fadeBlackAmount => _switcherRuntime.fadeBlackAmount;
  Stream<Map<String, dynamic>> get switcherState => _switcherRuntime.state;

  List<String> get switcherInputIds => [
    ..._cameras.keys,
    ..._ndiCatalog.inputs.keys,
  ];

  void setProgramOutputRequested(bool requested) {
    _programOutput.setRequested(requested);
  }

  Future<ZynkoResult<void>> loadSwitcherState() async {
    final restored = await _switcherPersistence.restore();
    if (restored is ZynkoFailureResult<void>) return restored;
    _cameraSubsystem.reconnectPairedCameras();
    return const ZynkoResult<void>.success(null);
  }

  void setTally(String cameraId, String tally, {String? controllerId}) =>
      _switcherRuntime.setTally(cameraId, tally, controllerId: controllerId);

  HubSwitcherState snapshotSwitcherState() => _switcherRuntime.snapshot();

  Map<String, dynamic> switcherStatePayload({String source = 'hub'}) =>
      _switcherRuntime.payload(
        source: source,
        switcherControllerId: switcherControllerId,
        pendingSwitcherControllerId: pendingSwitcherControllerId,
        controllerSwitchLockout: controllerSwitchLockout,
        controllerReadOnlyMode: controllerReadOnlyMode,
      );

  void setControllerRights({
    String? controllerId,
    bool? switchLockout,
    bool? readOnlyMode,
  }) => _switcherRights.update(
    controllerId: controllerId,
    switchLockout: switchLockout,
    readOnlyMode: readOnlyMode,
  );

  bool requestControllerSwitchingRights(String controllerId) =>
      _switcherRights.request(controllerId);

  bool approvePendingControllerSwitchingRights() => _switcherRights.approve();

  bool denyPendingControllerSwitchingRights({String? controllerId}) =>
      _switcherRights.deny(controllerId: controllerId);

  void releaseControllerSwitchingRights({String? controllerId}) =>
      _switcherRights.release(controllerId: controllerId);

  Future<ZynkoResult<ControllerServerInfo>> startRemoteControllerEndpoint({
    int port = 0,
  }) => _switcherRuntime.startRemoteControllerEndpoint(port: port);

  Future<ZynkoResult<void>> stopRemoteControllerEndpoint() =>
      _switcherRuntime.stopRemoteControllerEndpoint();

  void setProgramOutput({
    String? name,
    String? format,
    String? path,
    String? controllerId,
  }) => _programOutput.update(
    name: name,
    format: format,
    path: path,
    controllerId: controllerId,
  );

  bool selectCameraByHotkey(
    int slotIndex, {
    bool preview = false,
    String? controllerId,
  }) {
    if (!_canSwitch(controllerId: controllerId)) return false;
    final inputs = switcherInputIds;
    if (slotIndex < 1 || slotIndex > inputs.length) return false;
    final inputId = inputs[slotIndex - 1];
    if (preview) return setPreviewOnly(inputId, controllerId: controllerId);
    return setProgramCamera(inputId, controllerId: controllerId);
  }

  bool setFadeToBlack({bool active = true, String? controllerId}) =>
      _switcherCommands.setFadeToBlack(
        active: active,
        controllerId: controllerId,
      );

  void syncSwitcherTallyState({
    String source = 'switcher',
    bool force = false,
  }) => _switcherTally.sync(source: source, force: force);

  bool isPreviewCamera(String cameraId) => previewCameraId == cameraId;
  bool isProgramCamera(String cameraId) => programCameraId == cameraId;

  bool isSourceOnline(String cameraId) {
    final camera = _cameras[cameraId];
    if (camera != null) return camera.linkHandle != null;
    return _ndiCatalog.isOnline(cameraId);
  }

  bool canCutToProgram(String cameraId) => isSourceOnline(cameraId);

  bool setPreviewCamera(String cameraId, {String? controllerId}) =>
      _switcherCommands.setPreviewCamera(cameraId, controllerId: controllerId);

  bool setProgramCamera(String cameraId, {String? controllerId}) =>
      _switcherCommands.setProgramCamera(cameraId, controllerId: controllerId);

  bool selectSwitcherInput(String cameraId, {String? controllerId}) =>
      _switcherCommands.selectInput(cameraId, controllerId: controllerId);

  void setSwitcherMode(String mode, {String? controllerId}) =>
      _switcherCommands.setMode(mode, controllerId: controllerId);

  void setTransitionDuration(double milliseconds, {String? controllerId}) =>
      _switcherCommands.setDuration(milliseconds, controllerId: controllerId);

  bool cutToProgram({String? previewCamera, String? controllerId}) =>
      _switcherCommands.cutToProgram(
        previewCamera: previewCamera,
        controllerId: controllerId,
      );

  bool mixToProgram({
    String? previewCamera,
    double? durationMs,
    String? controllerId,
  }) => _switcherCommands.mixToProgram(
    previewCamera: previewCamera,
    durationMs: durationMs,
    controllerId: controllerId,
  );

  bool setPreviewOnly(String cameraId, {String? controllerId}) =>
      _switcherCommands.setPreviewOnly(cameraId, controllerId: controllerId);

  bool clearPreview({String? controllerId}) =>
      _switcherCommands.clearPreview(controllerId: controllerId);

  bool clearProgram({String? controllerId}) =>
      _switcherCommands.clearProgram(controllerId: controllerId);

  bool clearBusSelection({String? controllerId}) =>
      _switcherCommands.clearBuses(controllerId: controllerId);

  bool moveProgramToPreview({String? controllerId}) =>
      _switcherCommands.moveProgramToPreview(controllerId: controllerId);

  void broadcastSwitcherState({String source = 'hub'}) =>
      _switcherRuntime.broadcast(source: source);
}
