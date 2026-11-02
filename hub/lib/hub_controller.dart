import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';

import 'clock_sync.dart';
import 'local_lut_asset_store.dart';

class ProfileCameraTrim {
  const ProfileCameraTrim({this.evOffset = 0, this.wbKelvinOffset = 0});

  final double evOffset;
  final double wbKelvinOffset;

  bool get isZero => evOffset == 0 && wbKelvinOffset == 0;

  factory ProfileCameraTrim.fromJson(Map<String, dynamic> json) {
    final evOffset = (json['ev_offset'] as num?)?.toDouble() ?? 0;
    final wbKelvinOffset = (json['wb_kelvin_offset'] as num?)?.toDouble() ?? 0;
    return ProfileCameraTrim(
      evOffset: evOffset.isFinite ? evOffset.clamp(-3, 3).toDouble() : 0,
      wbKelvinOffset: wbKelvinOffset.isFinite
          ? wbKelvinOffset.clamp(-1500, 1500).toDouble()
          : 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'ev_offset': evOffset,
    'wb_kelvin_offset': wbKelvinOffset,
  };
}

class HubProfile {
  const HubProfile({
    required this.id,
    required this.name,
    required this.fields,
    required this.updatedAt,
    this.lutSha256,
    this.cameraTrims = const {},
  });

  final String id;
  final String name;
  final Map<String, dynamic> fields;
  final DateTime updatedAt;
  final String? lutSha256;
  final Map<String, ProfileCameraTrim> cameraTrims;

  factory HubProfile.fromJson(Map<String, dynamic> json) => HubProfile(
    id:
        json['id']?.toString() ??
        'profile-${DateTime.now().microsecondsSinceEpoch}',
    name: json['name']?.toString() ?? 'Untitled profile',
    fields: Map<String, dynamic>.from(
      (json['fields'] as Map<String, dynamic>? ?? const <String, dynamic>{}),
    ),
    updatedAt:
        DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
        DateTime.now(),
    lutSha256: json['lutSha256']?.toString(),
    cameraTrims: {
      for (final entry
          in (json['cameraTrims'] as Map<String, dynamic>? ??
                  const <String, dynamic>{})
              .entries)
        if (entry.value is Map<String, dynamic>)
          entry.key: ProfileCameraTrim.fromJson(
            entry.value as Map<String, dynamic>,
          ),
    },
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'fields': fields,
    'updatedAt': updatedAt.toIso8601String(),
    if (lutSha256 != null) 'lutSha256': lutSha256,
    if (cameraTrims.isNotEmpty)
      'cameraTrims': {
        for (final entry in cameraTrims.entries)
          entry.key: entry.value.toJson(),
      },
  };
}

class HubSwitcherState {
  const HubSwitcherState({
    required this.previewCameraId,
    required this.programCameraId,
    required this.mode,
    required this.transition,
    required this.durationMs,
    required this.transitionFromCameraId,
    required this.transitionToCameraId,
    required this.transitionProgress,
    required this.fadeBlackAmount,
    required this.fadeToBlackActive,
    required this.programOutputName,
    required this.programOutputFormat,
    required this.programOutputPath,
  });

  final String? previewCameraId;
  final String? programCameraId;
  final String mode;
  final String transition;
  final double durationMs;
  final String? transitionFromCameraId;
  final String? transitionToCameraId;
  final double transitionProgress;
  final double fadeBlackAmount;
  final bool fadeToBlackActive;
  final String programOutputName;
  final String programOutputFormat;
  final String programOutputPath;

  String get previewLabel => previewCameraId ?? 'none';
  String get programLabel => programCameraId ?? 'none';
  String get modeLabel => switch (mode.toLowerCase()) {
    'preview' => 'preview',
    'mix' => 'mix',
    _ => 'direct',
  };
  String get transitionLabel => switch (transition.toLowerCase()) {
    'mix' => 'mix ${durationMs.round()}ms',
    'ftb' => fadeToBlackActive ? 'fade to black' : 'fade in',
    _ => 'cut',
  };

  String get summary =>
      'Preview: $previewLabel • Program: $programLabel • $modeLabel • $transitionLabel • Output: $programOutputName ($programOutputFormat, $programOutputPath)';
}

class HubSwitcherAuditEvent {
  const HubSwitcherAuditEvent({
    required this.at,
    required this.actor,
    required this.action,
    this.inputId,
  });

  final DateTime at;
  final String actor;
  final String action;
  final String? inputId;
}

/// A camera the hub has discovered and/or connected to.
class HubCamera {
  HubCamera({
    required this.cameraId,
    required this.name,
    required this.host,
    required this.port,
    required this.source,
    required this.model,
    required this.platform,
    required this.proto,
    required this.paired,
    this.secure = false,
    this.batteryPercent,
    this.thermal,
    this.networkQuality,
    this.outputStatus,
    this.warning,
    this.profileResult,
    this.tally = 'off',
    this.identify = false,
    this.lastStateChangeAt,
    this.lastStateSource,
    this.capabilitiesJson,
    this.outputJson,
    this.formatJson,
    this.lutSha256,
    this.lutStatus,
    this.fingerprint,
    this.clockSync,
  });

  final String cameraId;
  final String name;
  final String host;
  final int port;
  final String source;
  final String model;
  final String platform;
  final int proto;
  final bool paired;
  final bool secure;
  final String? fingerprint;
  final ClockSyncEstimate? clockSync;
  final int? batteryPercent;
  final String? thermal;
  final String? networkQuality;
  final String? outputStatus;
  final String? warning;
  final String? profileResult;
  final String tally;
  final bool identify;
  final DateTime? lastStateChangeAt;
  final String? lastStateSource;
  String? capabilitiesJson;
  String? outputJson;
  String? formatJson;
  String? lutSha256;
  String? lutStatus;

  String get lastStateChangeLabel {
    if (lastStateChangeAt == null) return 'No state change yet';
    final time = lastStateChangeAt!.toLocal();
    return 'Updated ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }

  String get telemetrySummary {
    final parts = <String>[];
    if (batteryPercent != null) parts.add('Battery $batteryPercent%');
    if (outputStatus != null) parts.add('Output $outputStatus');
    if (networkQuality != null) parts.add('Network $networkQuality');
    if (thermal != null) parts.add('Thermal $thermal');
    if (warning != null) parts.add(warning!);
    if (parts.isEmpty) return 'Waiting for telemetry';
    return parts.join(' • ');
  }

  BigInt? linkHandle;
  String? linkError;
  String? stateJson;
  String? token;
  String? pinnedFingerprint;

  String get endpoint => '$host:$port';

  /// True when this camera's protocol version does not match the hub's, which
  /// the UI surfaces as a named, actionable incompatibility rather than a
  /// silent failure.
  bool isProtocolCompatible(int hubProto) => proto == hubProto;

  HubCamera copyWith({
    BigInt? handle,
    bool clearHandle = false,
    String? error,
    bool clearError = false,
    String? state,
    bool clearState = false,
    String? capabilities,
    bool clearCapabilities = false,
    String? output,
    bool clearOutput = false,
    String? format,
    bool clearFormat = false,
    String? lutHash,
    String? newLutStatus,
    bool? paired,
    bool? secure,
    String? fingerprint,
    String? token,
    bool clearToken = false,
    String? pinnedFingerprint,
    bool clearPinnedFingerprint = false,
    int? batteryPercent,
    bool clearBatteryPercent = false,
    String? thermal,
    bool clearThermal = false,
    String? networkQuality,
    bool clearNetworkQuality = false,
    String? outputStatus,
    bool clearOutputStatus = false,
    String? warning,
    bool clearWarning = false,
    String? profileResult,
    bool clearProfileResult = false,
    String? tally,
    bool clearTally = false,
    bool? identify,
    bool clearIdentify = false,
    DateTime? lastStateChangeAt,
    bool clearLastStateChangeAt = false,
    String? lastStateSource,
    bool clearLastStateSource = false,
    ClockSyncEstimate? clockSync,
    bool clearClockSync = false,
  }) =>
      HubCamera(
          cameraId: cameraId,
          name: name,
          host: host,
          port: port,
          source: source,
          model: model,
          platform: platform,
          proto: proto,
          paired: paired ?? this.paired,
          secure: secure ?? this.secure,
          fingerprint: fingerprint ?? this.fingerprint,
          clockSync: clearClockSync ? null : clockSync ?? this.clockSync,
          batteryPercent: clearBatteryPercent
              ? batteryPercent
              : batteryPercent ?? this.batteryPercent,
          thermal: clearThermal ? thermal : thermal ?? this.thermal,
          networkQuality: clearNetworkQuality
              ? networkQuality
              : networkQuality ?? this.networkQuality,
          outputStatus: clearOutputStatus
              ? outputStatus
              : outputStatus ?? this.outputStatus,
          warning: clearWarning ? warning : warning ?? this.warning,
          profileResult: clearProfileResult
              ? profileResult
              : profileResult ?? this.profileResult,
          tally: clearTally ? tally ?? 'off' : tally ?? this.tally,
          identify: clearIdentify
              ? identify ?? false
              : identify ?? this.identify,
          lastStateChangeAt: clearLastStateChangeAt
              ? null
              : lastStateChangeAt ?? this.lastStateChangeAt,
          lastStateSource: clearLastStateSource
              ? null
              : lastStateSource ?? this.lastStateSource,
        )
        ..linkHandle = clearHandle ? null : handle ?? linkHandle
        ..linkError = clearError ? null : error ?? linkError
        ..stateJson = clearState ? null : state ?? stateJson
        ..capabilitiesJson = clearCapabilities
            ? null
            : capabilities ?? capabilitiesJson
        ..outputJson = clearOutput ? null : output ?? outputJson
        ..formatJson = clearFormat ? null : format ?? formatJson
        ..lutSha256 = lutHash ?? lutSha256
        ..lutStatus = newLutStatus ?? lutStatus
        ..token = clearToken ? null : token ?? this.token
        ..pinnedFingerprint = clearPinnedFingerprint
            ? null
            : pinnedFingerprint ?? this.pinnedFingerprint;
}

/// Wraps the bridge calls so widgets can be driven by an injected controller
/// in tests without touching real mDNS, pairing crypto, or a live socket.
class HubController {
  HubController({
    this.connectOverride,
    this.pairOverride,
    this.protocolVersionOverride,
    this.cameraRequestOverride,
    this.cameraBinaryOverride,
    this.eventStreamOverride,
    this.lutAssetStoreOverride,
    String? hubId,
  }) : hubId = hubId ?? 'hub-${DateTime.now().microsecondsSinceEpoch}',
       _hubIdExplicit = hubId != null;

  /// Overrides the live control-link connect call (used by tests).
  final Future<BigInt> Function(String url, String token)? connectOverride;

  /// Overrides the network PAKE call in tests.
  final Future<PairingResult> Function(String url, String hubId, String pin)?
  pairOverride;

  final Future<String> Function(BigInt handle, String name, String payloadJson)?
  cameraRequestOverride;
  final Stream<HubEvent> Function(BigInt handle)? eventStreamOverride;
  final Future<void> Function(BigInt handle, Uint8List bytes)?
  cameraBinaryOverride;
  final LocalLutAssetStore? lutAssetStoreOverride;

  Future<LocalLutAssetStore> _lutAssetStore() async =>
      lutAssetStoreOverride ?? await LocalLutAssetStore.forApplication();

  Future<void> ensureHubId() {
    if (_hubIdExplicit) return Future<void>.value();
    return _hubIdLoadFuture ??= _loadPersistentHubId();
  }

  Future<void> _loadPersistentHubId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('hub_stable_id');
      if (saved != null && saved.trim().isNotEmpty) {
        hubId = saved.trim();
      } else {
        await prefs.setString('hub_stable_id', hubId);
      }
    } catch (_) {
      // Keep the process-local id if preference storage is unavailable.
    }
  }

  /// Overrides the protocol version read from the Rust core (used by tests).
  final int? protocolVersionOverride;

  String hubId;
  final bool _hubIdExplicit;
  Future<void>? _hubIdLoadFuture;

  final Map<String, HubCamera> _cameras = {};
  final Map<String, bool> _ndiInputs = {};
  final Map<String, String> _ndiTallies = {};
  final Map<String, String> _ndiCameraMappings = {};
  final Map<String, Map<String, dynamic>> _ndiInputDiagnostics = {};
  final Map<String, StreamSubscription<HubEvent>> _eventSubscriptions = {};
  final Map<String, Completer<Map<String, dynamic>>> _binaryUploadWaiters = {};
  final Map<String, Completer<Map<String, dynamic>>> _lutApplyWaiters = {};
  final Map<String, Timer> _identifyTimers = {};
  final Map<String, Timer> _clockSyncTimers = {};
  Timer? _mixTimer;
  Timer? _fadeTimer;
  Timer? _switcherPersistTimer;
  bool _restoringSwitcherState = false;
  StreamSubscription<String>? _controllerCommandSubscription;
  bool _startingControllerServer = false;
  final Set<String> _clockSyncInFlight = {};
  final StreamController<List<HubCamera>> _camerasOut =
      StreamController<List<HubCamera>>.broadcast();
  final StreamController<List<HubProfile>> _profilesOut =
      StreamController<List<HubProfile>>.broadcast();
  final StreamController<Map<String, dynamic>> _switcherStateOut =
      StreamController<Map<String, dynamic>>.broadcast();

  String? previewCameraId;
  String? programCameraId;
  String switcherMode = 'direct';
  String switcherTransition = 'none';
  bool fadeToBlackActive = false;
  DateTime? fadeTransitionStartedAt;
  double _fadeStartAmount = 0;
  double _fadeTargetAmount = 0;
  String? transitionFromCameraId;
  String? transitionToCameraId;
  DateTime? transitionStartedAt;
  String lastActionSource = 'hub';
  DateTime? lastActionAt;
  String _activeSwitcherActionSource = '';
  String _mixActionSource = 'hub';
  String _fadeActionSource = 'hub';
  String? switcherControllerId;
  String? pendingSwitcherControllerId;
  bool controllerSwitchLockout = false;
  bool controllerReadOnlyMode = false;
  bool get switcherActionsBlocked => controllerReadOnlyMode;
  final List<HubSwitcherAuditEvent> _switcherAudit = [];
  List<HubSwitcherAuditEvent> get switcherAuditLog =>
      List<HubSwitcherAuditEvent>.unmodifiable(_switcherAudit);

  bool _canSwitch({String? controllerId}) {
    if (controllerId == null) return !controllerReadOnlyMode;
    return canControllerSwitch(controllerId);
  }

  T runWithSwitcherActionSource<T>(String source, T Function() action) {
    final previous = _activeSwitcherActionSource;
    _activeSwitcherActionSource = source.trim().isEmpty ? 'hub' : source.trim();
    try {
      return action();
    } finally {
      _activeSwitcherActionSource = previous;
    }
  }

  bool canControllerSwitch(String controllerId) =>
      !controllerReadOnlyMode &&
      !controllerSwitchLockout &&
      switcherControllerId == controllerId;
  String programOutputName = 'Zynko Hub Program';
  String programOutputFormat = '1080p30';
  String programOutputPath = 'NDI';
  double transitionDurationMs = 500;
  bool programOutputRequested = false;
  ControllerServerInfo? controllerServerInfo;
  String? controllerServerError;
  double programMasterAudioGain = 1.0;
  bool programMasterAudioMuted = false;
  bool audioFollowsVideo = true;
  String? programAudioInputId;
  final Map<String, double> _ndiAudioGains = {};
  final Map<String, bool> _ndiAudioMutes = {};
  final Map<String, int> _ndiAudioDelays = {};

  double get transitionProgress {
    final startedAt = transitionStartedAt;
    final fadeStartedAt = fadeTransitionStartedAt;
    if (switcherTransition == 'ftb' && fadeStartedAt != null) {
      return (DateTime.now().difference(fadeStartedAt).inMicroseconds /
              (transitionDurationMs * 1000))
          .clamp(0.0, 1.0);
    }
    if (switcherTransition != 'mix' || startedAt == null) return 0;
    return (DateTime.now().difference(startedAt).inMicroseconds /
            (transitionDurationMs * 1000))
        .clamp(0.0, 1.0);
  }

  double get fadeBlackAmount {
    final startedAt = fadeTransitionStartedAt;
    if (switcherTransition != 'ftb' || startedAt == null) {
      return fadeToBlackActive ? 1 : 0;
    }
    final progress =
        (DateTime.now().difference(startedAt).inMicroseconds /
                (transitionDurationMs * 1000))
            .clamp(0.0, 1.0);
    return _fadeStartAmount + (_fadeTargetAmount - _fadeStartAmount) * progress;
  }

  Stream<List<HubCamera>> get cameras => _camerasOut.stream;
  Stream<List<HubProfile>> get profiles => _profilesOut.stream;
  Stream<Map<String, dynamic>> get switcherState => _switcherStateOut.stream;

  List<HubCamera> get cameraList => _cameras.values.toList(growable: false);
  List<String> get switcherInputIds => [..._cameras.keys, ..._ndiInputs.keys];
  List<String> get rememberedNdiSourceNames => List.unmodifiable(
    _ndiInputs.keys.map(ndiSourceNameForInput).whereType<String>(),
  );
  List<HubProfile> get profileList => List<HubProfile>.unmodifiable(_profiles);

  static String ndiInputId(String sourceName) => 'ndi:$sourceName';

  bool isNdiInput(String inputId) => _ndiInputs.containsKey(inputId);

  String? mappedCameraIdForNdiSource(String sourceName) =>
      _ndiCameraMappings[sourceName];

  bool mapNdiInputToCamera(String sourceName, String? cameraId) {
    if (sourceName.trim().isEmpty) return false;
    if (cameraId != null && !_cameras.containsKey(cameraId)) return false;
    if (cameraId == null) {
      _ndiCameraMappings.remove(sourceName);
    } else {
      _ndiCameraMappings[sourceName] = cameraId;
    }
    syncSwitcherTallyState();
    broadcastSwitcherState(source: 'ndi-map');
    return true;
  }

  String? ndiSourceNameForInput(String inputId) =>
      inputId.startsWith('ndi:') ? inputId.substring('ndi:'.length) : null;

  void setNdiInputOnline(String sourceName, bool online) {
    final inputId = ndiInputId(sourceName);
    if (_ndiInputs[inputId] == online) return;
    _ndiInputs[inputId] = online;
    syncSwitcherTallyState();
    broadcastSwitcherState(source: 'ndi');
  }

  void setNdiInputDiagnostics(String sourceName, NdiReceiveStatus status) {
    final inputId = ndiInputId(sourceName);
    final diagnostics = <String, dynamic>{
      'videoConnected': status.connected,
      'width': status.width,
      'height': status.height,
      'frameRateN': status.frameRateN,
      'frameRateD': status.frameRateD,
      'framesReceived': status.framesReceived.toString(),
      'audioConnected': status.audioConnected,
      'audioSampleRate': status.audioSampleRate,
      'audioChannels': status.audioChannels,
      'audioFramesReceived': status.audioFramesReceived.toString(),
      if (status.lastError != null) 'lastError': status.lastError,
    };
    final previous = _ndiInputDiagnostics[inputId];
    if (previous != null && jsonEncode(previous) == jsonEncode(diagnostics)) {
      return;
    }
    _ndiInputDiagnostics[inputId] = diagnostics;
    if (controllerServerInfo != null) {
      try {
        unawaited(
          publishSwitcherState(
            stateJson: jsonEncode(
              switcherStatePayload(source: 'ndi-diagnostics'),
            ),
          ).catchError((_) {}),
        );
      } catch (_) {
        // Diagnostics must not interrupt local NDI reception.
      }
    }
  }

  void removeNdiInput(String sourceName) {
    final inputId = ndiInputId(sourceName);
    if (_ndiInputs.remove(inputId) == null) return;
    _ndiTallies.remove(inputId);
    _ndiInputDiagnostics.remove(inputId);
    if (programCameraId == inputId) programCameraId = null;
    if (previewCameraId == inputId) previewCameraId = null;
    if (transitionFromCameraId == inputId || transitionToCameraId == inputId) {
      _cancelPendingMix();
    }
    if (programCameraId == null && previewCameraId == null) {
      _cancelFadeToBlack(fadeInImmediately: true);
      switcherMode = 'direct';
    }
    syncSwitcherTallyState();
    _emit();
    broadcastSwitcherState(source: 'ndi');
  }

  static const String _profilesKey = 'hub_saved_profiles';
  static const String _switcherStateKey = 'hub_switcher_state_v1';
  final List<HubProfile> _profiles = <HubProfile>[];

  int get protocolVersion => protocolVersionOverride ?? hubProtocolVersion();

  void dispose() {
    _scanSubscription?.cancel();
    _controllerCommandSubscription?.cancel();
    if (controllerServerInfo != null) unawaited(stopControllerServer());
    for (final subscription in _eventSubscriptions.values) {
      unawaited(subscription.cancel());
    }
    _eventSubscriptions.clear();
    for (final waiter in _binaryUploadWaiters.values) {
      if (!waiter.isCompleted) {
        waiter.completeError(StateError('Hub controller was disposed'));
      }
    }
    _binaryUploadWaiters.clear();
    for (final waiter in _lutApplyWaiters.values) {
      if (!waiter.isCompleted) {
        waiter.completeError(StateError('Hub controller was disposed'));
      }
    }
    _lutApplyWaiters.clear();
    for (final timer in _identifyTimers.values) {
      timer.cancel();
    }
    _identifyTimers.clear();
    for (final timer in _clockSyncTimers.values) {
      timer.cancel();
    }
    _mixTimer?.cancel();
    _mixTimer = null;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _switcherPersistTimer?.cancel();
    _switcherPersistTimer = null;
    unawaited(_persistSwitcherState());
    _clockSyncTimers.clear();
    _clockSyncInFlight.clear();
    _camerasOut.close();
    _profilesOut.close();
    _switcherStateOut.close();
  }

  StreamSubscription<void>? _scanSubscription;
  bool _scanning = false;

  bool get isScanning => _scanning;

  /// Poll the mDNS browser until cameras appear. This mirrors the manual-IP
  /// and QR fallbacks: a discovery denial (Err) is surfaced so the UI can
  /// offer the manual path instead of hanging.
  Future<void> startDiscovery({int pollTimeoutMs = 1500}) async {
    if (_scanning) return;
    _scanning = true;
    _emit();
    _scanSubscription =
        Stream.periodic(const Duration(milliseconds: 100), (_) {}).listen((
          _,
        ) async {
          if (!_scanning) return;
          try {
            final found = await browseNextCamera(
              timeoutMs: BigInt.from(pollTimeoutMs),
            );
            if (found != null) {
              _upsertDiscovered(found);
            }
          } catch (e) {
            // Discovery denial / filtered LAN: stop scanning and let the UI fall
            // back to manual IP entry.
            lastDiscoveryError = e.toString();
            await stopDiscovery();
          }
        });
  }

  String? lastDiscoveryError;

  Future<void> stopDiscovery() async {
    _scanning = false;
    await _scanSubscription?.cancel();
    _scanSubscription = null;
    _emit();
  }

  void _upsertDiscovered(DiscoveredCamera found) {
    final existing = _cameras[found.cameraId];
    final camera =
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
    _cameras[found.cameraId] = camera;
    _emit();
  }

  /// Add a camera by explicit host/port (the manual-IP fallback).
  ///
  /// Kept pure Dart so the fallback still works when discovery (and the native
  /// browser) is unavailable.
  void addManual(
    String cameraId,
    String host,
    int port, {
    String name = 'Manual camera',
    bool secure = false,
    String? fingerprint,
  }) {
    _cameras[cameraId] = HubCamera(
      cameraId: cameraId,
      name: name,
      host: host,
      port: port,
      source: 'manual',
      model: 'unknown',
      platform: 'unknown',
      proto: protocolVersion,
      paired: false,
      secure: secure,
      fingerprint: fingerprint,
    )..pinnedFingerprint = fingerprint;
    _emit();
    _scheduleSwitcherStatePersist();
  }

  /// Open a control link to a discovered or manually added camera.
  Future<void> connect(String cameraId, {String token = 'dev-token'}) async {
    final camera = _cameras[cameraId];
    if (camera == null) return;
    final url =
        '${camera.secure ? 'wss' : 'ws'}://${camera.host}:${camera.port}/v1';
    final actualToken = camera.token ?? token;
    try {
      final handle = connectOverride != null
          ? await connectOverride!(url, actualToken)
          : await connectCamera(
              url: url,
              token: actualToken,
              pinnedFingerprint: camera.pinnedFingerprint,
            );
      await _activateCameraLink(cameraId, handle);
    } catch (e) {
      _cameras[cameraId] = camera.copyWith(error: e.toString());
      _emit();
    }
  }

  /// Pair with a camera using its displayed six-digit PIN, then immediately
  /// establish the authenticated control link using the issued token.
  Future<void> pair(String cameraId, String pin) async {
    await ensureHubId();
    final camera = _cameras[cameraId];
    if (camera == null) return;
    if (!camera.isProtocolCompatible(protocolVersion)) {
      _cameras[cameraId] = camera.copyWith(
        error:
            'Protocol mismatch: hub v$protocolVersion cannot pair with camera v${camera.proto}. Update the camera or hub.',
      );
      _emit();
      return;
    }

    final url =
        '${camera.secure ? 'wss' : 'ws'}://${camera.host}:${camera.port}/v1';
    try {
      final result = pairOverride != null
          ? await pairOverride!(url, hubId, pin)
          : await pairCamera(
              url: url,
              hubId: hubId,
              pin: pin,
              pinnedFingerprint: camera.fingerprint,
            );
      final handle = connectOverride != null
          ? await connectOverride!(url, result.token)
          : await connectCamera(
              url: url,
              token: result.token,
              pinnedFingerprint: result.fingerprint,
            );
      _cameras[cameraId] = camera.copyWith(
        paired: true,
        token: result.token,
        pinnedFingerprint: result.fingerprint,
        clearError: true,
      );
      await _activateCameraLink(cameraId, handle);
    } catch (error) {
      _cameras[cameraId] = camera.copyWith(error: error.toString());
    }
    _emit();
  }

  Future<void> _activateCameraLink(String cameraId, BigInt handle) async {
    final camera = _cameras[cameraId];
    if (camera == null) return;
    _eventSubscriptions.remove(cameraId)?.cancel();
    _cameras[cameraId] = camera.copyWith(handle: handle, clearError: true);
    _emit();
    final eventStream =
        eventStreamOverride?.call(handle) ??
        (connectOverride == null
            ? subscribeCameraEvents(handle: handle)
            : null);
    if (eventStream != null) {
      _eventSubscriptions[cameraId] = eventStream.listen(
        (event) => _handleCameraEvent(cameraId, event),
        onError: (Object error) {
          final current = _cameras[cameraId];
          if (current == null) return;
          _cameras[cameraId] = current.copyWith(error: error.toString());
          _emit();
        },
      );
    }
    if (eventStream == null && connectOverride != null) return;
    await Future.wait([
      requestState(cameraId),
      requestCapabilities(cameraId),
      requestHealth(cameraId),
      requestOutput(cameraId),
      requestFormat(cameraId),
    ]);
    if (connectOverride == null && cameraRequestOverride == null) {
      _startCameraClockSync(cameraId);
    }
  }

  void _startCameraClockSync(String cameraId) {
    _clockSyncTimers.remove(cameraId)?.cancel();
    unawaited(synchronizeCameraClock(cameraId));
    _clockSyncTimers[cameraId] = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(synchronizeCameraClock(cameraId)),
    );
  }

  /// Runs ten four-timestamp exchanges and retains the sample with the lowest RTT.
  Future<ClockSyncEstimate?> synchronizeCameraClock(
    String cameraId, {
    int sampleCount = 10,
  }) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null || !_clockSyncInFlight.add(cameraId)) {
      return camera?.clockSync;
    }
    final samples = <ClockSyncSample>[];
    try {
      for (var index = 0; index < sampleCount.clamp(1, 10); index++) {
        final hubSendMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        try {
          final raw = await _request(
            handle,
            'time.sync',
            jsonEncode({'client_send_ms': hubSendMs}),
          );
          final hubReceiveMs = DateTime.now().toUtc().millisecondsSinceEpoch;
          final payload = _responsePayload(raw);
          final echoedSendMs = (payload['client_send_ms'] as num?)?.toInt();
          final cameraReceiveMs = (payload['server_receive_ms'] as num?)
              ?.toInt();
          final cameraSendMs = (payload['server_send_ms'] as num?)?.toInt();
          if (echoedSendMs != hubSendMs ||
              cameraReceiveMs == null ||
              cameraSendMs == null) {
            continue;
          }
          samples.add(
            ClockSyncSample.fromFourTimestamps(
              hubSendMs: hubSendMs,
              cameraReceiveMs: cameraReceiveMs,
              cameraSendMs: cameraSendMs,
              hubReceiveMs: hubReceiveMs,
            ),
          );
        } catch (_) {
          // Preserve any prior estimate if one exchange is lost or rejected.
        }
      }
      if (samples.isEmpty) return _cameras[cameraId]?.clockSync;
      final estimate = ClockSyncEstimate.bestOf(samples);
      try {
        await _request(
          handle,
          'clock.offset.set',
          jsonEncode({
            'offset_ms': estimate.cameraMinusHubOffsetMs,
            'round_trip_ms': estimate.roundTripMs,
            'measured_at': estimate.measuredAt.toUtc().toIso8601String(),
          }),
        );
      } catch (_) {
        // An older camera build can keep streaming with its synthesized clock.
      }
      final current = _cameras[cameraId];
      if (current != null) {
        _cameras[cameraId] = current.copyWith(clockSync: estimate);
        _emit();
      }
      return estimate;
    } finally {
      _clockSyncInFlight.remove(cameraId);
    }
  }

  ClockSyncEstimate? clockSyncFor(String cameraId) =>
      _cameras[cameraId]?.clockSync;

  Future<String> _request(BigInt handle, String name, String payloadJson) =>
      cameraRequestOverride != null
      ? cameraRequestOverride!(handle, name, payloadJson)
      : cameraRequest(handle: handle, name: name, payloadJson: payloadJson);

  static Map<String, dynamic> _responsePayload(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Camera response must be a JSON object');
    }
    final envelope = Map<String, dynamic>.from(decoded);
    if (envelope['ok'] == false) {
      final error = envelope['error'];
      final detail = error is Map
          ? (error['detail'] ?? error['code'] ?? 'request rejected')
          : 'request rejected';
      throw StateError(detail.toString());
    }
    final payload = envelope.containsKey('payload')
        ? envelope['payload']
        : envelope;
    if (payload is Map) return Map<String, dynamic>.from(payload);
    if (payload is String) {
      final nested = jsonDecode(payload);
      if (nested is Map) return Map<String, dynamic>.from(nested);
    }
    return const <String, dynamic>{};
  }

  void _handleCameraEvent(String cameraId, HubEvent event) {
    if (event is HubEvent_Disconnected) {
      final camera = _cameras[cameraId];
      if (camera == null) return;
      _cameras[cameraId] = camera.copyWith(error: event.reason);
      _emit();
      return;
    }
    if (event is HubEvent_StateSync) {
      try {
        final state = _responsePayload(event.stateJson);
        setCameraState(cameraId, state);
      } catch (error) {
        final camera = _cameras[cameraId];
        if (camera != null) {
          _cameras[cameraId] = camera.copyWith(error: error.toString());
          _emit();
        }
      }
      return;
    }
    if (event is! HubEvent_Message) return;
    try {
      final envelope = jsonDecode(event.json);
      if (envelope is! Map) return;
      final name = envelope['name']?.toString();
      final payload = envelope['payload'];
      if (name == 'bin') {
        final waiter = _binaryUploadWaiters.remove(cameraId);
        if (waiter != null && !waiter.isCompleted) {
          if (envelope['ok'] == true && payload is Map) {
            waiter.complete(Map<String, dynamic>.from(payload));
          } else {
            final error = envelope['error'];
            waiter.completeError(
              StateError(
                error is Map
                    ? (error['code'] ?? 'binary transfer rejected').toString()
                    : 'binary transfer rejected',
              ),
            );
          }
        }
        return;
      }
      if (payload is! Map) return;
      final data = Map<String, dynamic>.from(payload);
      switch (name) {
        case 'state.changed':
          final changed = data['changed'];
          if (changed is Map) {
            final current = _cameras[cameraId];
            if (current == null) return;
            final state = current.stateJson == null
                ? <String, dynamic>{}
                : Map<String, dynamic>.from(
                    jsonDecode(current.stateJson!) as Map,
                  );
            setCameraState(cameraId, {
              ...state,
              ...Map<String, dynamic>.from(changed),
            }, source: data['writer']?.toString() ?? 'camera');
          }
        case 'health.changed':
          _applyCameraHealthPayload(cameraId, data);
        case 'output.changed':
          final statuses = data.values.map((value) => value.toString()).toSet();
          final status = statuses.contains('error')
              ? 'error'
              : statuses.any((value) => value == 'on' || value == 'starting')
              ? 'live'
              : 'idle';
          updateHealth(cameraId, outputStatus: status, source: 'camera');
          final camera = _cameras[cameraId];
          if (camera != null) {
            _cameras[cameraId] = camera.copyWith(output: jsonEncode(data));
            _emit();
          }
        case 'format.changed':
          final camera = _cameras[cameraId];
          if (camera != null) {
            _cameras[cameraId] = camera.copyWith(format: jsonEncode(data));
            _emit();
          }
        case 'lut.changed':
        case 'lut.error':
          final status = name == 'lut.error'
              ? 'error'
              : data['status']?.toString() ?? 'applied';
          final camera = _cameras[cameraId];
          if (camera != null) {
            _cameras[cameraId] = camera.copyWith(
              lutHash: data['sha256']?.toString(),
              newLutStatus: status,
              warning: status == 'error'
                  ? 'LUT apply failed: ${data['detail'] ?? 'camera rejected LUT'}'
                  : camera.warning,
            );
            _emit();
          }
          final waiter = _lutApplyWaiters.remove(cameraId);
          if (waiter != null && !waiter.isCompleted) waiter.complete(data);
      }
    } catch (_) {
      // Ignore malformed or unrelated server messages; link state remains live.
    }
  }

  Future<void> disconnect(String cameraId) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return;
    await _eventSubscriptions.remove(cameraId)?.cancel();
    _clockSyncTimers.remove(cameraId)?.cancel();
    try {
      try {
        await disconnectCamera(handle: handle);
      } catch (_) {
        // The remote token is already revoked; the local link may have closed.
      }
    } catch (_) {
      // Link may already be gone; treat as disconnected either way.
    }
    _cameras[cameraId] = camera.copyWith(clearHandle: true);
    _emit();
  }

  Future<void> unpair(String cameraId) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return;
    _clockSyncTimers.remove(cameraId)?.cancel();
    try {
      await _request(handle, 'camera.unpair', '{}');
      await _eventSubscriptions.remove(cameraId)?.cancel();
      await disconnectCamera(handle: handle);
      _cameras[cameraId] = camera.copyWith(
        paired: false,
        clearHandle: true,
        clearToken: true,
        clearPinnedFingerprint: true,
        clearError: true,
      );
    } catch (e) {
      _cameras[cameraId] = camera.copyWith(error: e.toString());
    }
    _emit();
  }

  Future<String?> requestState(String cameraId) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return null;
    try {
      final reply = _responsePayload(await _request(handle, 'state.get', '{}'));
      final stateJson = jsonEncode(reply);
      _cameras[cameraId] = camera.copyWith(
        state: stateJson,
        lastStateChangeAt: DateTime.now(),
        lastStateSource: 'camera',
        clearError: true,
      );
      _emit();
      return stateJson;
    } catch (e) {
      _cameras[cameraId] = camera.copyWith(error: e.toString());
      _emit();
      return null;
    }
  }

  Future<Map<String, dynamic>?> requestCapabilities(String cameraId) async {
    final handle = _cameras[cameraId]?.linkHandle;
    if (handle == null) return null;
    try {
      final capabilities = _responsePayload(
        await _request(handle, 'caps.get', '{}'),
      );
      final camera = _cameras[cameraId];
      if (camera == null) return null;
      _cameras[cameraId] = camera.copyWith(
        capabilities: jsonEncode(capabilities),
        clearError: true,
      );
      _emit();
      return capabilities;
    } catch (error) {
      _recordCameraError(cameraId, error);
      return null;
    }
  }

  Future<void> requestHealth(String cameraId) async {
    final handle = _cameras[cameraId]?.linkHandle;
    if (handle == null) return;
    try {
      final health = _responsePayload(
        await _request(handle, 'health.get', '{}'),
      );
      _applyCameraHealthPayload(cameraId, health);
    } catch (error) {
      _recordCameraError(cameraId, error);
    }
  }

  void _applyCameraHealthPayload(String cameraId, Map<String, dynamic> health) {
    final battery = health['battery'];
    final batteryPercent = battery is Map && battery['percent'] is num
        ? (battery['percent'] as num).round()
        : null;
    final thermal = switch (health['thermal']?.toString()) {
      'serious' => 'high',
      'critical' => 'critical',
      'fair' => 'warm',
      'nominal' => 'normal',
      _ => null,
    };
    final nativeWarnings = health['warnings'] is List
        ? (health['warnings'] as List)
              .map((warning) => warning.toString())
              .where((warning) => warning.isNotEmpty)
              .toList()
        : const <String>[];
    final warning = nativeWarnings.isNotEmpty
        ? nativeWarnings.first
        : thermal == 'critical' || thermal == 'high'
        ? 'Thermal ${thermal == 'critical' ? 'critical' : 'warning'}'
        : batteryPercent != null && batteryPercent <= 10
        ? 'Battery critical'
        : batteryPercent != null && batteryPercent <= 20
        ? 'Battery low'
        : health['network'] is Map &&
              (health['network'] as Map)['quality'] == 'poor'
        ? 'Network unstable'
        : null;
    updateHealth(
      cameraId,
      batteryPercent: batteryPercent,
      clearBatteryPercent:
          battery is Map &&
          battery.containsKey('percent') &&
          batteryPercent == null,
      thermal: thermal,
      clearThermal: health.containsKey('thermal'),
      warning: warning,
      clearWarning: warning == null,
      networkQuality: health['network'] is Map
          ? (health['network'] as Map)['quality']?.toString()
          : null,
      clearNetworkQuality: health['network'] is Map,
      source: 'camera',
    );
  }

  Future<void> requestOutput(String cameraId) async {
    final handle = _cameras[cameraId]?.linkHandle;
    if (handle == null) return;
    try {
      final output = _responsePayload(
        await _request(handle, 'output.get', '{}'),
      );
      final statuses = output.values.map((value) => value.toString()).toSet();
      updateHealth(
        cameraId,
        outputStatus: statuses.contains('error')
            ? 'error'
            : statuses.any((value) => value == 'on' || value == 'starting')
            ? 'live'
            : 'idle',
        source: 'camera',
      );
      final camera = _cameras[cameraId];
      if (camera != null) {
        _cameras[cameraId] = camera.copyWith(output: jsonEncode(output));
        _emit();
      }
    } catch (error) {
      _recordCameraError(cameraId, error);
    }
  }

  Future<Map<String, dynamic>?> requestFormat(String cameraId) async {
    final handle = _cameras[cameraId]?.linkHandle;
    if (handle == null) return null;
    try {
      final format = _responsePayload(
        await _request(handle, 'format.get', '{}'),
      );
      final camera = _cameras[cameraId];
      if (camera != null) {
        _cameras[cameraId] = camera.copyWith(format: jsonEncode(format));
        _emit();
      }
      return format;
    } catch (error) {
      _recordCameraError(cameraId, error);
      return null;
    }
  }

  Future<bool> applyCameraFormat(
    String cameraId, {
    required int width,
    required int height,
    required int fps,
    bool force = false,
  }) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return false;
    if (isProgramCamera(cameraId) && !force) return false;
    try {
      final response = _responsePayload(
        await _request(
          handle,
          'format.set',
          jsonEncode({'w': width, 'h': height, 'fps': fps, 'force': force}),
        ),
      );
      if (response['accepted'] == true) return true;
      if (response['accepted'] == true) return true;
      if (response.isNotEmpty) {
        _cameras[cameraId] = camera.copyWith(format: jsonEncode(response));
        _emit();
        return true;
      }
      return false;
    } catch (error) {
      _recordCameraError(cameraId, error);
      return false;
    }
  }

  void _recordCameraError(String cameraId, Object error) {
    final camera = _cameras[cameraId];
    if (camera == null) return;
    _cameras[cameraId] = camera.copyWith(error: error.toString());
    _emit();
  }

  Future<void> loadSwitcherState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_switcherStateKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final state = Map<String, dynamic>.from(decoded);
      _restoringSwitcherState = true;
      previewCameraId = state['previewCameraId']?.toString();
      programCameraId = state['programCameraId']?.toString();
      switcherMode = switch (state['mode']?.toString()) {
        'preview' => 'preview',
        'mix' => 'mix',
        _ => 'direct',
      };
      transitionDurationMs = ((state['transitionDurationMs'] as num?) ?? 500)
          .toDouble()
          .clamp(200.0, 2000.0);
      programOutputName =
          state['programOutputName']?.toString() ?? programOutputName;
      programOutputFormat =
          state['programOutputFormat']?.toString() ?? programOutputFormat;
      programOutputPath =
          state['programOutputPath']?.toString() ?? programOutputPath;
      programMasterAudioGain = ((state['programMasterAudioGain'] as num?) ?? 1)
          .toDouble()
          .clamp(0.0, 2.0);
      programMasterAudioMuted = state['programMasterAudioMuted'] == true;
      audioFollowsVideo = state['audioFollowsVideo'] != false;
      programAudioInputId = state['programAudioInputId']?.toString();
      fadeToBlackActive = state['fadeToBlackActive'] == true;
      programOutputRequested = state['programOutputRequested'] == true;
      controllerSwitchLockout = state['controllerSwitchLockout'] == true;
      controllerReadOnlyMode = state['controllerReadOnlyMode'] == true;
      switcherControllerId = null;
      pendingSwitcherControllerId = null;
      _fadeStartAmount = fadeToBlackActive ? 1 : 0;
      _fadeTargetAmount = _fadeStartAmount;
      switcherTransition = 'none';
      transitionFromCameraId = null;
      transitionToCameraId = null;
      transitionStartedAt = null;
      fadeTransitionStartedAt = null;
      final savedManualEndpoints = state['manualEndpoints'];
      if (savedManualEndpoints is List) {
        for (final value in savedManualEndpoints) {
          if (value is! Map) continue;
          final endpoint = Map<String, dynamic>.from(value);
          final id = endpoint['cameraId']?.toString();
          final host = endpoint['host']?.toString();
          final port = (endpoint['port'] as num?)?.toInt();
          if (id == null ||
              host == null ||
              port == null ||
              _cameras.containsKey(id)) {
            continue;
          }
          addManual(
            id,
            host,
            port,
            name: endpoint['name']?.toString() ?? 'Manual camera',
            secure: endpoint['secure'] == true,
            fingerprint: endpoint['fingerprint']?.toString(),
          );
        }
      }
      final savedNdiSources = state['ndiSourceNames'];
      if (savedNdiSources is List) {
        for (final source in savedNdiSources.whereType<String>()) {
          _ndiInputs.putIfAbsent(ndiInputId(source), () => false);
        }
      }
      final savedNdiMappings = state['ndiCameraMappings'];
      if (savedNdiMappings is Map) {
        for (final entry in savedNdiMappings.entries) {
          if (entry.key is String && entry.value is String) {
            _ndiCameraMappings[entry.key as String] = entry.value as String;
          }
        }
      }
      final savedAudioControls = state['ndiAudioControls'];
      if (savedAudioControls is Map) {
        for (final entry in savedAudioControls.entries) {
          if (entry.key is! String || entry.value is! Map) continue;
          final sourceName = entry.key as String;
          final control = Map<String, dynamic>.from(entry.value as Map);
          _ndiAudioGains[sourceName] = ((control['gain'] as num?) ?? 1)
              .toDouble()
              .clamp(0.0, 2.0);
          _ndiAudioMutes[sourceName] = control['muted'] == true;
          _ndiAudioDelays[sourceName] = ((control['delayMs'] as num?) ?? 0)
              .toInt()
              .clamp(-500, 500);
        }
      }
      syncSwitcherTallyState();
      _emit();
      broadcastSwitcherState(source: 'restore');
    } catch (_) {
      // Invalid or unavailable preferences leave the safe default switcher state.
    } finally {
      _restoringSwitcherState = false;
    }
  }

  Future<void> _persistSwitcherState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _switcherStateKey,
        jsonEncode({
          'previewCameraId': previewCameraId,
          'programCameraId': programCameraId,
          'mode': switcherMode,
          'transitionDurationMs': transitionDurationMs,
          'programOutputName': programOutputName,
          'programOutputFormat': programOutputFormat,
          'programOutputPath': programOutputPath,
          'programMasterAudioGain': programMasterAudioGain,
          'programMasterAudioMuted': programMasterAudioMuted,
          'audioFollowsVideo': audioFollowsVideo,
          'programAudioInputId': programAudioInputId,
          'ndiAudioControls': {
            for (final sourceName in {
              ..._ndiAudioGains.keys,
              ..._ndiAudioMutes.keys,
              ..._ndiAudioDelays.keys,
            })
              sourceName: {
                'gain': _ndiAudioGains[sourceName] ?? 1.0,
                'muted': _ndiAudioMutes[sourceName] ?? false,
                'delayMs': _ndiAudioDelays[sourceName] ?? 0,
              },
          },
          'fadeToBlackActive': fadeToBlackActive,
          'programOutputRequested': programOutputRequested,
          'controllerSwitchLockout': controllerSwitchLockout,
          'controllerReadOnlyMode': controllerReadOnlyMode,
          'ndiSourceNames': rememberedNdiSourceNames,
          'ndiCameraMappings': _ndiCameraMappings,
          'manualEndpoints': [
            for (final camera in _cameras.values)
              if (camera.source == 'manual')
                {
                  'cameraId': camera.cameraId,
                  'name': camera.name,
                  'host': camera.host,
                  'port': camera.port,
                  'secure': camera.secure,
                  if (camera.fingerprint != null)
                    'fingerprint': camera.fingerprint,
                },
          ],
        }),
      );
    } catch (_) {
      // Persistence is best-effort; production video/control remain available.
    }
  }

  void _scheduleSwitcherStatePersist() {
    if (_restoringSwitcherState) return;
    _switcherPersistTimer?.cancel();
    _switcherPersistTimer = Timer(const Duration(milliseconds: 200), () {
      _switcherPersistTimer = null;
      unawaited(_persistSwitcherState());
    });
  }

  void setProgramOutputRequested(bool requested) {
    if (programOutputRequested == requested) return;
    programOutputRequested = requested;
    broadcastSwitcherState(source: 'hub');
  }

  double ndiInputAudioGain(String sourceName) =>
      _ndiAudioGains[sourceName] ?? 1.0;

  bool ndiInputAudioMuted(String sourceName) =>
      _ndiAudioMutes[sourceName] ?? false;

  int ndiInputAudioDelayMs(String sourceName) =>
      _ndiAudioDelays[sourceName] ?? 0;

  void setNdiInputAudioControl(
    String sourceName, {
    double? gain,
    bool? muted,
    int? delayMs,
  }) {
    if (gain != null) _ndiAudioGains[sourceName] = gain.clamp(0.0, 2.0);
    if (muted != null) _ndiAudioMutes[sourceName] = muted;
    if (delayMs != null) _ndiAudioDelays[sourceName] = delayMs.clamp(-500, 500);
    broadcastSwitcherState(source: 'audio');
  }

  void setProgramMasterAudio({double? gain, bool? muted}) {
    if (gain != null) programMasterAudioGain = gain.clamp(0.0, 2.0);
    if (muted != null) programMasterAudioMuted = muted;
    broadcastSwitcherState(source: 'audio');
  }

  bool setProgramAudioSource({required bool followsVideo, String? inputId}) {
    if (switcherActionsBlocked) return false;
    if (!followsVideo && (inputId == null || !isSourceOnline(inputId))) {
      return false;
    }
    audioFollowsVideo = followsVideo;
    programAudioInputId = followsVideo ? null : inputId;
    broadcastSwitcherState(source: 'audio');
    return true;
  }

  Future<void> loadProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_profilesKey) ?? const <String>[];
    _profiles
      ..clear()
      ..addAll(
        raw
            .map((entry) => jsonDecode(entry))
            .whereType<Map<String, dynamic>>()
            .map(HubProfile.fromJson),
      );
    _emitProfiles();
  }

  Future<void> saveProfile(
    String name, {
    required Map<String, dynamic> fields,
    String? id,
    String? lutSha256,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Profile name cannot be empty');
    }
    final normalized = <String, dynamic>{
      for (final entry in fields.entries) entry.key: entry.value,
    };
    final previousIndex = id == null
        ? -1
        : _profiles.indexWhere((profile) => profile.id == id);
    final profile = HubProfile(
      id: id ?? 'profile-${DateTime.now().microsecondsSinceEpoch}',
      name: trimmed,
      fields: normalized,
      updatedAt: DateTime.now(),
      lutSha256: lutSha256,
      cameraTrims: previousIndex < 0
          ? const {}
          : _profiles[previousIndex].cameraTrims,
    );
    final existingIndex = _profiles.indexWhere((item) => item.id == profile.id);
    if (existingIndex >= 0) {
      _profiles[existingIndex] = profile;
    } else {
      _profiles.add(profile);
    }
    await _persistProfiles();
    _emitProfiles();
  }

  Future<void> setProfileCameraTrims(
    String profileId,
    Map<String, ProfileCameraTrim> cameraTrims,
  ) async {
    final index = _profiles.indexWhere((profile) => profile.id == profileId);
    if (index == -1) return;
    for (final trim in cameraTrims.values) {
      if (!trim.evOffset.isFinite ||
          trim.evOffset.abs() > 3 ||
          !trim.wbKelvinOffset.isFinite ||
          trim.wbKelvinOffset.abs() > 1500) {
        throw const FormatException('Profile camera trim is outside its range');
      }
    }
    final profile = _profiles[index];
    final savedTrims = <String, ProfileCameraTrim>{
      for (final entry in cameraTrims.entries)
        if (!entry.value.isZero) entry.key: entry.value,
    };
    _profiles[index] = HubProfile(
      id: profile.id,
      name: profile.name,
      fields: profile.fields,
      updatedAt: DateTime.now(),
      lutSha256: profile.lutSha256,
      cameraTrims: savedTrims,
    );
    await _persistProfiles();
    _emitProfiles();
  }

  Future<void> deleteProfile(String id) async {
    final index = _profiles.indexWhere((profile) => profile.id == id);
    if (index == -1) return;
    _profiles.removeAt(index);
    await _persistProfiles();
    _emitProfiles();
  }

  Future<bool> uploadLutAsset(
    String cameraId, {
    required String sha256,
    required Uint8List bytes,
  }) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return false;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      throw const FormatException(
        'LUT SHA-256 must be 64 lowercase hex characters',
      );
    }
    if (_eventSubscriptions[cameraId] == null) {
      _recordCameraError(
        cameraId,
        StateError('Camera event stream is not connected'),
      );
      return false;
    }
    if (_binaryUploadWaiters.containsKey(cameraId)) {
      _recordCameraError(
        cameraId,
        StateError('Another LUT upload is in progress'),
      );
      return false;
    }
    final waiter = Completer<Map<String, dynamic>>();
    _binaryUploadWaiters[cameraId] = waiter;
    try {
      final response = _responsePayload(
        await _request(
          handle,
          'lut.upload.begin',
          jsonEncode({'sha256': sha256, 'size_bytes': bytes.length}),
        ),
      );
      if (response['accepted'] != true) {
        throw StateError('Camera did not accept the LUT upload request');
      }
      if (cameraBinaryOverride != null) {
        await cameraBinaryOverride!(handle, bytes);
      } else {
        await sendCameraBinary(handle: handle, data: bytes);
      }
      final result = await waiter.future.timeout(const Duration(seconds: 20));
      if (result['sha256'] != sha256) {
        throw StateError('Camera acknowledged a different LUT SHA-256');
      }
      _binaryUploadWaiters.remove(cameraId);
      return true;
    } catch (error) {
      _binaryUploadWaiters.remove(cameraId);
      _recordCameraError(cameraId, error);
      return false;
    }
  }

  void setCameraState(
    String cameraId,
    Map<String, dynamic> state, {
    String source = 'camera',
  }) {
    final camera = _cameras[cameraId];
    if (camera == null) return;
    final now = DateTime.now();
    _cameras[cameraId] = camera.copyWith(
      state: jsonEncode(state),
      lastStateChangeAt: now,
      lastStateSource: source,
      clearError: true,
    );
    _emit();
  }

  Future<bool> applyCameraSettings(
    String cameraId,
    Map<String, dynamic> patch,
  ) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null || patch.isEmpty) return false;
    try {
      final reply = _responsePayload(
        await _request(handle, 'camera.set', jsonEncode(patch)),
      );
      if (reply['accepted'] == true) {
        return true;
      }
      final current = camera.stateJson == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(
              jsonDecode(camera.stateJson!) as Map<String, dynamic>,
            );
      final changed = reply['changed'] is Map
          ? Map<String, dynamic>.from(reply['changed'] as Map)
          : reply;
      if (changed.isNotEmpty) {
        _cameras[cameraId] = camera.copyWith(
          state: jsonEncode({...current, ...changed}),
          lastStateChangeAt: DateTime.now(),
          lastStateSource: 'hub',
          clearError: true,
        );
        _emit();
      } else {
        await requestState(cameraId);
      }
      return true;
    } catch (e) {
      _cameras[cameraId] = camera.copyWith(error: e.toString());
      _emit();
      return false;
    }
  }

  Future<bool> setCameraLock(String cameraId, String lock, bool on) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return false;
    try {
      final response = _responsePayload(
        await _request(
          handle,
          'camera.lock',
          jsonEncode({'lock': lock, 'on': on}),
        ),
      );
      if (response['accepted'] == true) return true;
      final current = camera.stateJson == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(camera.stateJson!) as Map);
      final changed = response['changed'] is Map
          ? Map<String, dynamic>.from(response['changed'] as Map)
          : response;
      if (changed.isNotEmpty) {
        _cameras[cameraId] = camera.copyWith(
          state: jsonEncode({...current, ...changed}),
          lastStateChangeAt: DateTime.now(),
          lastStateSource: 'hub',
          clearError: true,
        );
        _emit();
      } else {
        await requestState(cameraId);
      }
      return true;
    } catch (error) {
      _recordCameraError(cameraId, error);
      return false;
    }
  }

  Future<bool> setCameraOutput(
    String cameraId,
    String output,
    String status,
  ) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return false;
    if (!{'ndi', 'ndi_hx', 'usb_video'}.contains(output) ||
        !{'off', 'starting', 'on', 'error'}.contains(status)) {
      throw const FormatException('Unsupported camera output/status');
    }
    try {
      final response = _responsePayload(
        await _request(handle, 'output.set', jsonEncode({output: status})),
      );
      if (response['accepted'] == true) return true;
      final current = _cameras[cameraId];
      if (current != null) {
        _cameras[cameraId] = current.copyWith(output: jsonEncode(response));
      }
      final active = response.values.map((value) => value.toString()).toSet();
      updateHealth(
        cameraId,
        outputStatus: active.contains('error')
            ? 'error'
            : active.any((value) => value == 'on' || value == 'starting')
            ? 'live'
            : 'idle',
        source: 'hub',
      );
      return true;
    } catch (error) {
      _recordCameraError(cameraId, error);
      return false;
    }
  }

  Future<bool> identifyCamera(String cameraId) async {
    final camera = _cameras[cameraId];
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) return false;
    try {
      await _request(handle, 'camera.identify', '{"on":true}');
      updateHealth(cameraId, identify: true, source: 'hub');
      _identifyTimers.remove(cameraId)?.cancel();
      _identifyTimers[cameraId] = Timer(const Duration(seconds: 3), () {
        unawaited(_stopIdentify(cameraId, handle));
      });
      return true;
    } catch (error) {
      _recordCameraError(cameraId, error);
      return false;
    }
  }

  Future<void> _stopIdentify(String cameraId, BigInt handle) async {
    try {
      await _request(handle, 'camera.identify', '{"on":false}');
    } catch (_) {
      // The phone may have disconnected; its native identify timer also turns
      // the torch off after the short identify pulse.
    }
    _identifyTimers.remove(cameraId)?.cancel();
    updateHealth(cameraId, identify: false, source: 'hub');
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
    final now = stateChangedAt ?? DateTime.now();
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
      lastStateChangeAt: now,
      lastStateSource: source,
      clearError: true,
    );
    _emit();
  }

  void setTally(String cameraId, String tally, {String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId)) return;
    if (switcherActionsBlocked) return;
    final normalized = switch (tally.toLowerCase()) {
      'program' => 'program',
      'preview' => 'preview',
      _ => 'off',
    };
    if (_ndiInputs.containsKey(cameraId)) {
      _ndiTallies[cameraId] = normalized;
      broadcastSwitcherState(source: 'switcher');
    } else {
      updateHealth(cameraId, tally: normalized, source: 'switcher');
    }
    _sendCameraTally(cameraId, normalized);
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'set-tally',
      inputId: cameraId,
    );
    broadcastSwitcherState(source: controllerId ?? 'hub');
  }

  void _sendCameraTally(String cameraId, String tally) {
    final handle = _cameras[cameraId]?.linkHandle;
    if (handle != null) {
      try {
        unawaited(
          _request(
            handle,
            'camera.tally',
            jsonEncode({'tally': tally}),
          ).catchError((_) => '{}'),
        );
      } catch (_) {
        // Keep the local switcher usable if the camera link closed mid-tally.
      }
    }
  }

  HubSwitcherState snapshotSwitcherState() => HubSwitcherState(
    previewCameraId: previewCameraId,
    programCameraId: programCameraId,
    mode: switcherMode,
    transition: switcherTransition,
    durationMs: transitionDurationMs,
    transitionFromCameraId: transitionFromCameraId,
    transitionToCameraId: transitionToCameraId,
    transitionProgress: transitionProgress,
    fadeBlackAmount: fadeBlackAmount,
    fadeToBlackActive: fadeToBlackActive,
    programOutputName: programOutputName,
    programOutputFormat: programOutputFormat,
    programOutputPath: programOutputPath,
  );

  Map<String, dynamic> switcherStatePayload({String source = 'hub'}) {
    final state = snapshotSwitcherState();
    final eventSource = source.trim().isNotEmpty ? source : 'hub';
    final updatedAt = DateTime.now();
    final actionAt = lastActionAt ?? updatedAt;
    return {
      'source': eventSource,
      'lastActionSource': lastActionSource,
      'lastActionAt': actionAt.toUtc().toIso8601String(),
      'switcherControllerId': switcherControllerId,
      'pendingSwitcherControllerId': pendingSwitcherControllerId,
      'controllerSwitchLockout': controllerSwitchLockout,
      'controllerReadOnlyMode': controllerReadOnlyMode,
      'previewCameraId': state.previewCameraId,
      'programCameraId': state.programCameraId,
      'mode': state.modeLabel,
      'transition': state.transition,
      'durationMs': state.durationMs.round(),
      'transitionFromCameraId': state.transitionFromCameraId,
      'transitionToCameraId': state.transitionToCameraId,
      'transitionProgress': state.transitionProgress,
      'fadeBlackAmount': state.fadeBlackAmount,
      'fadeToBlackActive': state.fadeToBlackActive,
      'programOutputName': state.programOutputName,
      'programOutputFormat': state.programOutputFormat,
      'programOutputPath': state.programOutputPath,
      'programOutputRequested': programOutputRequested,
      'programMasterAudioGain': programMasterAudioGain,
      'programMasterAudioMuted': programMasterAudioMuted,
      'audioFollowsVideo': audioFollowsVideo,
      'programAudioInputId': programAudioInputId,
      'auditTrail': _switcherAudit.reversed
          .take(20)
          .map(
            (event) => {
              'at': event.at.toUtc().toIso8601String(),
              'actor': event.actor,
              'action': event.action,
              if (event.inputId != null) 'inputId': event.inputId,
            },
          )
          .toList(growable: false),
      'inputs': [
        ...cameraList.map(
          (camera) => {
            'cameraId': camera.cameraId,
            'name': camera.name,
            'sourceType': 'camera',
            'tally': camera.tally,
            'online': camera.linkHandle != null,
            'controlConnected': camera.linkHandle != null,
            'videoOutputStatus': camera.outputStatus ?? 'unknown',
            'networkQuality': camera.networkQuality ?? 'unknown',
            'lastCameraStateAt': camera.lastStateChangeAt
                ?.toUtc()
                .toIso8601String(),
          },
        ),
        ..._ndiInputs.entries.map(
          (entry) => {
            'cameraId': entry.key,
            'name': ndiSourceNameForInput(entry.key) ?? entry.key,
            'sourceType': 'ndi',
            'tally': _ndiTallies[entry.key] ?? 'off',
            'online': entry.value,
            'audioGain': ndiInputAudioGain(
              ndiSourceNameForInput(entry.key) ?? entry.key,
            ),
            'audioMuted': ndiInputAudioMuted(
              ndiSourceNameForInput(entry.key) ?? entry.key,
            ),
            'audioDelayMs': ndiInputAudioDelayMs(
              ndiSourceNameForInput(entry.key) ?? entry.key,
            ),
            'mappedCameraId':
                _ndiCameraMappings[ndiSourceNameForInput(entry.key) ??
                    entry.key],
            ...?_ndiInputDiagnostics[entry.key],
          },
        ),
      ],
      'captureCardInput': {'supported': false, 'status': 'not-integrated'},
      'updatedAt': updatedAt.toUtc().toIso8601String(),
    };
  }

  void _recordSwitcherAction(
    String source, {
    String action = 'switcher.action',
    String? inputId,
  }) {
    final resolvedSource = _activeSwitcherActionSource.isNotEmpty
        ? _activeSwitcherActionSource
        : source.trim().isEmpty
        ? 'hub'
        : source.trim();
    lastActionSource = resolvedSource;
    lastActionAt = DateTime.now();
    if (action == 'mix') _mixActionSource = resolvedSource;
    if (action == 'fade-to-black') _fadeActionSource = resolvedSource;
    _switcherAudit.add(
      HubSwitcherAuditEvent(
        at: lastActionAt!,
        actor: resolvedSource,
        action: action,
        inputId: inputId,
      ),
    );
    if (_switcherAudit.length > 200) {
      _switcherAudit.removeRange(0, _switcherAudit.length - 200);
    }
  }

  void setControllerRights({
    String? controllerId,
    bool? switchLockout,
    bool? readOnlyMode,
  }) {
    if (controllerId != null) {
      final normalizedControllerId = controllerId.trim();
      switcherControllerId = normalizedControllerId.isEmpty
          ? null
          : normalizedControllerId;
      if (pendingSwitcherControllerId == switcherControllerId) {
        pendingSwitcherControllerId = null;
      }
    }
    if (switchLockout != null) {
      controllerSwitchLockout = switchLockout;
      if (switchLockout) pendingSwitcherControllerId = null;
    }
    if (readOnlyMode != null) {
      controllerReadOnlyMode = readOnlyMode;
      if (readOnlyMode) pendingSwitcherControllerId = null;
    }
    _recordSwitcherAction('hub', action: 'controller-rights-updated');
    _emit();
    broadcastSwitcherState(source: 'hub');
  }

  /// Requests the single switching-rights slot. A second requester waits for
  /// explicit hub approval rather than replacing the current holder.
  bool requestControllerSwitchingRights(String controllerId) {
    final candidate = controllerId.trim();
    if (candidate.isEmpty ||
        controllerReadOnlyMode ||
        controllerSwitchLockout) {
      return false;
    }
    if (switcherControllerId == candidate) return true;
    if (pendingSwitcherControllerId != null &&
        pendingSwitcherControllerId != candidate) {
      return false;
    }
    pendingSwitcherControllerId = candidate;
    _recordSwitcherAction(candidate, action: 'controller-rights-requested');
    _emit();
    broadcastSwitcherState(source: candidate);
    return false;
  }

  bool approvePendingControllerSwitchingRights() {
    final pending = pendingSwitcherControllerId;
    if (pending == null || controllerReadOnlyMode || controllerSwitchLockout) {
      return false;
    }
    switcherControllerId = pending;
    pendingSwitcherControllerId = null;
    _recordSwitcherAction('hub', action: 'controller-rights-approved');
    _emit();
    broadcastSwitcherState(source: 'hub');
    return true;
  }

  bool denyPendingControllerSwitchingRights({String? controllerId}) {
    final pending = pendingSwitcherControllerId;
    if (pending == null || (controllerId != null && pending != controllerId)) {
      return false;
    }
    pendingSwitcherControllerId = null;
    _recordSwitcherAction('hub', action: 'controller-rights-denied');
    _emit();
    broadcastSwitcherState(source: 'hub');
    return true;
  }

  void releaseControllerSwitchingRights({String? controllerId}) {
    if (controllerId != null && switcherControllerId != controllerId) return;
    if (switcherControllerId == null && pendingSwitcherControllerId == null) {
      return;
    }
    switcherControllerId = null;
    pendingSwitcherControllerId = null;
    _recordSwitcherAction('hub', action: 'controller-rights-released');
    _emit();
    broadcastSwitcherState(source: 'hub');
  }

  Future<void> startRemoteControllerEndpoint({int port = 0}) async {
    if (_startingControllerServer || controllerServerInfo != null) return;
    _startingControllerServer = true;
    controllerServerError = null;
    _emit();
    try {
      await ensureHubId();
      controllerServerInfo = await startControllerServer(
        hubId: hubId,
        name: 'Zynko Hub',
        port: port,
      );
      _controllerCommandSubscription = subscribeControllerCommands().listen(
        _handleControllerCommand,
        onError: (Object error) {
          controllerServerError = error.toString();
          _emit();
        },
      );
      broadcastSwitcherState(source: 'hub');
    } catch (error) {
      controllerServerError = error.toString();
      controllerServerInfo = null;
      try {
        await stopControllerServer();
      } catch (_) {}
    } finally {
      _startingControllerServer = false;
      _emit();
    }
  }

  Future<void> stopRemoteControllerEndpoint() async {
    await _controllerCommandSubscription?.cancel();
    _controllerCommandSubscription = null;
    try {
      await stopControllerServer();
    } catch (error) {
      controllerServerError = error.toString();
    }
    controllerServerInfo = null;
    _emit();
  }

  void _handleControllerCommand(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final command = Map<String, dynamic>.from(decoded);
      final controllerId = command['controllerId']?.toString();
      final name = command['name']?.toString();
      final payloadValue = command['payload'];
      final payload = payloadValue is Map
          ? Map<String, dynamic>.from(payloadValue)
          : <String, dynamic>{};
      if (controllerId == null || name == null) return;

      bool accepted = false;
      if (name == 'controller.rights.request') {
        requestControllerSwitchingRights(controllerId);
        accepted = true;
      } else if (name == 'controller.rights.release') {
        releaseControllerSwitchingRights(controllerId: controllerId);
        accepted = true;
      } else if (name == 'controller.rights.cancel') {
        accepted = denyPendingControllerSwitchingRights(
          controllerId: controllerId,
        );
      } else if (name == 'controller.switch') {
        final action = payload['action']?.toString();
        final inputId = payload['inputId']?.toString();
        final duration = (payload['durationMs'] as num?)?.toDouble();
        accepted = switch (action) {
          'select_program' when inputId != null => setProgramCamera(
            inputId,
            controllerId: controllerId,
          ),
          'select_preview' when inputId != null => setPreviewCamera(
            inputId,
            controllerId: controllerId,
          ),
          'cut' => cutToProgram(
            previewCamera: inputId,
            controllerId: controllerId,
          ),
          'mix' => mixToProgram(
            previewCamera: inputId,
            durationMs: duration,
            controllerId: controllerId,
          ),
          'fade' => setFadeToBlack(
            active: payload['active'] as bool? ?? true,
            controllerId: controllerId,
          ),
          _ => false,
        };
      }
      if (!accepted && name == 'controller.switch') {
        _recordSwitcherAction(
          controllerId,
          action: 'controller-command-rejected',
        );
      }
      broadcastSwitcherState(source: controllerId);
      _emit();
    } catch (error) {
      controllerServerError = error.toString();
      _emit();
    }
  }

  void setProgramOutput({
    String? name,
    String? format,
    String? path,
    String? controllerId,
  }) {
    if (!_canSwitch(controllerId: controllerId)) return;
    if (name != null && name.trim().isNotEmpty) {
      programOutputName = name.trim();
    }
    if (format != null && format.trim().isNotEmpty) {
      programOutputFormat = format.trim();
    }
    if (path != null && path.trim().isNotEmpty) {
      programOutputPath = path.trim();
    }
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'program-output-settings',
    );
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
  }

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

  bool setFadeToBlack({bool active = true, String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId)) return false;
    if (active && previewCameraId == null && programCameraId == null) {
      return false;
    }
    if (active == fadeToBlackActive && switcherTransition != 'ftb') {
      return false;
    }
    final currentAmount = fadeBlackAmount;
    if (active) _cancelPendingMix(restorePreview: true);
    _fadeTimer?.cancel();
    _fadeStartAmount = currentAmount;
    _fadeTargetAmount = active ? 1 : 0;
    fadeTransitionStartedAt = DateTime.now();
    fadeToBlackActive = active;
    switcherTransition = 'ftb';
    _scheduleFadeCompletion();
    syncSwitcherTallyState();
    _recordSwitcherAction(controllerId ?? 'hub', action: 'fade-to-black');
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  void _scheduleFadeCompletion() {
    _fadeTimer?.cancel();
    _fadeTimer = Timer(
      Duration(milliseconds: transitionDurationMs.round()),
      _completeFadeToBlack,
    );
  }

  void _completeFadeToBlack() {
    _fadeTimer = null;
    if (switcherTransition != 'ftb') return;
    _fadeStartAmount = fadeToBlackActive ? 1 : 0;
    _fadeTargetAmount = _fadeStartAmount;
    fadeTransitionStartedAt = null;
    switcherTransition = 'none';
    _recordSwitcherAction(_fadeActionSource, action: 'fade-complete');
    _emit();
    broadcastSwitcherState(source: _fadeActionSource);
  }

  void _cancelFadeToBlack({bool fadeInImmediately = false}) {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    if (fadeInImmediately) fadeToBlackActive = false;
    _fadeStartAmount = fadeToBlackActive ? 1 : 0;
    _fadeTargetAmount = _fadeStartAmount;
    fadeTransitionStartedAt = null;
    if (switcherTransition == 'ftb') switcherTransition = 'none';
  }

  void syncSwitcherTallyState({String source = 'switcher'}) {
    for (final camera in cameraList) {
      final isMixTarget =
          switcherTransition == 'mix' &&
          camera.cameraId == transitionToCameraId;
      final tally = camera.cameraId == programCameraId || isMixTarget
          ? 'program'
          : camera.cameraId == previewCameraId
          ? 'preview'
          : 'off';
      if (camera.tally != tally) {
        updateHealth(camera.cameraId, tally: tally, source: source);
        _sendCameraTally(camera.cameraId, tally);
      }
    }
    for (final inputId in _ndiInputs.keys) {
      final tally =
          inputId == programCameraId ||
              (switcherTransition == 'mix' && inputId == transitionToCameraId)
          ? 'program'
          : inputId == previewCameraId
          ? 'preview'
          : 'off';
      if (_ndiTallies[inputId] != tally) _ndiTallies[inputId] = tally;
    }
    final mappedTallies = <String, String>{};
    for (final entry in _ndiCameraMappings.entries) {
      final inputId = ndiInputId(entry.key);
      if (!_ndiInputs.containsKey(inputId)) continue;
      final tally = _ndiTallies[inputId] ?? 'off';
      if (tally == 'program' ||
          (tally == 'preview' && mappedTallies[entry.value] != 'program')) {
        mappedTallies[entry.value] = tally;
      }
    }
    for (final entry in mappedTallies.entries) {
      final camera = _cameras[entry.key];
      if (camera == null) continue;
      final directBusTally = camera.cameraId == programCameraId
          ? 'program'
          : camera.cameraId == previewCameraId
          ? 'preview'
          : null;
      final tally = directBusTally ?? entry.value;
      if (camera.tally != tally) {
        updateHealth(camera.cameraId, tally: tally, source: source);
        _sendCameraTally(camera.cameraId, tally);
      }
    }
  }

  bool isPreviewCamera(String cameraId) => previewCameraId == cameraId;

  bool isProgramCamera(String cameraId) => programCameraId == cameraId;

  bool isSourceOnline(String cameraId) {
    final camera = _cameras[cameraId];
    if (camera != null) return camera.linkHandle != null;
    return _ndiInputs[cameraId] == true;
  }

  bool canCutToProgram(String cameraId) => isSourceOnline(cameraId);

  bool setPreviewCamera(String cameraId, {String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId) || !isSourceOnline(cameraId)) {
      return false;
    }

    if (switcherTransition == 'mix' && cameraId != transitionToCameraId) {
      _cancelPendingMix();
    }
    previewCameraId = cameraId;
    syncSwitcherTallyState();
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'set-preview',
      inputId: cameraId,
    );
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  bool setProgramCamera(String cameraId, {String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId) || !isSourceOnline(cameraId)) {
      return false;
    }

    _cancelPendingMix(restorePreview: true);
    programCameraId = cameraId;
    syncSwitcherTallyState();
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'set-program',
      inputId: cameraId,
    );
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  /// Selects an input according to the active switcher mode. Direct mode takes
  /// the source to Program immediately; Preview and Mix modes select it on the
  /// Preview bus for an explicit transition.
  bool selectSwitcherInput(String cameraId, {String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId) || !isSourceOnline(cameraId)) {
      return false;
    }
    return switch (switcherMode) {
      'preview' => setPreviewOnly(cameraId, controllerId: controllerId),
      'mix' => setPreviewCamera(cameraId, controllerId: controllerId),
      _ => setProgramCamera(cameraId, controllerId: controllerId),
    };
  }

  void setSwitcherMode(String mode, {String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId)) return;
    final normalized = switch (mode.toLowerCase()) {
      'preview' => 'preview',
      'mix' => 'mix',
      _ => 'direct',
    };
    if (normalized != 'mix' && switcherTransition == 'mix') {
      _cancelPendingMix(restorePreview: true);
    }
    switcherMode = normalized;
    if (normalized != 'mix' && switcherTransition != 'ftb') {
      switcherTransition = 'none';
    }
    syncSwitcherTallyState();
    _recordSwitcherAction(controllerId ?? 'hub', action: 'set-mode');
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
  }

  void setTransitionDuration(double milliseconds, {String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId)) return;
    final currentFadeAmount = fadeBlackAmount;
    transitionDurationMs = milliseconds.clamp(200.0, 2000.0);
    if (switcherTransition == 'mix') {
      transitionStartedAt = DateTime.now();
      _scheduleMixCompletion();
    } else if (switcherTransition == 'ftb') {
      _fadeStartAmount = currentFadeAmount;
      _fadeTargetAmount = fadeToBlackActive ? 1 : 0;
      fadeTransitionStartedAt = DateTime.now();
      _scheduleFadeCompletion();
    }
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'set-transition-duration',
    );
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
  }

  void _scheduleMixCompletion() {
    _mixTimer?.cancel();
    _mixTimer = Timer(
      Duration(milliseconds: transitionDurationMs.round()),
      _completeMix,
    );
  }

  void _cancelPendingMix({bool restorePreview = false}) {
    _mixTimer?.cancel();
    _mixTimer = null;
    if (restorePreview &&
        switcherTransition == 'mix' &&
        transitionFromCameraId != null &&
        isSourceOnline(transitionFromCameraId!)) {
      previewCameraId = transitionFromCameraId;
    }
    if (switcherTransition == 'mix') switcherTransition = 'none';
    transitionFromCameraId = null;
    transitionToCameraId = null;
    transitionStartedAt = null;
  }

  void _completeMix() {
    _mixTimer = null;
    final from = transitionFromCameraId;
    final to = transitionToCameraId;
    if (switcherTransition != 'mix' || to == null) return;
    if (!isSourceOnline(to)) {
      _cancelPendingMix(restorePreview: true);
      syncSwitcherTallyState();
      _recordSwitcherAction(_mixActionSource, action: 'mix-cancelled-offline');
      _emit();
      broadcastSwitcherState(source: _mixActionSource);
      return;
    }

    programCameraId = to;
    previewCameraId = from != null && from != to && isSourceOnline(from)
        ? from
        : null;
    _cancelPendingMix();
    fadeToBlackActive = false;
    syncSwitcherTallyState();
    _recordSwitcherAction(_mixActionSource, action: 'mix-complete');
    _emit();
    broadcastSwitcherState(source: _mixActionSource);
  }

  bool cutToProgram({String? previewCamera, String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId)) return false;
    final nextPreview = previewCamera ?? previewCameraId;
    if (nextPreview == null || !canCutToProgram(nextPreview)) return false;
    _cancelPendingMix();
    _cancelFadeToBlack(fadeInImmediately: true);

    final previousProgram = programCameraId;
    programCameraId = nextPreview;
    previewCameraId = previousProgram == nextPreview ? null : previousProgram;
    switcherTransition = 'none';
    syncSwitcherTallyState();
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'cut',
      inputId: nextPreview,
    );
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  bool mixToProgram({
    String? previewCamera,
    double? durationMs,
    String? controllerId,
  }) {
    if (!_canSwitch(controllerId: controllerId)) return false;
    final nextPreview = previewCamera ?? previewCameraId;
    if (nextPreview == null || !canCutToProgram(nextPreview)) return false;
    if (nextPreview == programCameraId) return false;
    if (switcherTransition == 'mix') _cancelPendingMix();
    _cancelFadeToBlack(fadeInImmediately: true);

    switcherMode = 'mix';
    switcherTransition = 'mix';
    transitionFromCameraId = programCameraId;
    transitionToCameraId = nextPreview;
    previewCameraId = nextPreview;
    transitionDurationMs = (durationMs ?? transitionDurationMs).clamp(
      200.0,
      2000.0,
    );
    transitionStartedAt = DateTime.now();
    _scheduleMixCompletion();
    syncSwitcherTallyState();
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'mix',
      inputId: nextPreview,
    );
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  bool setPreviewOnly(String cameraId, {String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId) || !isSourceOnline(cameraId)) {
      return false;
    }

    _cancelPendingMix();
    previewCameraId = cameraId;
    switcherMode = 'preview';
    switcherTransition = 'none';
    syncSwitcherTallyState();
    _recordSwitcherAction(
      controllerId ?? 'hub',
      action: 'preview-only',
      inputId: cameraId,
    );
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  bool clearPreview({String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId) || previewCameraId == null) {
      return false;
    }
    _cancelPendingMix();
    previewCameraId = null;
    syncSwitcherTallyState();
    if (previewCameraId == null && programCameraId == null) {
      _cancelFadeToBlack(fadeInImmediately: true);
      switcherMode = 'direct';
      switcherTransition = 'none';
    }
    _recordSwitcherAction(controllerId ?? 'hub', action: 'clear-preview');
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  bool clearProgram({String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId) || programCameraId == null) {
      return false;
    }
    _cancelPendingMix();
    programCameraId = null;
    syncSwitcherTallyState();
    if (previewCameraId == null && programCameraId == null) {
      _cancelFadeToBlack(fadeInImmediately: true);
      switcherMode = 'direct';
      switcherTransition = 'none';
    }
    _recordSwitcherAction(controllerId ?? 'hub', action: 'clear-program');
    _emit();
    broadcastSwitcherState(source: controllerId ?? 'hub');
    return true;
  }

  bool clearBusSelection({String? controllerId}) {
    if (!_canSwitch(controllerId: controllerId)) return false;
    bool didChange = false;
    if (previewCameraId != null) {
      didChange = clearPreview(controllerId: controllerId) || didChange;
    }
    if (programCameraId != null) {
      didChange = clearProgram(controllerId: controllerId) || didChange;
    }
    if (didChange) {
      switcherMode = 'direct';
      switcherTransition = 'none';
      _recordSwitcherAction(controllerId ?? 'hub', action: 'clear-buses');
      _emit();
      broadcastSwitcherState(source: controllerId ?? 'hub');
    }
    return didChange;
  }

  Future<List<String>> applyProfile(
    String profileId, {
    Iterable<String>? cameraIds,
    Iterable<String>? fieldNames,
  }) async {
    final profileIndex = _profiles.indexWhere(
      (profile) => profile.id == profileId,
    );
    if (profileIndex == -1) return const <String>[];
    final profile = _profiles[profileIndex];
    final selectedFields = fieldNames == null
        ? null
        : <String>{...fieldNames}.toSet();
    final targets = cameraIds == null
        ? _cameras.keys.toList(growable: false)
        : cameraIds.toList(growable: false);

    final results = await Future.wait(
      targets.map((cameraId) async {
        final camera = _cameras[cameraId];
        if (camera == null) return null;
        if (camera.linkHandle == null) {
          _cameras[cameraId] = camera.copyWith(
            warning: 'Camera offline; profile was not applied',
            profileResult: 'Not applied: camera offline',
          );
          return null;
        }

        final current = camera.stateJson == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(
                jsonDecode(camera.stateJson!) as Map<String, dynamic>,
              );
        final patch = selectedFields == null
            ? Map<String, dynamic>.from(profile.fields)
            : {
                for (final entry in profile.fields.entries)
                  if (selectedFields.contains(entry.key))
                    entry.key: entry.value,
              };
        final trim = profile.cameraTrims[cameraId];
        if (trim != null) {
          if (trim.evOffset != 0 && patch['ev'] is num) {
            patch['ev'] = _trimProfileValue(
              (patch['ev'] as num).toDouble(),
              trim.evOffset,
              camera.capabilitiesJson,
              'ev',
            );
          }
          if (trim.wbKelvinOffset != 0 && patch['wb_kelvin'] is num) {
            patch['wb_kelvin'] = _trimProfileValue(
              (patch['wb_kelvin'] as num).toDouble(),
              trim.wbKelvinOffset,
              camera.capabilitiesJson,
              'wb_kelvin',
            );
          }
        }
        final profileLutEnabled = patch['lut_enabled'] as bool? ?? true;
        final profileLutIntensity =
            (patch['lut_intensity'] as num?)?.toDouble() ?? 1.0;
        patch.remove('lut_enabled');
        patch.remove('lut_intensity');
        final supportedFields = _supportedStateFields(camera, current);
        final skipped = <String>[
          ...patch.keys.where(
            (key) =>
                !supportedFields.contains(key) &&
                !{'exposure_locked', 'focus_locked', 'wb_locked'}.contains(key),
          ),
        ];
        final controlPatch = <String, dynamic>{
          for (final entry in patch.entries)
            if (supportedFields.contains(entry.key) &&
                !const {
                  'exposure_locked',
                  'focus_locked',
                  'wb_locked',
                }.contains(entry.key))
              entry.key: entry.value,
        };
        var didApply = false;
        if (profile.lutSha256 != null) {
          try {
            final asset = await (await _lutAssetStore()).load(
              profile.lutSha256!,
            );
            if (asset == null) {
              skipped.add('LUT asset missing from hub library');
            } else if (!await uploadLutAsset(
              cameraId,
              sha256: profile.lutSha256!,
              bytes: asset,
            )) {
              skipped.add('LUT upload failed');
            } else {
              final lutWaiter = Completer<Map<String, dynamic>>();
              _lutApplyWaiters[cameraId] = lutWaiter;
              try {
                final response = _responsePayload(
                  await _request(
                    camera.linkHandle!,
                    'lut.apply',
                    jsonEncode({
                      'sha256': profile.lutSha256,
                      'enabled': profileLutEnabled,
                      'intensity': profileLutIntensity,
                    }),
                  ),
                );
                if (response['accepted'] != true) {
                  throw StateError('Camera rejected LUT apply');
                }
                final applied = await lutWaiter.future.timeout(
                  const Duration(seconds: 15),
                );
                if (applied['status'] == 'applied' &&
                    applied['sha256'] == profile.lutSha256) {
                  didApply = true;
                } else {
                  skipped.add('LUT apply was not confirmed by camera');
                }
              } catch (error) {
                skipped.add('LUT apply ($error)');
              } finally {
                _lutApplyWaiters.remove(cameraId);
              }
              if (!didApply && skipped.isEmpty) {
                skipped.add('LUT apply was not acknowledged');
              }
            }
          } catch (error) {
            skipped.add('LUT ($error)');
          }
        }
        if (controlPatch.isNotEmpty) {
          final controlsApplied = await applyCameraSettings(
            cameraId,
            controlPatch,
          );
          didApply = controlsApplied || didApply;
          if (!controlsApplied) skipped.addAll(controlPatch.keys);
        }
        for (final lock in const {
          'exposure_locked': 'exposure',
          'focus_locked': 'focus',
          'wb_locked': 'white_balance',
        }.entries) {
          if (!patch.containsKey(lock.key)) continue;
          final lockApplied = await setCameraLock(
            cameraId,
            lock.value,
            patch[lock.key] == true,
          );
          didApply = lockApplied || didApply;
          if (!lockApplied) skipped.add(lock.key);
        }

        final latest = _cameras[cameraId];
        if (latest != null) {
          final skippedFields = skipped.toSet().toList()..sort();
          final profileResult = didApply
              ? skippedFields.isEmpty
                    ? 'Applied'
                    : 'Applied; skipped ${skippedFields.join(', ')}'
              : skippedFields.isEmpty
              ? 'Not applied'
              : 'Not applied; skipped ${skippedFields.join(', ')}';
          _cameras[cameraId] = latest.copyWith(
            profileResult: profileResult,
            warning: skipped.isEmpty
                ? latest.warning
                : 'Skipped profile fields: ${skipped.toSet().join(', ')}',
            clearError: true,
          );
        }
        return didApply ? cameraId : null;
      }),
    );
    _emit();
    return results.whereType<String>().toList(growable: false);
  }

  static double _trimProfileValue(
    double value,
    double offset,
    String? capabilitiesJson,
    String field,
  ) {
    var result = value + offset;
    if (capabilitiesJson == null) return result;
    try {
      final capabilities = jsonDecode(capabilitiesJson) as Map;
      final range = capabilities[field];
      if (range is List &&
          range.length >= 2 &&
          range[0] is num &&
          range[1] is num) {
        result = result
            .clamp((range[0] as num).toDouble(), (range[1] as num).toDouble())
            .toDouble();
      }
    } catch (_) {
      // The camera will report unsupported/malformed values during apply.
    }
    return result;
  }

  static Set<String> _supportedStateFields(
    HubCamera camera,
    Map<String, dynamic> current,
  ) {
    if (camera.capabilitiesJson != null) {
      try {
        final caps = Map<String, dynamic>.from(
          jsonDecode(camera.capabilitiesJson!) as Map,
        );
        final supported = <String>{};
        final lenses = caps['lenses'];
        if (lenses is List && lenses.isNotEmpty) {
          supported.addAll({'lens', 'zoom'});
        }
        if (caps.containsKey('iso')) {
          supported.addAll({'iso', 'exposure_mode', 'exposure_locked'});
        }
        if (caps.containsKey('shutter_us')) {
          supported.addAll({'shutter_us', 'exposure_mode', 'exposure_locked'});
        }
        if (caps.containsKey('ev')) supported.add('ev');
        if (caps.containsKey('wb_kelvin')) {
          supported.addAll({'wb_mode', 'wb_kelvin', 'tint', 'wb_locked'});
        }
        if (caps['manual_focus'] == true) {
          supported.addAll({'focus_mode', 'focus_pos', 'focus_locked'});
        }
        return supported;
      } catch (_) {
        return const <String>{};
      }
    }
    return current.keys.toSet();
  }

  Future<void> _persistProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _profilesKey,
      _profiles
          .map((profile) => jsonEncode(profile.toJson()))
          .toList(growable: false),
    );
  }

  void _emitProfiles() {
    if (!_profilesOut.isClosed) {
      _profilesOut.add(List<HubProfile>.unmodifiable(_profiles));
    }
  }

  void broadcastSwitcherState({String source = 'hub'}) {
    final payload = switcherStatePayload(source: source);
    if (!_switcherStateOut.isClosed) {
      _switcherStateOut.add(payload);
    }
    if (controllerServerInfo != null) {
      try {
        unawaited(
          publishSwitcherState(stateJson: jsonEncode(payload))
              .catchError((_) {}),
        );
      } catch (_) {
        // A closing controller endpoint must not interrupt local switching.
      }
    }
    _scheduleSwitcherStatePersist();
  }

  /// Render the `zynko:cam?...` URI a camera shows for QR pairing.
  ///
  /// Mirrors `endpoint_qr_uri` in the Rust core (verified there) so the QR
  /// panel renders even before the bridge is initialised.
  String qrUriFor(String cameraId) {
    final camera = _cameras[cameraId];
    if (camera == null) return '';
    final address =
        'zynko:cam?h=${Uri.encodeComponent(camera.host)}&p=${camera.port}';
    final fingerprint = camera.fingerprint;
    return fingerprint == null
        ? address
        : '$address&fp=${Uri.encodeComponent(fingerprint)}';
  }

  void _emit() {
    if (!_camerasOut.isClosed) {
      _camerasOut.add(cameraList);
    }
  }
}
