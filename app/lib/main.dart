import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'camera_shell_platform.dart';
import 'camera_connection_details_dialog.dart';
import 'camera_monitor_view.dart';
import 'camera_preview_rotation.dart';
import 'camera_preview_session.dart';
import 'camera_operation_failure_reporter.dart';
import 'camera_control_state_mapper.dart';
import 'camera_runtime_state.dart';
import 'camera_look_profile.dart';
import 'camera_remote_command_router.dart';
import 'camera_remote_command_session.dart';
import 'camera_look_library_repository.dart';
import 'camera_look_application_session.dart';
import 'camera_ndi_output_session.dart';
import 'camera_remote_output_session.dart';
import 'camera_hub_connection_session.dart';
import 'camera_device_session.dart';
import 'camera_settings_route.dart';
import 'app_role_gate.dart';
import 'controller_mode_screen.dart';
import 'lut/cube_lut.dart';

part 'camera_monitor_look_actions.dart';
part 'camera_monitor_lifecycle_actions.dart';
part 'camera_monitor_connection_actions.dart';
part 'camera_monitor_lifecycle_stop_action.dart';
part 'camera_monitor_device_actions.dart';
part 'camera_monitor_look_control_actions.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final diagnostics = DiagnosticsService();
  await diagnostics.initializePersistentLogs();
  final logger = ZynkoLogger(diagnostics: diagnostics, name: 'camera_app');
  var coreStatus = 'Core unavailable';
  var coreReady = false;
  int? coreProtocolVersion;
  try {
    await initializeRustLib();
    coreStatus = greet(name: 'Camera');
    coreProtocolVersion = protocolVersion();
    coreReady = true;
    try {
      configureStorageRoot(path: (await getApplicationSupportDirectory()).path);
    } catch (error, stackTrace) {
      logger.log(
        Level.WARNING,
        'core.storage_root_unavailable',
        error: error,
        stackTrace: stackTrace,
      );
    }
  } catch (error, stackTrace) {
    logger.log(
      Level.SEVERE,
      'core.initialize_failed',
      error: error,
      stackTrace: stackTrace,
    );
    coreStatus = 'Core uninstalled on this platform';
  }
  runApp(
    CameraApp(
      coreStatus: coreStatus,
      coreReady: coreReady,
      coreProtocolVersion: coreProtocolVersion,
      diagnostics: diagnostics,
    ),
  );
}

class CameraApp extends StatelessWidget {
  const CameraApp({
    super.key,
    required this.coreStatus,
    required this.diagnostics,
    this.coreReady = true,
    this.coreProtocolVersion,
  });

  final String coreStatus;
  final bool coreReady;
  final int? coreProtocolVersion;
  final DiagnosticsService diagnostics;

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF101317);
    const surface = Color(0xFF1B2026);
    const accent = Color(0xFF52D6A2);

    return ProviderScope(
      child: MaterialApp(
        title: 'Broadcast Camera',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: background,
          colorScheme: ColorScheme.fromSeed(
            seedColor: accent,
            brightness: Brightness.dark,
            surface: surface,
          ),
          useMaterial3: true,
        ),
        home: AppRoleGate(
          coreStatus: coreStatus,
          coreReady: coreReady,
          diagnostics: diagnostics,
          cameraScreenBuilder: (onRoleChange) => CameraMonitorScreen(
            coreStatus: coreStatus,
            coreProtocolVersion: coreProtocolVersion,
            diagnostics: diagnostics,
            onRoleChange: onRoleChange,
          ),
          controllerScreenBuilder: (onRoleChange) => ControllerModeScreen(
            onSwitchToCamera: onRoleChange,
            diagnostics: diagnostics,
          ),
        ),
      ),
    );
  }
}

class CameraMonitorScreen extends ConsumerStatefulWidget {
  const CameraMonitorScreen({
    super.key,
    required this.coreStatus,
    this.coreProtocolVersion,
    this.diagnostics,
    this.platform,
    this.normalizeCapabilitiesOverride,
    this.initialCameraStateOverride,
    this.normalizeStateOverride,
    this.stateStreamOverride,
    this.onRoleChange,
  });

  final String coreStatus;
  final int? coreProtocolVersion;
  final DiagnosticsService? diagnostics;
  final CameraShellPlatform? platform;
  final String Function(String inputJson)? normalizeCapabilitiesOverride;
  final String Function(String capabilitiesJson)? initialCameraStateOverride;
  final String Function(String stateJson)? normalizeStateOverride;
  final Stream<String>? stateStreamOverride;
  final ValueChanged<String>? onRoleChange;

  @override
  ConsumerState<CameraMonitorScreen> createState() =>
      _CameraMonitorScreenState();
}

class _CameraMonitorScreenState extends ConsumerState<CameraMonitorScreen> {
  void _applySetState(VoidCallback update) => setState(update);

  late final CameraOperationFailureReporter _operationFailureReporter =
      CameraOperationFailureReporter(diagnostics: _diagnostics);

  void _reportActionFailure({
    required String code,
    required String message,
    required String action,
    required Object error,
    required StackTrace stackTrace,
  }) {
    final failure = _operationFailureReporter.report(
      code: code,
      message: message,
      error: error,
      stackTrace: stackTrace,
      fields: {'action': action},
    );
    if (mounted) _applySetState(() => _error = failure.message);
  }

  static const _allOrientations = [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];
  late final CameraShellPlatform _platform =
      widget.platform ?? const PigeonCameraShellPlatform();
  late final DiagnosticsService _diagnostics =
      widget.diagnostics ?? DiagnosticsService();
  late final ZynkoLogger _logger = ZynkoLogger(
    diagnostics: _diagnostics,
    name: 'camera.monitor',
  );
  late final CameraPreviewSession _previewSession = CameraPreviewSession(
    platform: _platform,
    diagnostics: _diagnostics,
  );
  int? _textureId;
  final GlobalKey _previewKey = GlobalKey();
  bool _running = false;
  bool _busy = false;
  String? _error;
  String? _capabilityHardwareLabel;
  String? _capabilitiesJson;
  String? _cameraStateJson;
  Future<void> _remoteCommandQueue = Future<void>.value();
  late final CameraDeviceSession _deviceSession = CameraDeviceSession(
    platform: _platform,
    normalizeCapabilities: widget.normalizeCapabilitiesOverride,
    initialState: widget.initialCameraStateOverride,
    stateStream: widget.stateStreamOverride,
    diagnostics: _diagnostics,
  );
  late final CameraLookLibraryRepository _lookLibrary =
      CameraLookLibraryRepository(diagnostics: _diagnostics);
  late final CameraLookApplicationSession _lookApplication =
      CameraLookApplicationSession(
        platform: _platform,
        lookLibrary: _lookLibrary,
        updateCameraState: _updateCameraState,
        isMounted: () => mounted,
        isRunning: () => _running,
        updateLutState: (lut, {required enabled, required intensity}) {
          final runtime = ref.read(cameraRuntimeProvider.notifier);
          runtime.setCubeLut(lut, enabled: enabled);
          runtime.setLutIntensity(intensity);
        },
        setActiveLutSha256: (sha256) {
          if (mounted) _activeLutSha256 = sha256;
        },
        showNotice: _showNotice,
        diagnostics: _diagnostics,
      );
  late final CameraRemoteCommandSession _remoteCommandSession =
      CameraRemoteCommandSession(
        platform: _platform,
        lookLibrary: _lookLibrary,
        currentStateJson: () => _cameraStateJson,
        updateCameraState: _updateCameraState,
        publishActualState: _publishActualCameraState,
        focusDistanceMax: () =>
            (ref.read(cameraRuntimeProvider).diagnostics['focus_distance_max']
                    as num?)
                ?.toDouble() ??
            1.0,
        isMounted: () => mounted,
        isRunning: () => _running,
        hasHubConnection: () => _cameraServerInfo != null,
        updateLutState: (lut, {required enabled, required intensity}) {
          final runtime = ref.read(cameraRuntimeProvider.notifier);
          runtime.setCubeLut(lut, enabled: enabled);
          runtime.setLutIntensity(intensity);
        },
        setActiveLutSha256: (sha256) {
          if (mounted) setState(() => _activeLutSha256 = sha256);
        },
        showNotice: _showNotice,
        showError: (message) {
          if (mounted) setState(() => _error = message);
        },
        diagnostics: _diagnostics,
      );
  late final CameraRemoteCommandRouter _remoteCommandRouter =
      CameraRemoteCommandRouter(
        isActive: () => mounted,
        applyControls: _remoteCommandSession.applyControls,
        applyTally: _remoteCommandSession.applyTally,
        setIdentify: _remoteCommandSession.setIdentify,
        setClockOffset: _platform.setNdiClockOffsetMs,
        applyFormat: _remoteCommandSession.applyFormat,
        installLut: _remoteCommandSession.installLut,
        applyLut: _remoteCommandSession.applyLut,
        applyOutput: _remoteOutput.apply,
        onError: _remoteCommandSession.onCommandError,
      );
  List<CameraLookProfile> _savedLooks = const [];
  String? _activeLutSha256;
  late final CameraHubConnectionSession _hubConnectionSession =
      CameraHubConnectionSession(
        connectionPlatform: const ZynkoCameraHubConnectionPlatform(),
        diagnostics: _diagnostics,
        onCommand: _queueRemoteCameraCommand,
        onCommandError: _onRemoteCommandStreamError,
        publishHealth: _publishCameraHealth,
        onChanged: () {
          if (mounted) setState(() {});
        },
      );
  CameraServerInfo? get _cameraServerInfo => _hubConnectionSession.info;
  String _cameraId = 'camera-pending';
  final String _ndiMode = 'full';
  late final CameraNdiOutputSession _ndiOutput = CameraNdiOutputSession(
    platform: _platform,
    diagnostics: _diagnostics,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );
  late final CameraRemoteOutputSession _remoteOutput =
      CameraRemoteOutputSession(
        platform: _platform,
        maxLongEdge: () async {
          await _ndiResolutionLoad;
          return _ndiMaxLongEdge;
        },
        hasHubConnection: () => _cameraServerInfo != null,
        publishHubOutput: (outputJson) =>
            publishCameraServerOutput(outputJson: outputJson),
        refreshNdiStatus: _ndiOutput.refreshStatus,
        diagnostics: _diagnostics,
      );
  String? get _activeOutput => _ndiOutput.activeOutput;
  int get _ndiFps => _ndiOutput.ndiFps;
  int get _ndiWidth => _ndiOutput.ndiWidth;
  int get _ndiHeight => _ndiOutput.ndiHeight;
  String? get _ndiSendError => _ndiOutput.ndiSendError;
  int _ndiMaxLongEdge = 1920;
  late Future<void> _ndiResolutionLoad;

  @override
  void initState() {
    super.initState();
    _platform.setEventHandler(_onNativeCameraEvent);
    unawaited(_loadSavedLooks());
    unawaited(_loadCameraIdentity());
    _ndiResolutionLoad = _loadNdiMaxLongEdge();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_running) unawaited(_startCamera());
    });
  }

  Future<void> _loadNdiMaxLongEdge() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getInt('ndi_max_long_edge') ?? 1920;
    if (!mounted) return;
    setState(
      () => _ndiMaxLongEdge = [640, 1280, 1920].contains(saved) ? saved : 1920,
    );
  }

  Future<void> _setNdiMaxLongEdge(int value) async {
    if (![640, 1280, 1920].contains(value)) return;
    setState(() => _ndiMaxLongEdge = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('ndi_max_long_edge', value);
    try {
      await _platform.setNdiResolution(value);
      await _refreshOutputStatuses();
      await _remoteOutput.publishStatus();
    } catch (error, stackTrace) {
      _reportActionFailure(
        code: 'camera.ndi_resolution_update_failed',
        message: 'Could not change the network video resolution. Please retry.',
        action: 'set_ndi_resolution',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _loadCameraIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    var cameraId = prefs.getString('camera_device_id');
    if (cameraId == null || cameraId.isEmpty) {
      cameraId = 'camera-${DateTime.now().microsecondsSinceEpoch}';
      await prefs.setString('camera_device_id', cameraId);
    }
    if (mounted) setState(() => _cameraId = cameraId!);
  }

  void _onNativeCameraEvent(CameraShellEvent event) {
    if (!mounted) return;
    if (event.kind == CameraShellEventKind.displayRotation) {
      final rotation = event.displayRotationDegrees;
      if (rotation != null) {
        ref.read(cameraRuntimeProvider.notifier).setDisplayRotation(rotation);
      }
      final previewRotation = event.previewRotationDegrees;
      if (previewRotation != null) {
        ref.read(cameraRuntimeProvider.notifier).setActualValues({
          'preview_rotation_degrees': previewRotation,
        });
      }
      return;
    }
    if (event.kind == CameraShellEventKind.notice) {
      if (event.message == 'zynko.usb_output_status_changed') {
        unawaited(_remoteOutput.publishStatus());
        return;
      }
      _showNotice('Camera preview updated.');
      ref.read(cameraRuntimeProvider.notifier).setError(event.message);
      return;
    }
    if (event.kind == CameraShellEventKind.resumed) {
      setState(() {
        _running = true;
        _error = null;
      });
      ref.read(cameraRuntimeProvider.notifier).setRunning(true);
      ref.read(cameraRuntimeProvider.notifier).setError(null);
      unawaited(_refreshOutputStatuses());
      return;
    }
    if (event.kind == CameraShellEventKind.histogram) {
      if (event.bins != null) {
        ref.read(cameraRuntimeProvider.notifier).setHistogramBins(event.bins!);
      }
      return;
    }
    final message = event.message ?? 'Camera stopped unexpectedly';
    _diagnostics.record(
      level: Level.SEVERE,
      event: event.errorCode ?? 'camera.runtime_failed',
      fields: {'operatorMessage': message},
    );
    final textureId = _textureId;
    setState(() {
      _error = message;
      _running = false;
      _textureId = null;
    });
    ref.read(cameraRuntimeProvider.notifier).setRunning(false);
    ref.read(cameraRuntimeProvider.notifier).setError(message);
    if (textureId != null) unawaited(_platform.stopPreview(textureId));
    unawaited(_stopHubPairing());
    unawaited(_platform.setKeepScreenOn(false));
    unawaited(_setPreferredOrientations(_allOrientations));
  }

  @override
  void dispose() {
    _platform.setEventHandler(null);
    unawaited(_deviceSession.dispose());
    _ndiOutput.dispose();
    _remoteCommandSession.dispose();
    _hubConnectionSession.dispose();
    final textureId = _textureId;
    if (textureId != null) {
      unawaited(_platform.stopPreview(textureId));
      unawaited(_platform.setKeepScreenOn(false));
    }
    unawaited(_setPreferredOrientations(_allOrientations));
    super.dispose();
  }

  Future<void> _exportSupportBundle() async {
    final bundle = _diagnostics.exportSupportBundle(
      product: 'Zynko Camera',
      appVersion: '1.0.0+1',
      platform: defaultTargetPlatform.name,
      protocolVersion: widget.coreProtocolVersion,
      deviceInfo: {
        'platform': defaultTargetPlatform.name,
        'model': _capabilityHardwareLabel ?? 'unknown',
      },
      configuration: {
        'cameraRunning': _running,
        'hubPaired': _cameraServerInfo != null,
        'ndiOutput': _activeOutput ?? 'off',
        'savedLookCount': _savedLooks.length,
      },
    );
    try {
      final saved = await FilePicker.saveFile(
        fileName: 'zynko-camera-support-bundle.json',
        bytes: Uint8List.fromList(utf8.encode(bundle)),
        mimeType: 'application/json',
        dialogTitle: 'Export support bundle',
      );
      if (saved != null) _showNotice('Support bundle saved.');
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'support_bundle.export_failed',
        error: error,
        stackTrace: stackTrace,
      );
      _showNotice('Could not export support bundle.');
    }
  }

  Future<void> _showControls() async {
    final runtime = ref.read(cameraRuntimeProvider);
    if (runtime.capabilities == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CameraSettingsRoute(
          runtime: runtime,
          platform: _platform,
          logger: _logger,
          savedLooks: () => _savedLooks,
          activeLutSha256: () => _activeLutSha256,
          ndiMaxLongEdge: _ndiMaxLongEdge,
          ndiOutput: _ndiOutput,
          running: _running,
          busy: _busy,
          onRoleChange: widget.onRoleChange,
          onStartCamera: () => unawaited(_startCamera()),
          onStopCamera: () => unawaited(_stopCamera()),
          onNdiResolution: (value) => unawaited(_setNdiMaxLongEdge(value)),
          onApplied: _updateCameraState,
          onSaveLook: _saveCurrentLook,
          onApplyLook: _applySavedLook,
          onDeleteLook: _deleteSavedLook,
          onLoadLut: _loadLut,
          onLutEnabled: _setLutEnabled,
          onLutIntensity: _setLutIntensity,
          onFlatMonitor: _setFlatMonitor,
          onMonitorAid: _setMonitorAid,
          onExportSupportBundle: _exportSupportBundle,
        ),
      ),
    );
  }

  Future<void> _tapToFocus(TapDownDetails details, int rotation) async {
    final renderBox =
        _previewKey.currentContext!.findRenderObject()! as RenderBox;
    final local = details.localPosition;
    final x = (local.dx / renderBox.size.width).clamp(0.0, 1.0);
    final y = (local.dy / renderBox.size.height).clamp(0.0, 1.0);
    final tap = switch (rotation) {
      90 => (x: y, y: 1 - x),
      180 => (x: 1 - x, y: 1 - y),
      270 => (x: 1 - y, y: x),
      _ => (x: x, y: y),
    };
    final controls = {'tap_x': tap.x, 'tap_y': tap.y, 'focus_mode': 'auto'};
    try {
      final applied = await _platform.applyControls(controls);
      if (mounted) {
        await _updateCameraState(applied, controls);
      }
    } catch (error, stackTrace) {
      _reportActionFailure(
        code: 'camera.focus_failed',
        message: 'Tap to focus could not be applied. Please retry.',
        action: 'tap_to_focus',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _showConnectionDetails() async {
    while (mounted && _busy) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (_cameraServerInfo == null && _running && !_busy) {
      await _startHubPairing();
    }
    if (!mounted) return;
    final server = _cameraServerInfo;
    await showCameraConnectionDetailsDialog(
      context: context,
      server: server,
      busy: _busy,
      running: _running,
      onRetry: _startHubPairing,
      connectionLabel: runtimeCameraConnectionLabel(),
      ndiWidth: _ndiWidth,
      ndiHeight: _ndiHeight,
      ndiFps: _ndiFps,
      ndiSendError: _ndiSendError,
    );
  }

  String runtimeCameraConnectionLabel() {
    if (_cameraServerInfo == null) return 'Pairing service is starting';
    return ref.read(cameraRuntimeProvider).tally
        ? 'Hub has this camera on Program'
        : 'Waiting for the Hub to put this camera on Program';
  }

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(cameraRuntimeProvider);
    final nativeRotation = cameraPreviewRotation(runtime);
    final textureRotation = cameraMonitorTextureRotation(
      runtime,
      defaultTargetPlatform,
    );
    return CameraMonitorView(
      runtime: runtime,
      textureId: _textureId,
      previewKey: _previewKey,
      running: _running,
      busy: _busy,
      activeOutput: _activeOutput,
      ndiFps: _ndiFps,
      error: _error,
      hasConnection: _cameraServerInfo != null,
      previewRotation: textureRotation,
      onTapFocus: (details) => unawaited(_tapToFocus(details, nativeRotation)),
      onStartCamera: () => unawaited(_startCamera()),
      onConnectionDetails: () => unawaited(_showConnectionDetails()),
      onSettings: () => unawaited(_showControls()),
      onExportSupportBundle: () => unawaited(_exportSupportBundle()),
    );
  }
}
