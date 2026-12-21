import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'add_input_dialog.dart';
import 'auto_track_controller.dart';
import 'auto_track_panel.dart';
import 'hub_controller.dart';
import 'ndi_receive_session.dart';
import 'ndi_source_discovery_session.dart';
import 'ndi_receive_error_reporter.dart';
import 'ndi_program_output_session.dart';
import 'ndi_program_output_view_actions.dart';
import 'ndi_program_monitor_session.dart';
import 'ndi_audio_control_session.dart';
import 'ndi_audio_mixer_dialog.dart';
import 'ndi_source_monitor.dart';
import 'ndi_source_tile.dart';
import 'ndi_switcher_dashboard.dart';
import 'ndi_thumbnail_coordinator.dart';
import 'ndi_program_output_frame_planner.dart';
import 'hub_ndi_camera_mapping.dart';

/// Linux prototype for discovering NDI sources and monitoring up to five
/// simultaneous receivers. Frames stay native in Rust until they are scaled
/// for the Flutter multiview.
class NdiReceiveView extends StatefulWidget {
  const NdiReceiveView({
    super.key,
    required this.controller,
    this.onOpenCameraSettings,
    this.receiveSession,
    this.programOutputSession,
  });

  final HubController controller;
  final Future<void> Function(HubCamera camera)? onOpenCameraSettings;
  final NdiReceiveSession? receiveSession;
  final NdiProgramOutputSession? programOutputSession;

  @override
  State<NdiReceiveView> createState() => _NdiReceiveViewState();
}

class _NdiReceiveViewState extends State<NdiReceiveView> {
  late final ZynkoLogger _logger = ZynkoLogger(
    diagnostics: widget.controller.diagnostics,
    name: 'control_hub',
  );
  late final NdiReceiveErrorReporter _receiveErrorReporter =
      NdiReceiveErrorReporter(
        logger: _logger,
        showMessage: (message) {
          if (mounted) setState(() => _error = message);
        },
      );
  late final NdiReceiveSession _receiveSession =
      widget.receiveSession ??
      NdiReceiveSession(
        platform: const NativeNdiReceivePlatform(),
        logger: _logger,
      );
  late final NdiProgramOutputSession _programOutputSession =
      widget.programOutputSession ??
      NdiProgramOutputSession(
        platform: const NativeNdiProgramOutputPlatform(),
        logger: _logger,
      );
  late final NdiSourceDiscoverySession _sourceDiscoverySession =
      NdiSourceDiscoverySession(
        listSources: ({required timeoutMs}) =>
            _receiveSession.listSources(timeoutMs: timeoutMs),
        logger: _logger,
      );
  late final NdiProgramMonitorSession _programMonitorSession =
      NdiProgramMonitorSession(logger: _logger);
  Map<String, BigInt> get _receivers => _receiveSession.receivers;
  final Set<String> _autoTracked = {};

  Future<void> _openAutoTrack(String name) async {
    final handle = _receivers[name];
    if (handle == null) return;
    final enabled = await showAutoTrackDialog(
      context,
      inputHandle: handle,
      inputName: name,
      initiallyEnabled: _autoTracked.contains(name),
    );
    if (!mounted) return;
    setState(() {
      if (enabled) {
        _autoTracked.add(name);
      } else {
        _autoTracked.remove(name);
      }
    });
  }

  Map<String, NdiReceiveStatus> get _statuses => _receiveSession.statuses;
  Map<String, int> get _receiveFps => _receiveSession.receiveFps;
  late final NdiThumbnailCoordinator _thumbnailCoordinator =
      NdiThumbnailCoordinator(
        receiveSession: _receiveSession,
        controller: widget.controller,
        isMounted: () => mounted,
        onChanged: () {
          if (mounted) setState(() {});
        },
        onError: (message) {
          if (mounted) setState(() => _error = message);
        },
      );
  Map<String, ui.Image> get _thumbnails => _thumbnailCoordinator.thumbnails;
  List<NdiSource> _sources = const [];
  NdiSource? _selectedSource;
  StreamSubscription<Map<String, dynamic>>? _switcherStateSubscription;
  StreamSubscription<List<HubCamera>>? _cameraSubscription;
  bool get _programOutputActive => _programOutputActions.isActive;
  bool _restoringInputs = false;
  late final NdiAudioControlSession _audioSession;
  late final NdiProgramOutputViewActions _programOutputActions =
      NdiProgramOutputViewActions(
        session: _programOutputSession,
        programSourceName: () => _programSourceName,
        hasReceiver: _receivers.containsKey,
        outputName: () => widget.controller.programOutputName,
        masterGain: () => _audioSession.masterGain,
        masterMuted: () => _audioSession.masterMuted,
        framePlan: () => NdiProgramOutputFramePlanner.build(
          controller: widget.controller,
          receivers: _receivers,
          isActive: mounted && _programOutputSession.isActive,
        ),
        setRequested: widget.controller.setProgramOutputRequested,
        isMounted: () => mounted,
        onChanged: () {
          if (mounted) setState(() {});
        },
        showError: (message) {
          if (mounted) setState(() => _error = message);
        },
      );

  String? get _programSourceName {
    final inputId = widget.controller.programCameraId;
    return inputId == null
        ? null
        : widget.controller.ndiSourceNameForInput(inputId);
  }

  Timer? _discoveryTimer;
  Timer? _statusTimer;
  Timer? _transitionMonitorTimer;
  bool _sdkAvailable = false;
  bool _loadingSources = false;
  bool _startingReceiver = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _audioSession = NdiAudioControlSession(
      readGain: widget.controller.ndiInputAudioGain,
      readMuted: widget.controller.ndiInputAudioMuted,
      readDelayMs: widget.controller.ndiInputAudioDelayMs,
      readMasterGain: () => widget.controller.programMasterAudioGain,
      readMasterMuted: () => widget.controller.programMasterAudioMuted,
      persistInput: widget.controller.setNdiInputAudioControl,
      persistMaster: widget.controller.setProgramMasterAudio,
      applyInput:
          (sourceName, {required gain, required muted, required delayMs}) =>
              _receiveSession.setAudioControl(
                sourceName,
                gain: gain,
                muted: muted,
                delayMs: delayMs,
              ),
      applyMaster: _programOutputSession.setMasterAudio,
      logger: _logger,
      onError: (message) {
        if (mounted) setState(() => _error = message);
      },
    );
    _switcherStateSubscription = widget.controller.switcherState.listen((_) {
      if (!mounted) return;
      if (_programOutputActive && _programSourceName == null) {
        _stopProgramOutput(updateState: false);
      }
      _updateTransitionMonitorTimer();
      unawaited(_restoreSwitcherConfiguration());
      setState(() {});
    });
    _cameraSubscription = widget.controller.cameras.listen((_) {
      for (final sourceName in _receivers.keys) {
        _mapCameraTallySource(sourceName);
      }
      if (mounted) setState(() {});
    });
    _sdkAvailable = _receiveSession.isAvailable;
    if (_sdkAvailable) {
      unawaited(_refreshSources());
      unawaited(_restoreSwitcherConfiguration());
      _discoveryTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => unawaited(_refreshSources()),
      );
    } else {
      _error =
          _receiveSession.platformError ??
          'NDI SDK is not available on this platform';
    }
  }

  @override
  void dispose() {
    _discoveryTimer?.cancel();
    _thumbnailCoordinator.dispose();
    _statusTimer?.cancel();
    _transitionMonitorTimer?.cancel();
    _switcherStateSubscription?.cancel();
    _cameraSubscription?.cancel();
    _programOutputActions.dispose();
    final activeSources = _receivers.keys.toList(growable: false);
    _receiveSession.dispose();
    for (final sourceName in activeSources) {
      widget.controller.setNdiInputOnline(sourceName, false);
    }
    super.dispose();
  }

  void _updateTransitionMonitorTimer() {
    final transitioning =
        widget.controller.snapshotSwitcherState().transition == 'mix';
    if (transitioning && _transitionMonitorTimer == null) {
      _transitionMonitorTimer = Timer.periodic(
        const Duration(milliseconds: 33),
        (_) {
          if (mounted) setState(() {});
        },
      );
    } else if (!transitioning) {
      _transitionMonitorTimer?.cancel();
      _transitionMonitorTimer = null;
    }
  }

  Future<void> _refreshSources() async {
    if (!_sdkAvailable || _loadingSources) return;
    _loadingSources = true;
    try {
      final result = await _sourceDiscoverySession.refresh();
      if (!mounted) return;
      result.fold(
        success: (sources) {
          setState(() {
            _sources = sources;
            final selectedName = _selectedSource?.name;
            if (selectedName != null &&
                !sources.any((source) => source.name == selectedName) &&
                !_receivers.containsKey(selectedName)) {
              _selectedSource = null;
            }
            _error = null;
          });
          unawaited(_restoreSwitcherConfiguration());
        },
        failure: (failure) => setState(() => _error = failure.message),
      );
    } finally {
      _loadingSources = false;
    }
  }

  Future<void> _selectSource(NdiSource source) async {
    if (_selectedSource?.name == source.name &&
        widget.controller.previewCameraId == _inputId(source.name)) {
      return;
    }
    setState(() => _selectedSource = source);
    if (!_receivers.containsKey(source.name)) {
      await _startReceiveSource(source);
    }
    if (mounted && _receivers.containsKey(source.name)) {
      _selectSwitcherInput(source.name);
    }
  }

  Future<void> _startReceiveSource(NdiSource source) async {
    if (_receivers.containsKey(source.name) || _startingReceiver) return;
    setState(() {
      _startingReceiver = true;
      _error = null;
    });
    try {
      final startResult = await _receiveSession.startReceive(source.name);
      final failure = startResult.fold<ZynkoFailure?>(
        success: (_) => null,
        failure: (failure) => failure,
      );
      if (failure != null) {
        if (failure.code != 'ndi.receiver_start_cancelled' && mounted) {
          setState(() => _error = failure.message);
        }
        return;
      }
      if (!mounted) {
        _receiveSession.stopReceive(source.name);
        return;
      }
      setState(() {});
      widget.controller.setNdiInputOnline(source.name, false);
      _mapCameraTallySource(source.name);
      _audioSession.initializeInput(source.name);
      _thumbnailCoordinator.start();
      _statusTimer ??= Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => _refreshStatuses(),
      );
      _refreshStatuses();
      unawaited(_thumbnailCoordinator.poll());
    } catch (error, stackTrace) {
      _receiveErrorReporter.report(
        event: 'ndi.receiver_setup_failed',
        message: 'Could not finish preparing the NDI receiver.',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      if (mounted) setState(() => _startingReceiver = false);
    }
  }

  void _mapCameraTallySource(String sourceName) {
    if (widget.controller.mappedCameraIdForNdiSource(sourceName) != null) {
      return;
    }
    final cameraId = resolveNdiSourceCameraId(
      sourceName,
      widget.controller.cameraList,
    );
    if (cameraId != null) {
      widget.controller.mapNdiInputToCamera(sourceName, cameraId);
    }
  }

  Future<void> _restoreSwitcherConfiguration() async {
    if (!_sdkAvailable || !mounted || _restoringInputs) return;
    _restoringInputs = true;
    try {
      final switcher = widget.controller.snapshotSwitcherState();
      final activeInputIds = <String?>[
        switcher.previewCameraId,
        switcher.programCameraId,
        switcher.transitionFromCameraId,
        switcher.transitionToCameraId,
      ];
      final activeSourceNames = <String>{
        ...widget.controller.rememberedNdiSourceNames,
        ...activeInputIds
            .whereType<String>()
            .map(widget.controller.ndiSourceNameForInput)
            .whereType<String>(),
      };

      for (final sourceName in activeSourceNames.take(
        _receiveSession.maxReceivers,
      )) {
        if (!mounted) return;
        if (!_receivers.containsKey(sourceName)) {
          await _startReceiveSource(NdiSource(name: sourceName));
        }
      }

      final staleSources = _receivers.keys
          .where((sourceName) => !activeSourceNames.contains(sourceName))
          .toList(growable: false);
      for (final sourceName in staleSources) {
        _stopReceiveSource(sourceName);
      }

      final programSource = _programSourceName;
      if (mounted &&
          widget.controller.programOutputRequested &&
          !_programOutputActive &&
          programSource != null &&
          _receivers.containsKey(programSource)) {
        _startProgramOutput();
      }
    } finally {
      _restoringInputs = false;
    }
  }

  void _stopReceiveSource(String sourceName) {
    final trackedHandle = _receivers[sourceName];
    if (trackedHandle != null && _autoTracked.remove(sourceName)) {
      // The receiver is going away; drop its tracker so the handle is clean.
      const NativeAutoTrackPlatform().disable(trackedHandle);
    }
    _receiveSession
        .stopReceive(sourceName)
        .fold(
          success: (stopped) {
            if (!stopped) return;
            _thumbnailCoordinator.removeSource(sourceName);
            widget.controller.setNdiInputOnline(sourceName, false);
          },
          failure: (failure) {
            if (mounted) setState(() => _error = failure.message);
          },
        );
  }

  void _refreshStatuses() {
    if (!mounted) return;
    final snapshot = _receiveSession.refreshStatuses();
    _error = snapshot.error ?? _error;
    for (final entry in snapshot.statuses.entries) {
      widget.controller.setNdiInputOnline(entry.key, entry.value.connected);
      widget.controller.setNdiInputDiagnostics(entry.key, entry.value);
    }
    _thumbnailCoordinator.removeDisconnected(snapshot.disconnectedSources);
    setState(() {});
  }

  void _startProgramOutput() => _programOutputActions.start();

  void _stopProgramOutput({bool updateState = true, bool clearIntent = true}) =>
      _programOutputActions.stop(
        updateState: updateState,
        clearIntent: clearIntent,
      );

  String _inputId(String sourceName) => HubController.ndiInputId(sourceName);

  void _selectSwitcherInput(String sourceName) {
    _selectedSource = _sources.firstWhere(
      (source) => source.name == sourceName,
      orElse: () => NdiSource(name: sourceName),
    );
    widget.controller.selectSwitcherInput(_inputId(sourceName));
    setState(() {});
  }

  void _removeInput(String sourceName) {
    _stopReceiveSource(sourceName);
    widget.controller.removeNdiInput(sourceName);
    if (_selectedSource?.name == sourceName) _selectedSource = null;
    if (mounted) setState(() {});
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$sourceName removed from Inputs')));
  }

  Future<void> _showAddInputDialog() async {
    final wasScanning = widget.controller.isScanning;
    if (!wasScanning) unawaited(widget.controller.startDiscovery());
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AddInputDialog(
        controller: widget.controller,
        onOpenCameraSettings: widget.onOpenCameraSettings,
        onAddNdiSource: (source) async {
          await _selectSource(source);
          if (dialogContext.mounted) Navigator.of(dialogContext).pop();
        },
      ),
    );
    if (!wasScanning) unawaited(widget.controller.stopDiscovery());
  }

  bool get _previewCanTransition {
    final preview = widget.controller.previewCameraId;
    return preview != null &&
        preview != widget.controller.programCameraId &&
        widget.controller.canCutToProgram(preview);
  }

  Future<void> _openLocalProgramMonitor() async {
    if (!_programOutputActive) return;
    final result = await _programMonitorSession.open();
    result.fold(
      success: (_) {},
      failure: (failure) =>
          mounted ? setState(() => _error = failure.message) : null,
    );
  }

  Future<void> _showAudioMixer() async {
    await showNdiAudioMixerDialog(
      context: context,
      session: _audioSession,
      sourceNames: _receivers.keys.toList(growable: false),
    );
  }

  Widget _monitor({
    required String label,
    required String? sourceName,
    required Color accent,
    String? transitionFromName,
    String? transitionToName,
    double transitionProgress = 0,
  }) => NdiSourceMonitor(
    label: label,
    sourceName: sourceName,
    accent: accent,
    image: _thumbnails[sourceName],
    status: _statuses[sourceName],
    transitionFromName: transitionFromName,
    transitionFromImage: _thumbnails[transitionFromName],
    transitionToName: transitionToName,
    transitionToImage: _thumbnails[transitionToName],
    transitionProgress: transitionProgress,
    onClear: widget.controller.clearProgram,
  );

  Widget _sourceTile(NdiSource source) {
    final name = source.name;
    final inputId = _inputId(name);
    final isProgram = _programSourceName == name;
    final isPreview = widget.controller.previewCameraId == inputId;
    final status = _statuses[name];
    final canTake = status?.connected == true && !isProgram;
    return NdiSourceTile(
      displayName: name,
      isProgram: isProgram,
      isPreview: isPreview,
      image: _thumbnails[name],
      status: status,
      framesPerSecond: _receiveFps[name] ?? 0,
      onRemove: () => _removeInput(name),
      onPreview: () => unawaited(_selectSource(source)),
      autoTracking: _autoTracked.contains(name),
      onAutoTrack: _receivers.containsKey(name)
          ? () => unawaited(_openAutoTrack(name))
          : null,
      onTake: canTake
          ? () => widget.controller.mixToProgram(
              previewCamera: inputId,
              durationMs: widget.controller.transitionDurationMs,
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final previewName =
        _selectedSource?.name ??
        widget.controller.ndiSourceNameForInput(
          widget.controller.previewCameraId ?? '',
        );
    final programName = _programSourceName;
    final switcher = widget.controller.snapshotSwitcherState();
    final transitionFromName = switcher.transitionFromCameraId == null
        ? null
        : widget.controller.ndiSourceNameForInput(
            switcher.transitionFromCameraId!,
          );
    final transitionToName = switcher.transitionToCameraId == null
        ? null
        : widget.controller.ndiSourceNameForInput(
            switcher.transitionToCameraId!,
          );
    final outputReady =
        programName != null && _receivers.containsKey(programName);
    final sources = <NdiSource>[
      for (final name in widget.controller.rememberedNdiSourceNames)
        _sources.firstWhere(
          (source) => source.name == name,
          orElse: () => NdiSource(name: name),
        ),
    ];

    return NdiSwitcherDashboard(
      sources: sources,
      previewMonitor: _monitor(
        label: 'PREVIEW',
        sourceName: previewName,
        accent: const Color(0xFF4DDD9D),
      ),
      programMonitor: _monitor(
        label: 'PROGRAM',
        sourceName: programName,
        accent: const Color(0xFFFF514A),
        transitionFromName: switcher.transition == 'mix'
            ? transitionFromName
            : null,
        transitionToName: switcher.transition == 'mix'
            ? transitionToName
            : null,
        transitionProgress: switcher.transitionProgress,
      ),
      programOutputActive: _programOutputActive,
      transitionInProgress: switcher.transition == 'mix',
      outputReady: outputReady,
      sdkAvailable: _sdkAvailable,
      hasError: _error != null,
      onAddInput: () => unawaited(_showAddInputDialog()),
      onShowAudioMixer: () => unawaited(_showAudioMixer()),
      onOpenLocalProgramMonitor: () => unawaited(_openLocalProgramMonitor()),
      onToggleProgramOutput: () {
        if (_programOutputActive) {
          _stopProgramOutput();
        } else {
          _startProgramOutput();
        }
      },
      onMixToProgram: _previewCanTransition
          ? () => widget.controller.mixToProgram(
              previewCamera: widget.controller.previewCameraId!,
              durationMs: widget.controller.transitionDurationMs,
            )
          : null,
      sourceTileBuilder: _sourceTile,
    );
  }
}
