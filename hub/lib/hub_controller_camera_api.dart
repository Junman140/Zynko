part of 'hub_controller.dart';

extension HubControllerCameraApi on HubController {
  HubCameraCatalog get _cameraCatalog => _cameraSubsystem.catalog;
  Map<String, HubCamera> get _cameras => _cameraSubsystem.cameras;
  Map<String, HubCamera> get _removedCameras => _cameraSubsystem.removedCameras;
  HubCameraControlService get _cameraControl => _cameraSubsystem.control;
  HubCameraStatusService get _cameraStatus => _cameraSubsystem.status;
  HubCameraLutService get _cameraLut => _cameraSubsystem.lut;
  HubCameraSessionCoordinator get _cameraSession => _cameraSubsystem.session;
  HubCameraInventoryCoordinator get _cameraInventory =>
      _cameraSubsystem.inventory;
  HubCameraStateService get _cameraState => _cameraSubsystem.state;
  HubCameraClockSyncService get _cameraClockSync => _cameraSubsystem.clockSync;

  void _upsertDiscovered(DiscoveredCamera found) =>
      _cameraInventory.upsertDiscovered(found);

  Future<String> _request(BigInt handle, String name, String payloadJson) =>
      _cameraSubsystem.request(handle, name, payloadJson);

  void _emit() {
    if (!_camerasOut.isClosed) _camerasOut.add(cameraList);
  }

  void dispose() {
    unawaited(cameraDiscovery.stop());
    unawaited(
      _switcherRuntime.stopRemoteControllerEndpoint().then<void>((_) {}),
    );
    unawaited(_cameraSubsystem.dispose());
    _switcherRuntime.dispose();
    _switcherPersistence.dispose();
    _camerasOut.close();
    unawaited(_profileCatalog.dispose());
  }

  Stream<List<HubCamera>> get cameras => _camerasOut.stream;

  List<HubCamera> get cameraList => _cameras.values.toList(growable: false);

  List<HubCamera> get removedCameraList =>
      List<HubCamera>.unmodifiable(_removedCameras.values);

  bool get isScanning => cameraDiscovery.isScanning;

  /// Poll mDNS until cameras appear; errors leave the manual path available.
  Future<void> startDiscovery({int pollTimeoutMs = 1500}) async {
    if (cameraDiscovery.isScanning) return;
    await cameraDiscovery.start(
      pollTimeoutMs: pollTimeoutMs,
      onCamera: _upsertDiscovered,
      onError: (error) async {
        _logger.log(Level.WARNING, 'camera.discovery_failed', error: error);
        lastDiscoveryError =
            'Camera discovery failed. You can add a camera by address.';
        _emit();
      },
    );
    _emit();
  }

  Future<void> stopDiscovery() async {
    await cameraDiscovery.stop();
    _emit();
  }

  /// Add a camera by explicit host/port when discovery is unavailable.
  void addManual(
    String cameraId,
    String host,
    int port, {
    String name = 'Manual camera',
    bool paired = false,
    bool secure = false,
    String? fingerprint,
  }) => _cameraInventory.addManual(
    cameraId,
    host,
    port,
    name: name,
    paired: paired,
    secure: secure,
    fingerprint: fingerprint,
  );

  Future<ZynkoResult<void>> removeCamera(String cameraId) =>
      _cameraInventory.remove(cameraId);

  void restoreCamera(String cameraId) => _cameraInventory.restore(cameraId);

  /// Open an authenticated control link to a discovered or manual camera.
  Future<ZynkoResult<void>> connect(String cameraId, {String? token}) =>
      _cameraSession.connect(cameraId, token: token);

  /// Pair using the displayed PIN, then connect with the issued credential.
  Future<ZynkoResult<void>> pair(String cameraId, String pin) async {
    final result = await _cameraSubsystem.pair(cameraId, pin);
    _scheduleSwitcherStatePersist();
    return result;
  }

  Future<ZynkoResult<ClockSyncEstimate?>> synchronizeCameraClock(
    String cameraId, {
    int sampleCount = 10,
  }) => _cameraClockSync.synchronize(cameraId, sampleCount: sampleCount);

  ClockSyncEstimate? clockSyncFor(String cameraId) =>
      _cameras[cameraId]?.clockSync;

  Future<ZynkoResult<void>> disconnect(String cameraId) =>
      _cameraSession.disconnect(cameraId);

  Future<ZynkoResult<void>> unpair(String cameraId) async {
    final result = await _cameraSubsystem.unpair(cameraId);
    _scheduleSwitcherStatePersist();
    return result;
  }

  Future<ZynkoResult<String>> requestState(String cameraId) =>
      _cameraStatus.requestState(cameraId);

  Future<ZynkoResult<Map<String, dynamic>>> requestCapabilities(
    String cameraId,
  ) => _cameraStatus.requestCapabilities(cameraId);

  Future<ZynkoResult<void>> requestHealth(String cameraId) =>
      _cameraStatus.requestHealth(cameraId);

  Future<ZynkoResult<void>> requestOutput(String cameraId) =>
      _cameraStatus.requestOutput(cameraId);

  Future<ZynkoResult<Map<String, dynamic>>> requestFormat(String cameraId) =>
      _cameraStatus.requestFormat(cameraId);

  Future<ZynkoResult<void>> applyCameraFormat(
    String cameraId, {
    required int width,
    required int height,
    required int fps,
    bool force = false,
  }) => _cameraStatus.applyFormat(
    cameraId,
    width: width,
    height: height,
    fps: fps,
    force: force,
  );

  void setCameraState(
    String cameraId,
    Map<String, dynamic> state, {
    String source = 'camera',
  }) => _cameraState.setState(cameraId, state, source: source);

  Future<ZynkoResult<void>> applyCameraSettings(
    String cameraId,
    Map<String, dynamic> patch,
  ) => _cameraControl.applySettings(cameraId, patch);

  Future<ZynkoResult<void>> setCameraLock(
    String cameraId,
    String lock,
    bool on,
  ) => _cameraControl.setLock(cameraId, lock, on);

  Future<ZynkoResult<void>> setCameraOutput(
    String cameraId,
    String output,
    String status,
  ) => _cameraControl.setOutput(cameraId, output, status);

  Future<ZynkoResult<void>> identifyCamera(String cameraId) =>
      _cameraControl.identify(cameraId);

  Future<ZynkoResult<void>> uploadLutAsset(
    String cameraId, {
    required String sha256,
    required Uint8List bytes,
  }) => _cameraLut.uploadAsset(cameraId, sha256: sha256, bytes: bytes);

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
  }) => _cameraState.updateHealth(
    cameraId,
    batteryPercent: batteryPercent,
    thermal: thermal,
    networkQuality: networkQuality,
    warning: warning,
    outputStatus: outputStatus,
    tally: tally,
    identify: identify,
    source: source,
    stateChangedAt: stateChangedAt,
    clearBatteryPercent: clearBatteryPercent,
    clearThermal: clearThermal,
    clearNetworkQuality: clearNetworkQuality,
    clearWarning: clearWarning,
    clearOutputStatus: clearOutputStatus,
    clearTally: clearTally,
    clearIdentify: clearIdentify,
  );
}
