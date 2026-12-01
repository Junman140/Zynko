import 'package:zynko_shared/zynko_shared.dart';

/// Coordinates per-source and program-master audio controls for NDI inputs.
/// Persistence and native calls are injected so this policy can be exercised
/// without a controller, receiver, or NDI SDK.
class NdiAudioControlSession {
  NdiAudioControlSession({
    required this.readGain,
    required this.readMuted,
    required this.readDelayMs,
    required this.readMasterGain,
    required this.readMasterMuted,
    required this.persistInput,
    required this.persistMaster,
    required this.applyInput,
    required this.applyMaster,
    required this.onError,
    this.logger,
  }) {
    _masterGain = readMasterGain();
    _masterMuted = readMasterMuted();
  }

  final double Function(String) readGain;
  final bool Function(String) readMuted;
  final int Function(String) readDelayMs;
  final double Function() readMasterGain;
  final bool Function() readMasterMuted;
  final void Function(
    String, {
    required double gain,
    required bool muted,
    required int delayMs,
  })
  persistInput;
  final void Function({required double gain, required bool muted})
  persistMaster;
  final void Function(
    String, {
    required double gain,
    required bool muted,
    required int delayMs,
  })
  applyInput;
  final ZynkoResult<void> Function({required double gain, required bool muted})
  applyMaster;
  final void Function(String) onError;
  final ZynkoLogger? logger;
  final Map<String, double> _gains = {};
  final Map<String, int> _delays = {};
  final Set<String> _muted = {};
  late double _masterGain;
  late bool _masterMuted;

  double get masterGain => _masterGain;
  bool get masterMuted => _masterMuted;
  double gainFor(String sourceName) => _gains[sourceName] ?? 1;
  int delayFor(String sourceName) => _delays[sourceName] ?? 0;
  bool mutedFor(String sourceName) => _muted.contains(sourceName);

  void initializeInput(String sourceName) {
    _gains.putIfAbsent(sourceName, () => readGain(sourceName));
    _delays.putIfAbsent(sourceName, () => readDelayMs(sourceName));
    if (readMuted(sourceName)) _muted.add(sourceName);
    _applyInputControl(sourceName);
  }

  void setInputGain(String sourceName, double gain) {
    _gains[sourceName] = gain;
    _persistAndApplyInput(sourceName);
  }

  void setInputMuted(String sourceName, bool muted) {
    if (muted) {
      _muted.add(sourceName);
    } else {
      _muted.remove(sourceName);
    }
    _persistAndApplyInput(sourceName);
  }

  void setInputDelay(String sourceName, int delayMs) {
    _delays[sourceName] = delayMs;
    _persistAndApplyInput(sourceName);
  }

  void setMaster({double? gain, bool? muted}) {
    if (gain != null) _masterGain = gain;
    if (muted != null) _masterMuted = muted;
    persistMaster(gain: _masterGain, muted: _masterMuted);
    try {
      final result = applyMaster(gain: _masterGain, muted: _masterMuted);
      result.fold(
        success: (_) {},
        failure: (failure) {
          logger?.log(
            Level.WARNING,
            failure.code,
            fields: {'message': failure.message},
          );
          onError(failure.message);
        },
      );
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'ndi.master_audio_control_failed',
        error: error,
        stackTrace: stackTrace,
      );
      onError('NDI program audio control could not be applied.');
    }
  }

  void _persistAndApplyInput(String sourceName) {
    final gain = gainFor(sourceName);
    final muted = mutedFor(sourceName);
    final delayMs = delayFor(sourceName);
    persistInput(sourceName, gain: gain, muted: muted, delayMs: delayMs);
    _applyInputControl(sourceName);
  }

  void _applyInputControl(String sourceName) {
    try {
      applyInput(
        sourceName,
        gain: gainFor(sourceName),
        muted: mutedFor(sourceName),
        delayMs: delayFor(sourceName),
      );
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'ndi.input_audio_control_failed',
        fields: {'source': sourceName},
        error: error,
        stackTrace: stackTrace,
      );
      onError('NDI input audio control could not be applied.');
    }
  }
}
