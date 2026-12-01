/// Stores audio routing, gain, mute, and delay settings for hub inputs.
class HubAudioSettings {
  double programMasterGain = 1.0;
  bool programMasterMuted = false;
  bool followsVideo = true;
  String? programInputId;

  final Map<String, double> _inputGains = {};
  final Map<String, bool> _inputMutes = {};
  final Map<String, int> _inputDelays = {};

  double gainFor(String sourceName) => _inputGains[sourceName] ?? 1.0;

  bool mutedFor(String sourceName) => _inputMutes[sourceName] ?? false;

  int delayFor(String sourceName) => _inputDelays[sourceName] ?? 0;

  void setInputControl(
    String sourceName, {
    double? gain,
    bool? muted,
    int? delayMs,
  }) {
    if (gain != null) _inputGains[sourceName] = gain.clamp(0.0, 2.0);
    if (muted != null) _inputMutes[sourceName] = muted;
    if (delayMs != null) _inputDelays[sourceName] = delayMs.clamp(-500, 500);
  }

  void removeInput(String inputId) {
    _inputGains.remove(inputId);
    _inputMutes.remove(inputId);
    _inputDelays.remove(inputId);
  }

  void setProgramMaster({double? gain, bool? muted}) {
    if (gain != null) programMasterGain = gain.clamp(0.0, 2.0);
    if (muted != null) programMasterMuted = muted;
  }

  void setProgramSource({required bool followsVideo, String? inputId}) {
    this.followsVideo = followsVideo;
    programInputId = followsVideo ? null : inputId;
  }

  void restore(Map<String, dynamic> state) {
    programMasterGain = ((state['programMasterAudioGain'] as num?) ?? 1)
        .toDouble()
        .clamp(0.0, 2.0);
    programMasterMuted = state['programMasterAudioMuted'] == true;
    followsVideo = state['audioFollowsVideo'] != false;
    programInputId = state['programAudioInputId']?.toString();

    final savedControls = state['ndiAudioControls'];
    if (savedControls is! Map) return;
    for (final entry in savedControls.entries) {
      if (entry.key is! String || entry.value is! Map) continue;
      final sourceName = entry.key as String;
      final control = Map<String, dynamic>.from(entry.value as Map);
      setInputControl(
        sourceName,
        gain: ((control['gain'] as num?) ?? 1).toDouble(),
        muted: control['muted'] == true,
        delayMs: ((control['delayMs'] as num?) ?? 0).toInt(),
      );
    }
  }

  Map<String, dynamic> toJson() => {
    'programMasterAudioGain': programMasterGain,
    'programMasterAudioMuted': programMasterMuted,
    'audioFollowsVideo': followsVideo,
    'programAudioInputId': programInputId,
    'ndiAudioControls': {
      for (final sourceName in {
        ..._inputGains.keys,
        ..._inputMutes.keys,
        ..._inputDelays.keys,
      })
        sourceName: {
          'gain': _inputGains[sourceName] ?? 1.0,
          'muted': _inputMutes[sourceName] ?? false,
          'delayMs': _inputDelays[sourceName] ?? 0,
        },
    },
  };
}
