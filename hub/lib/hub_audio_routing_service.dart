import 'hub_audio_settings.dart';

/// Applies operator audio-routing commands and publishes accepted changes.
class HubAudioRoutingService {
  const HubAudioRoutingService({
    required this.settings,
    required this.actionsBlocked,
    required this.sourceIsOnline,
    required this.broadcast,
  });

  final HubAudioSettings settings;
  final bool Function() actionsBlocked;
  final bool Function(String inputId) sourceIsOnline;
  final void Function(String source) broadcast;

  double gain(String sourceName) => settings.gainFor(sourceName);
  bool muted(String sourceName) => settings.mutedFor(sourceName);
  int delayMs(String sourceName) => settings.delayFor(sourceName);

  void setInput({
    required String sourceName,
    double? gain,
    bool? muted,
    int? delayMs,
  }) {
    settings.setInputControl(
      sourceName,
      gain: gain,
      muted: muted,
      delayMs: delayMs,
    );
    broadcast('audio');
  }

  void setProgramMaster({double? gain, bool? muted}) {
    settings.setProgramMaster(gain: gain, muted: muted);
    broadcast('audio');
  }

  bool setProgramSource({required bool followsVideo, String? inputId}) {
    if (actionsBlocked()) return false;
    if (!followsVideo && (inputId == null || !sourceIsOnline(inputId))) {
      return false;
    }
    settings.setProgramSource(followsVideo: followsVideo, inputId: inputId);
    broadcast('audio');
    return true;
  }
}
