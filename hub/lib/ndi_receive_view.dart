import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:zynko_core/zynko_core.dart';

import 'hub_controller.dart';

Uint8List? _encodeControllerJpeg(Map<String, Object> input) {
  final data = input['data'] as Uint8List;
  final image = img.Image.fromBytes(
    width: input['width'] as int,
    height: input['height'] as int,
    bytes: data.buffer,
    bytesOffset: data.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );
  for (final quality in [55, 45, 35, 25]) {
    final jpeg = Uint8List.fromList(img.encodeJpg(image, quality: quality));
    if (jpeg.length <= 15 * 1024) return jpeg;
  }
  return null;
}

/// Linux prototype for discovering NDI sources and monitoring up to five
/// simultaneous receivers. Frames stay native in Rust until they are scaled
/// for the Flutter multiview.
class NdiReceiveView extends StatefulWidget {
  const NdiReceiveView({super.key, required this.controller});

  final HubController controller;

  @override
  State<NdiReceiveView> createState() => _NdiReceiveViewState();
}

class _NdiReceiveViewState extends State<NdiReceiveView> {
  static const _maxReceivers = 5;

  List<NdiSource> _sources = const [];
  NdiSource? _selectedSource;
  final Map<String, BigInt> _receivers = {};
  final Map<String, NdiReceiveStatus> _statuses = {};
  final Map<String, BigInt> _lastThumbnailFrames = {};
  final Map<String, ui.Image> _thumbnails = {};
  NdiProgramOutputStatus? _programOutputStatus;
  Timer? _programOutputTimer;
  StreamSubscription<Map<String, dynamic>>? _switcherStateSubscription;
  StreamSubscription<List<HubCamera>>? _cameraSubscription;
  bool _programOutputActive = false;
  bool _restoringInputs = false;
  bool _sendingProgramFrame = false;
  int _programDelayMs = 100;
  final Map<String, double> _audioGains = {};
  final Map<String, int> _audioDelays = {};
  final Set<String> _mutedInputs = {};
  double _masterAudioGain = 1;
  bool _masterAudioMuted = false;

  String? get _programSourceName {
    final inputId = widget.controller.programCameraId;
    return inputId == null
        ? null
        : widget.controller.ndiSourceNameForInput(inputId);
  }

  Timer? _discoveryTimer;
  Timer? _thumbnailTimer;
  Timer? _controllerThumbnailTimer;
  Timer? _statusTimer;
  bool _sdkAvailable = false;
  bool _loadingSources = false;
  bool _startingReceiver = false;
  bool _pollingThumbnails = false;
  bool _sendingControllerThumbnails = false;
  String? _error;

  bool get _selectedIsReceiving =>
      _selectedSource != null && _receivers.containsKey(_selectedSource!.name);

  @override
  void initState() {
    super.initState();
    _masterAudioGain = widget.controller.programMasterAudioGain;
    _masterAudioMuted = widget.controller.programMasterAudioMuted;
    _switcherStateSubscription = widget.controller.switcherState.listen((_) {
      if (!mounted) return;
      if (_programOutputActive && _programSourceName == null) {
        _stopProgramOutput(updateState: false);
      }
      unawaited(_restoreSwitcherConfiguration());
      setState(() {});
    });
    _cameraSubscription = widget.controller.cameras.listen((_) {
      if (mounted) setState(() {});
    });
    _sdkAvailable = ndiSdkAvailable();
    if (_sdkAvailable) {
      unawaited(_refreshSources());
      unawaited(_restoreSwitcherConfiguration());
      _discoveryTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => unawaited(_refreshSources()),
      );
    } else {
      _error = ndiSdkError() ?? 'NDI SDK is not available on this platform';
    }
  }

  @override
  void dispose() {
    _discoveryTimer?.cancel();
    _thumbnailTimer?.cancel();
    _controllerThumbnailTimer?.cancel();
    _statusTimer?.cancel();
    _programOutputTimer?.cancel();
    _switcherStateSubscription?.cancel();
    _cameraSubscription?.cancel();
    if (_programOutputActive) {
      widget.controller.setProgramOutputRequested(true);
      try {
        ndiStopProgramOutput();
      } catch (_) {}
      _programOutputActive = false;
    }
    for (final handle in _receivers.values) {
      ndiStopReceive(handle: handle);
    }
    for (final sourceName in _receivers.keys) {
      widget.controller.setNdiInputOnline(sourceName, false);
    }
    for (final image in _thumbnails.values) {
      image.dispose();
    }
    super.dispose();
  }

  Future<void> _refreshSources() async {
    if (!_sdkAvailable || _loadingSources) return;
    _loadingSources = true;
    try {
      final sources = await ndiListSources(timeoutMs: 100);
      if (!mounted) return;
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
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      _loadingSources = false;
    }
  }

  void _selectSource(NdiSource source) {
    if (_selectedSource?.name == source.name) return;
    if (_receivers.containsKey(source.name)) {
      _selectSwitcherInput(source.name);
    } else {
      setState(() => _selectedSource = source);
    }
  }

  Future<void> _startReceive() async {
    final source = _selectedSource;
    if (source == null) return;
    await _startReceiveSource(source);
  }

  Future<void> _startReceiveSource(NdiSource source) async {
    if (_receivers.containsKey(source.name) || _startingReceiver) return;
    if (_receivers.length >= _maxReceivers) {
      setState(
        () => _error =
            'The prototype supports up to $_maxReceivers active inputs.',
      );
      return;
    }
    setState(() {
      _startingReceiver = true;
      _error = null;
    });
    try {
      final handle = await ndiStartReceive(sourceName: source.name);
      if (!mounted) {
        ndiStopReceive(handle: handle);
        return;
      }
      setState(() => _receivers[source.name] = handle);
      widget.controller.setNdiInputOnline(source.name, false);
      _audioGains.putIfAbsent(
        source.name,
        () => widget.controller.ndiInputAudioGain(source.name),
      );
      _audioDelays.putIfAbsent(
        source.name,
        () => widget.controller.ndiInputAudioDelayMs(source.name),
      );
      if (widget.controller.ndiInputAudioMuted(source.name)) {
        _mutedInputs.add(source.name);
      }
      _applyAudioControl(source.name);
      _thumbnailTimer ??= Timer.periodic(
        const Duration(milliseconds: 300),
        (_) => unawaited(_pollThumbnails()),
      );
      _controllerThumbnailTimer ??= Timer.periodic(
        const Duration(milliseconds: 150),
        (_) => unawaited(_sendControllerThumbnails()),
      );
      _statusTimer ??= Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _refreshStatuses(),
      );
      _refreshStatuses();
      unawaited(_pollThumbnails());
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _startingReceiver = false);
    }
  }

  Future<void> _restoreSwitcherConfiguration() async {
    if (!_sdkAvailable || !mounted || _restoringInputs) return;
    _restoringInputs = true;
    try {
      for (final sourceName in widget.controller.rememberedNdiSourceNames.take(
        _maxReceivers,
      )) {
        if (!mounted) return;
        if (!_receivers.containsKey(sourceName)) {
          await _startReceiveSource(NdiSource(name: sourceName));
        }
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

  void _refreshStatuses() {
    if (!mounted) return;
    final updated = <String, NdiReceiveStatus>{};
    for (final entry in _receivers.entries) {
      try {
        updated[entry.key] = ndiReceiveStatus(handle: entry.value);
        widget.controller.setNdiInputOnline(
          entry.key,
          updated[entry.key]!.connected,
        );
        widget.controller.setNdiInputDiagnostics(
          entry.key,
          updated[entry.key]!,
        );
      } catch (error) {
        _error = error.toString();
      }
    }
    setState(() {
      _statuses
        ..clear()
        ..addAll(updated);
    });
  }

  Future<ui.Image> _decodeFrame(NdiVideoFrame frame) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(frame.data);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: frame.width,
      height: frame.height,
      pixelFormat: ui.PixelFormat.bgra8888,
      rowBytes: frame.width * 4,
    );
    final codec = await descriptor.instantiateCodec();
    final decoded = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return decoded.image;
  }

  Future<void> _pollThumbnails() async {
    if (_pollingThumbnails || !mounted || _receivers.isEmpty) return;
    _pollingThumbnails = true;
    try {
      final entries = Map<String, BigInt>.from(_receivers);
      for (final entry in entries.entries) {
        if (!mounted || _receivers[entry.key] != entry.value) continue;
        final frame = await ndiLatestThumbnail(
          handle: entry.value,
          maxWidth: 480,
          maxHeight: 270,
        );
        if (!mounted || _receivers[entry.key] != entry.value || frame == null) {
          continue;
        }
        if (_lastThumbnailFrames[entry.key] == frame.frameNumber) continue;
        _lastThumbnailFrames[entry.key] = frame.frameNumber;
        final image = await _decodeFrame(frame);
        if (!mounted || _receivers[entry.key] != entry.value) {
          image.dispose();
          continue;
        }
        final previous = _thumbnails[entry.key];
        setState(() => _thumbnails[entry.key] = image);
        previous?.dispose();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      _pollingThumbnails = false;
    }
  }

  Future<void> _sendControllerThumbnails() async {
    if (!mounted ||
        _controllerThumbnailTimer == null ||
        _sendingControllerThumbnails ||
        _receivers.isEmpty ||
        widget.controller.controllerServerInfo == null) {
      return;
    }
    _sendingControllerThumbnails = true;
    try {
      final entries = Map<String, BigInt>.from(_receivers);
      for (final entry in entries.entries) {
        if (!mounted || _receivers[entry.key] != entry.value) continue;
        final frame = await ndiLatestThumbnail(
          handle: entry.value,
          maxWidth: 320,
          maxHeight: 180,
        );
        if (!mounted || frame == null || _receivers[entry.key] != entry.value) {
          continue;
        }
        final jpeg = await compute(_encodeControllerJpeg, {
          'data': frame.data,
          'width': frame.width,
          'height': frame.height,
        });
        if (jpeg == null || !mounted || _receivers[entry.key] != entry.value) {
          continue;
        }
        await broadcastControllerThumbnail(
          inputId: _inputId(entry.key),
          width: frame.width,
          height: frame.height,
          jpegBytes: jpeg,
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Controller thumbnail: $error');
    } finally {
      _sendingControllerThumbnails = false;
    }
  }

  void _takeSelectedToProgram() {
    final name = _selectedSource?.name;
    if (name == null || !_receivers.containsKey(name)) return;
    _selectSwitcherInput(name);
  }

  void _applyAudioControl(String sourceName) {
    final handle = _receivers[sourceName];
    if (handle == null) return;
    try {
      ndiSetAudioControl(
        handle: handle,
        gain: _audioGains[sourceName] ?? 1,
        muted: _mutedInputs.contains(sourceName),
        delayMs: _audioDelays[sourceName] ?? 0,
      );
    } catch (error) {
      if (mounted) setState(() => _error = 'Audio control: $error');
    }
  }

  void _setInputAudioGain(String sourceName, double gain) {
    setState(() => _audioGains[sourceName] = gain);
    widget.controller.setNdiInputAudioControl(
      sourceName,
      gain: gain,
      muted: _mutedInputs.contains(sourceName),
      delayMs: _audioDelays[sourceName] ?? 0,
    );
    _applyAudioControl(sourceName);
  }

  void _toggleInputMute(String sourceName) {
    setState(() {
      if (!_mutedInputs.add(sourceName)) _mutedInputs.remove(sourceName);
    });
    widget.controller.setNdiInputAudioControl(
      sourceName,
      gain: _audioGains[sourceName] ?? 1,
      muted: _mutedInputs.contains(sourceName),
      delayMs: _audioDelays[sourceName] ?? 0,
    );
    _applyAudioControl(sourceName);
  }

  void _setInputAudioDelay(String sourceName, int delayMs) {
    setState(() => _audioDelays[sourceName] = delayMs);
    widget.controller.setNdiInputAudioControl(
      sourceName,
      gain: _audioGains[sourceName] ?? 1,
      muted: _mutedInputs.contains(sourceName),
      delayMs: delayMs,
    );
    _applyAudioControl(sourceName);
  }

  void _setMasterAudio({double? gain, bool? muted}) {
    if (gain != null) _masterAudioGain = gain;
    if (muted != null) _masterAudioMuted = muted;
    widget.controller.setProgramMasterAudio(
      gain: _masterAudioGain,
      muted: _masterAudioMuted,
    );
    try {
      ndiSetProgramOutputAudio(
        gain: widget.controller.programMasterAudioGain,
        muted: widget.controller.programMasterAudioMuted,
      );
    } catch (error) {
      if (mounted) setState(() => _error = 'Master audio control: $error');
    }
    if (mounted) setState(() {});
  }

  void _startProgramOutput() {
    if (_programOutputActive ||
        _programSourceName == null ||
        !_receivers.containsKey(_programSourceName)) {
      return;
    }
    try {
      ndiStartProgramOutput(
        sourceName: widget.controller.programOutputName,
        width: 1920,
        height: 1080,
        frameRateN: 30,
        frameRateD: 1,
      );
      ndiSetProgramOutputAudio(
        gain: _masterAudioGain,
        muted: _masterAudioMuted,
      );
      setState(() {
        _programOutputActive = true;
        _programOutputStatus = null;
        _error = null;
      });
      widget.controller.setProgramOutputRequested(true);
      _programOutputTimer = Timer.periodic(
        const Duration(milliseconds: 8),
        (_) => unawaited(_sendProgramTick()),
      );
      unawaited(_sendProgramTick());
    } catch (error) {
      setState(() => _error = error.toString());
    }
  }

  Future<void> _sendProgramTick() async {
    if (!mounted ||
        !_programOutputActive ||
        _sendingProgramFrame ||
        _programSourceName == null) {
      return;
    }
    final switcher = widget.controller.snapshotSwitcherState();
    final programName = switcher.programCameraId == null
        ? null
        : widget.controller.ndiSourceNameForInput(switcher.programCameraId!);
    final handle = programName == null ? null : _receivers[programName];
    if (handle == null) return;
    final audioInputId = widget.controller.programAudioInputId;
    final audioSourceName = audioInputId == null
        ? null
        : widget.controller.ndiSourceNameForInput(audioInputId);
    final audioHandle = audioSourceName == null
        ? null
        : _receivers[audioSourceName];
    _sendingProgramFrame = true;
    try {
      final tick = ndiNextProgramTick(frameRateN: 30, frameRateD: 1);
      if (tick == null) return;
      NdiProgramOutputStatus? status;
      final transitionFrom = switcher.transitionFromCameraId;
      final transitionTo = switcher.transitionToCameraId;
      final transitionFromName = transitionFrom == null
          ? null
          : widget.controller.ndiSourceNameForInput(transitionFrom);
      final transitionToName = transitionTo == null
          ? null
          : widget.controller.ndiSourceNameForInput(transitionTo);
      final fromHandle = transitionFromName == null
          ? null
          : _receivers[transitionFromName];
      final toHandle = transitionToName == null
          ? null
          : _receivers[transitionToName];
      if (switcher.transition == 'mix' &&
          fromHandle != null &&
          toHandle != null) {
        status = await ndiSendProgramTransitionFrame(
          outgoingHandle: fromHandle,
          incomingHandle: toHandle,
          audioHandle: audioHandle,
          audioFollowsVideo: widget.controller.audioFollowsVideo,
          clockId: tick.clockId,
          frameIndex: tick.frameIndex,
          targetDelayMs: _programDelayMs,
          mixProgress: switcher.transitionProgress,
        );
      } else {
        status = await ndiSendProgramOutputFrame(
          handle: handle,
          audioHandle: audioHandle,
          audioFollowsVideo: widget.controller.audioFollowsVideo,
          clockId: tick.clockId,
          frameIndex: tick.frameIndex,
          targetDelayMs: _programDelayMs,
          fadeBlackAmount: switcher.fadeBlackAmount,
        );
      }
      if (mounted && status != null) {
        setState(() => _programOutputStatus = status);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Program output stopped: $error');
        _stopProgramOutput(updateState: false);
        setState(() => _programOutputActive = false);
      }
    } finally {
      _sendingProgramFrame = false;
    }
  }

  void _stopProgramOutput({bool updateState = true, bool clearIntent = true}) {
    _programOutputTimer?.cancel();
    _programOutputTimer = null;
    if (_programOutputActive) {
      try {
        ndiStopProgramOutput();
      } catch (error) {
        _error = error.toString();
      }
    }
    _programOutputActive = false;
    _programOutputStatus = null;
    if (clearIntent) widget.controller.setProgramOutputRequested(false);
    if (updateState && mounted) setState(() {});
  }

  void _stopReceive() {
    final sourceName = _selectedSource?.name;
    if (sourceName != null) _stopSource(sourceName);
  }

  void _stopSource(String sourceName) {
    final handle = _receivers.remove(sourceName);
    if (handle == null) return;
    if (_programSourceName == sourceName) {
      if (_programOutputActive) _stopProgramOutput(updateState: false);
    }
    widget.controller.removeNdiInput(sourceName);
    ndiStopReceive(handle: handle);
    _statuses.remove(sourceName);
    _lastThumbnailFrames.remove(sourceName);
    _thumbnails.remove(sourceName)?.dispose();
    _audioGains.remove(sourceName);
    _audioDelays.remove(sourceName);
    _mutedInputs.remove(sourceName);
    if (_receivers.isEmpty) {
      _thumbnailTimer?.cancel();
      _controllerThumbnailTimer?.cancel();
      _statusTimer?.cancel();
      _thumbnailTimer = null;
      _controllerThumbnailTimer = null;
      _statusTimer = null;
    }
    if (mounted) setState(() {});
  }

  String _inputId(String sourceName) => HubController.ndiInputId(sourceName);

  void _selectSwitcherInput(String sourceName) {
    _selectedSource = _sources.firstWhere(
      (source) => source.name == sourceName,
      orElse: () => NdiSource(name: sourceName),
    );
    widget.controller.selectSwitcherInput(_inputId(sourceName));
    setState(() => _programOutputStatus = null);
  }

  bool get _previewCanTransition {
    final preview = widget.controller.previewCameraId;
    return preview != null &&
        preview != widget.controller.programCameraId &&
        widget.controller.canCutToProgram(preview);
  }

  @override
  Widget build(BuildContext context) {
    final selectedName = _selectedSource?.name;
    final selectedStatus = selectedName == null
        ? null
        : _statuses[selectedName];
    final listedNames = _sources.map((source) => source.name).toSet();
    final displayedSources = [
      ..._sources,
      for (final name in _receivers.keys)
        if (!listedNames.contains(name)) NdiSource(name: name),
    ];
    final activeNames = _receivers.keys.toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'NDI source multiview',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            Chip(
              label: Text('Active inputs: ${_receivers.length}/$_maxReceivers'),
            ),
            IconButton(
              tooltip: 'Refresh NDI sources',
              onPressed: _sdkAvailable && !_loadingSources
                  ? () => unawaited(_refreshSources())
                  : null,
              icon: _loadingSources
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              style: const TextStyle(color: Colors.orangeAccent),
            ),
          ),
        if (selectedStatus != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              children: [
                Chip(
                  avatar: Icon(
                    selectedStatus.connected ? Icons.wifi : Icons.wifi_off,
                    size: 18,
                  ),
                  label: Text(
                    selectedStatus.connected
                        ? 'Connected'
                        : 'Waiting for frames',
                  ),
                ),
                if (selectedStatus.width > 0 && selectedStatus.height > 0)
                  Chip(
                    label: Text(
                      '${selectedStatus.width}×${selectedStatus.height}',
                    ),
                  ),
                if (selectedStatus.frameRateN > 0)
                  Chip(
                    label: Text(
                      '${(selectedStatus.frameRateN / selectedStatus.frameRateD).toStringAsFixed(2)} fps',
                    ),
                  ),
                Chip(label: Text('${selectedStatus.framesReceived} frames')),
                Chip(
                  avatar: const Icon(Icons.graphic_eq, size: 18),
                  label: Text(
                    selectedStatus.audioConnected
                        ? 'Audio ${selectedStatus.audioPeak.toStringAsFixed(2)}'
                        : 'No audio',
                  ),
                ),
              ],
            ),
          ),
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 220,
                      child: Text(
                        _programOutputActive
                            ? 'NDI: ${widget.controller.programOutputName} • '
                                  '$_programDelayMs ms buffer'
                            : 'Program input: ${_programSourceName ?? 'none'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          selectedName != null &&
                              _receivers.containsKey(selectedName) &&
                              !widget.controller.switcherActionsBlocked
                          ? _takeSelectedToProgram
                          : null,
                      icon: const Icon(Icons.input),
                      label: const Text('Select input'),
                    ),
                    if (selectedName != null)
                      DropdownButton<String>(
                        value:
                            widget.controller.mappedCameraIdForNdiSource(
                              selectedName,
                            ) ??
                            '',
                        hint: const Text('Map camera'),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('No camera mapping'),
                          ),
                          for (final camera in widget.controller.cameraList)
                            DropdownMenuItem(
                              value: camera.cameraId,
                              child: Text(camera.name),
                            ),
                        ],
                        onChanged: (value) {
                          widget.controller.mapNdiInputToCamera(
                            selectedName,
                            value == null || value.isEmpty ? null : value,
                          );
                        },
                      ),
                    for (final mode in ['direct', 'preview', 'mix'])
                      ChoiceChip(
                        label: Text(mode[0].toUpperCase() + mode.substring(1)),
                        selected: widget.controller.switcherMode == mode,
                        onSelected: widget.controller.switcherActionsBlocked
                            ? null
                            : (_) => widget.controller.setSwitcherMode(mode),
                      ),
                    OutlinedButton(
                      onPressed:
                          _previewCanTransition &&
                              !widget.controller.switcherActionsBlocked
                          ? () => widget.controller.cutToProgram()
                          : null,
                      child: const Text('CUT'),
                    ),
                    OutlinedButton(
                      onPressed:
                          _previewCanTransition &&
                              !widget.controller.switcherActionsBlocked &&
                              widget.controller.switcherTransition != 'mix'
                          ? () => widget.controller.mixToProgram(
                              durationMs:
                                  widget.controller.transitionDurationMs,
                            )
                          : null,
                      child: const Text('MIX'),
                    ),
                    if (_programOutputActive)
                      OutlinedButton.icon(
                        onPressed: () => _stopProgramOutput(),
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop output'),
                      )
                    else
                      FilledButton.icon(
                        onPressed:
                            _programSourceName != null &&
                                _receivers.containsKey(_programSourceName)
                            ? _startProgramOutput
                            : null,
                        icon: const Icon(Icons.live_tv),
                        label: const Text('Start 1080p30 NDI'),
                      ),
                  ],
                ),
                if (_programOutputActive) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Playout delay'),
                      SizedBox(
                        width: 220,
                        child: Slider(
                          min: 0,
                          max: 500,
                          divisions: 50,
                          value: _programDelayMs.toDouble(),
                          label: '$_programDelayMs ms',
                          onChanged: (value) =>
                              setState(() => _programDelayMs = value.round()),
                        ),
                      ),
                      Text('$_programDelayMs ms'),
                      if (_programOutputStatus != null) ...[
                        Chip(
                          avatar: Icon(
                            _programOutputStatus!.signalLost
                                ? Icons.warning_amber
                                : _programOutputStatus!.heldLastFrame
                                ? Icons.pause_circle_outline
                                : Icons.check_circle_outline,
                            size: 18,
                          ),
                          label: Text(
                            _programOutputStatus!.signalLost
                                ? 'NO SIGNAL'
                                : _programOutputStatus!.heldLastFrame
                                ? 'Holding last frame • '
                                      '${_programOutputStatus!.inputFrameAgeMs} ms'
                                : '${_programOutputStatus!.framesSent} frames • '
                                      '${_programOutputStatus!.inputFrameAgeMs} ms • '
                                      'audio ${_programOutputStatus!.audioPeak.toStringAsFixed(2)}',
                          ),
                        ),
                      ],
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Master audio'),
                      SizedBox(
                        width: 140,
                        child: Slider(
                          min: 0,
                          max: 2,
                          divisions: 20,
                          value: _masterAudioGain,
                          label: _masterAudioGain.toStringAsFixed(1),
                          onChanged: (value) => _setMasterAudio(gain: value),
                        ),
                      ),
                      IconButton(
                        tooltip: _masterAudioMuted
                            ? 'Unmute master audio'
                            : 'Mute master audio',
                        onPressed: () =>
                            _setMasterAudio(muted: !_masterAudioMuted),
                        icon: Icon(
                          _masterAudioMuted
                              ? Icons.volume_off
                              : Icons.volume_up,
                        ),
                      ),
                      ChoiceChip(
                        label: const Text('AFV'),
                        selected: widget.controller.audioFollowsVideo,
                        onSelected: widget.controller.switcherActionsBlocked
                            ? null
                            : (_) => widget.controller.setProgramAudioSource(
                                followsVideo: true,
                              ),
                      ),
                      DropdownButton<String>(
                        value: widget.controller.audioFollowsVideo
                            ? 'afv'
                            : widget.controller.programAudioInputId ?? 'afv',
                        items: [
                          const DropdownMenuItem(
                            value: 'afv',
                            child: Text('Audio follows video'),
                          ),
                          for (final name in _receivers.keys)
                            DropdownMenuItem(
                              value: _inputId(name),
                              child: Text(name),
                            ),
                          if (!widget.controller.audioFollowsVideo &&
                              widget.controller.programAudioInputId != null &&
                              !_receivers.containsKey(
                                widget.controller.ndiSourceNameForInput(
                                  widget.controller.programAudioInputId!,
                                ),
                              ))
                            DropdownMenuItem(
                              value: widget.controller.programAudioInputId!,
                              child: const Text('Offline audio input'),
                            ),
                        ],
                        onChanged: widget.controller.switcherActionsBlocked
                            ? null
                            : (value) {
                                if (value == null || value == 'afv') {
                                  widget.controller.setProgramAudioSource(
                                    followsVideo: true,
                                  );
                                } else {
                                  widget.controller.setProgramAudioSource(
                                    followsVideo: false,
                                    inputId: value,
                                  );
                                }
                              },
                      ),
                      if (_programSourceName != null) ...[
                        const Text('Program input'),
                        SizedBox(
                          width: 140,
                          child: Slider(
                            min: 0,
                            max: 2,
                            divisions: 20,
                            value: _audioGains[_programSourceName!] ?? 1,
                            label: (_audioGains[_programSourceName!] ?? 1)
                                .toStringAsFixed(1),
                            onChanged: (value) =>
                                _setInputAudioGain(_programSourceName!, value),
                          ),
                        ),
                        IconButton(
                          tooltip: _mutedInputs.contains(_programSourceName)
                              ? 'Unmute program input'
                              : 'Mute program input',
                          onPressed: () =>
                              _toggleInputMute(_programSourceName!),
                          icon: Icon(
                            _mutedInputs.contains(_programSourceName)
                                ? Icons.volume_off
                                : Icons.volume_up,
                          ),
                        ),
                        const Text('Input delay'),
                        SizedBox(
                          width: 140,
                          child: Slider(
                            min: -500,
                            max: 500,
                            divisions: 100,
                            value: (_audioDelays[_programSourceName!] ?? 0)
                                .toDouble(),
                            label:
                                '${_audioDelays[_programSourceName!] ?? 0} ms',
                            onChanged: (value) => _setInputAudioDelay(
                              _programSourceName!,
                              value.round(),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (widget.controller.switcherTransition == 'ftb')
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(
                          'ndi-ftb-${widget.controller.fadeToBlackActive}-'
                          '${widget.controller.transitionDurationMs}',
                        ),
                        tween: Tween(
                          begin: widget.controller.fadeBlackAmount,
                          end: widget.controller.fadeToBlackActive ? 1 : 0,
                        ),
                        duration: Duration(
                          milliseconds: widget.controller.transitionDurationMs
                              .round(),
                        ),
                        builder: (context, amount, _) => Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              widget.controller.fadeToBlackActive
                                  ? 'Fading to black'
                                  : 'Fading in',
                            ),
                            LinearProgressIndicator(value: amount),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 320,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      ListTile(
                        dense: true,
                        title: const Text('Available sources'),
                        subtitle: Text('${_sources.length} found'),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: displayedSources.isEmpty
                            ? Center(
                                child: Text(
                                  _sdkAvailable
                                      ? 'No NDI sources found on this network.'
                                      : 'Install the Linux NDI SDK to receive sources.',
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : ListView.builder(
                                itemCount: displayedSources.length,
                                itemBuilder: (context, index) {
                                  final source = displayedSources[index];
                                  final active = _receivers.containsKey(
                                    source.name,
                                  );
                                  final status = _statuses[source.name];
                                  return ListTile(
                                    dense: true,
                                    selected: selectedName == source.name,
                                    leading: Icon(
                                      active && status?.connected == true
                                          ? Icons.wifi
                                          : Icons.videocam,
                                    ),
                                    title: Text(source.name),
                                    subtitle: source.url == null
                                        ? (active
                                              ? const Text('Receiving')
                                              : null)
                                        : Text(
                                            source.url!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                    trailing: active
                                        ? IconButton(
                                            tooltip: 'Stop ${source.name}',
                                            onPressed: () =>
                                                _stopSource(source.name),
                                            icon: const Icon(Icons.stop),
                                          )
                                        : null,
                                    onTap: () => _selectSource(source),
                                  );
                                },
                              ),
                      ),
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed:
                                    selectedName != null &&
                                        !_receivers.containsKey(selectedName) &&
                                        !_startingReceiver &&
                                        _receivers.length < _maxReceivers
                                    ? () => unawaited(_startReceive())
                                    : null,
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('Receive selected'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: _selectedIsReceiving
                                  ? _stopReceive
                                  : null,
                              icon: const Icon(Icons.stop),
                              label: const Text('Stop'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: activeNames.isEmpty
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: Text(
                            selectedName == null
                                ? 'Select an NDI source to preview.'
                                : 'Select Receive selected to add this input.',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final columns = constraints.maxWidth >= 900
                              ? 3
                              : constraints.maxWidth >= 540
                              ? 2
                              : 1;
                          return GridView.builder(
                            itemCount: activeNames.length,
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  childAspectRatio: 16 / 10,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                ),
                            itemBuilder: (context, index) {
                              final name = activeNames[index];
                              final selected = name == selectedName;
                              final inputId = _inputId(name);
                              final isProgram = widget.controller
                                  .isProgramCamera(inputId);
                              final isPreview = widget.controller
                                  .isPreviewCamera(inputId);
                              final mappedCameraId = widget.controller
                                  .mappedCameraIdForNdiSource(name);
                              HubCamera? mappedCamera;
                              if (mappedCameraId != null) {
                                for (final camera
                                    in widget.controller.cameraList) {
                                  if (camera.cameraId == mappedCameraId) {
                                    mappedCamera = camera;
                                    break;
                                  }
                                }
                              }
                              final mappedCameraInfo = mappedCamera;
                              final status = _statuses[name];
                              final mediaStatus = status?.connected == true
                                  ? '${status!.width}×${status.height} • '
                                        '${status.frameRateN > 0 && status.frameRateD > 0 ? (status.frameRateN / status.frameRateD).toStringAsFixed(0) : '—'} fps • '
                                        'audio ${status.audioConnected ? 'up' : 'down'}'
                                  : 'video offline • audio ${status?.audioConnected == true ? 'up' : 'down'}';
                              return Card(
                                clipBehavior: Clip.antiAlias,
                                shape: RoundedRectangleBorder(
                                  side: BorderSide(
                                    color: isProgram
                                        ? Colors.redAccent
                                        : isPreview
                                        ? Colors.greenAccent
                                        : selected
                                        ? Theme.of(context).colorScheme.primary
                                        : Colors.transparent,
                                    width: 2,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: InkWell(
                                  onTap: () {
                                    final source = displayedSources.firstWhere(
                                      (item) => item.name == name,
                                      orElse: () => NdiSource(name: name),
                                    );
                                    _selectSource(source);
                                  },
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (_thumbnails[name] != null)
                                        RawImage(
                                          image: _thumbnails[name],
                                          fit: BoxFit.contain,
                                          filterQuality: FilterQuality.low,
                                        )
                                      else
                                        const Center(
                                          child: Text('Waiting for video…'),
                                        ),
                                      if (status?.connected == false)
                                        Positioned.fill(
                                          child: ColoredBox(
                                            color: Colors.black.withAlpha(150),
                                            child: Center(
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: Colors.red.shade900,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: const Padding(
                                                  padding: EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 6,
                                                  ),
                                                  child: Text(
                                                    'NO SIGNAL',
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      letterSpacing: 1.2,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (mappedCameraInfo != null &&
                                          (mappedCameraInfo.batteryPercent !=
                                                  null ||
                                              mappedCameraInfo.thermal != null))
                                        Positioned(
                                          left: 6,
                                          top: 6,
                                          right: 6,
                                          child: Wrap(
                                            alignment: WrapAlignment.end,
                                            spacing: 4,
                                            runSpacing: 4,
                                            children: [
                                              if (mappedCameraInfo
                                                      .batteryPercent !=
                                                  null)
                                                Chip(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  label: Text(
                                                    '${mappedCameraInfo.batteryPercent}%',
                                                  ),
                                                  avatar: const Icon(
                                                    Icons.battery_std,
                                                    size: 14,
                                                  ),
                                                ),
                                              if (mappedCameraInfo.thermal !=
                                                  null)
                                                Chip(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  label: Text(
                                                    mappedCameraInfo.thermal!,
                                                  ),
                                                  avatar: const Icon(
                                                    Icons.thermostat,
                                                    size: 14,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      if (status?.audioConnected == true)
                                        Positioned(
                                          left: 10,
                                          right: 10,
                                          bottom: 42,
                                          child: Row(
                                            children: [
                                              const Icon(
                                                Icons.graphic_eq,
                                                size: 16,
                                              ),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: LinearProgressIndicator(
                                                  value: status!.audioPeak
                                                      .clamp(0.0, 1.0),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      Positioned(
                                        left: 8,
                                        right: 8,
                                        bottom: 60,
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.volume_down,
                                              size: 14,
                                            ),
                                            Expanded(
                                              child: Slider(
                                                min: 0,
                                                max: 2,
                                                divisions: 20,
                                                value: _audioGains[name] ?? 1,
                                                onChanged: (value) =>
                                                    _setInputAudioGain(
                                                      name,
                                                      value,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: ColoredBox(
                                          color: Colors.black.withAlpha(184),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 6,
                                            ),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  status?.connected == true
                                                      ? Icons.wifi
                                                      : Icons.wifi_off,
                                                  size: 16,
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Tooltip(
                                                    message:
                                                        status?.lastError ??
                                                        mediaStatus,
                                                    child: Text(
                                                      '$name\n$mediaStatus',
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ),
                                                IconButton(
                                                  tooltip:
                                                      _mutedInputs.contains(
                                                        name,
                                                      )
                                                      ? 'Unmute $name audio'
                                                      : 'Mute $name audio',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  constraints:
                                                      const BoxConstraints.tightFor(
                                                        width: 28,
                                                        height: 28,
                                                      ),
                                                  padding: EdgeInsets.zero,
                                                  onPressed: () =>
                                                      _toggleInputMute(name),
                                                  icon: Icon(
                                                    _mutedInputs.contains(name)
                                                        ? Icons.volume_off
                                                        : Icons.volume_up,
                                                    size: 16,
                                                  ),
                                                ),
                                                if (isProgram)
                                                  const Text('PROGRAM')
                                                else if (isPreview)
                                                  const Text('PREVIEW')
                                                else if (selected)
                                                  const Text('SELECTED'),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
