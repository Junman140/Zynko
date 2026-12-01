part of 'hub_controller.dart';

extension HubControllerNdiAudioApi on HubController {
  void _publishNdiDiagnostics() => _ndiDiagnosticsPublisher.publish();

  List<Map<String, Object?>> get supportLinkStatuses =>
      HubSupportLinkStatusProjector.project(cameraList, _ndiCatalog);

  List<String> get rememberedNdiSourceNames => List.unmodifiable(
    _ndiCatalog.inputs.keys.map(ndiSourceNameForInput).whereType<String>(),
  );

  bool isNdiInput(String inputId) => _ndiCatalog.isInput(inputId);

  String? mappedCameraIdForNdiSource(String sourceName) =>
      _ndiCatalog.mappedCameraId(sourceName);

  bool mapNdiInputToCamera(String sourceName, String? cameraId) =>
      _ndiInputs.mapToCamera(sourceName, cameraId);

  String? ndiSourceNameForInput(String inputId) =>
      HubNdiInputCatalog.sourceNameForInput(inputId);

  void setNdiInputOnline(String sourceName, bool online) =>
      _ndiInputs.setOnline(sourceName, online);

  void setNdiInputDiagnostics(String sourceName, NdiReceiveStatus status) =>
      _ndiInputs.updateDiagnostics(sourceName, status);

  void removeNdiInput(String sourceName) => _ndiInputs.remove(sourceName);

  double get programMasterAudioGain => _audioSettings.programMasterGain;
  set programMasterAudioGain(double value) =>
      _audioSettings.programMasterGain = value;

  bool get programMasterAudioMuted => _audioSettings.programMasterMuted;
  set programMasterAudioMuted(bool value) =>
      _audioSettings.programMasterMuted = value;

  bool get audioFollowsVideo => _audioSettings.followsVideo;
  set audioFollowsVideo(bool value) => _audioSettings.followsVideo = value;

  String? get programAudioInputId => _audioSettings.programInputId;
  set programAudioInputId(String? value) =>
      _audioSettings.programInputId = value;

  double ndiInputAudioGain(String sourceName) => _audioRouting.gain(sourceName);
  bool ndiInputAudioMuted(String sourceName) => _audioRouting.muted(sourceName);
  int ndiInputAudioDelayMs(String sourceName) =>
      _audioRouting.delayMs(sourceName);

  void setNdiInputAudioControl(
    String sourceName, {
    double? gain,
    bool? muted,
    int? delayMs,
  }) => _audioRouting.setInput(
    sourceName: sourceName,
    gain: gain,
    muted: muted,
    delayMs: delayMs,
  );

  void setProgramMasterAudio({double? gain, bool? muted}) =>
      _audioRouting.setProgramMaster(gain: gain, muted: muted);

  bool setProgramAudioSource({required bool followsVideo, String? inputId}) =>
      _audioRouting.setProgramSource(
        followsVideo: followsVideo,
        inputId: inputId,
      );
}
