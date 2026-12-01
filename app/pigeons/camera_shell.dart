import 'package:pigeon/pigeon.dart';

class CameraPermissionStatus {
  late bool camera;
  late bool microphone;
  late bool notifications;
}

class CameraLutPayload {
  late int size;
  late Uint8List rgba32f;
  late List<double> domainMin;
  late List<double> domainMax;
  late bool enabled;
  late double intensity;
}

enum CameraShellEventKind { error, notice, resumed, histogram, displayRotation }

class CameraShellEventPayload {
  late CameraShellEventKind kind;
  String? message;
  List<int>? bins;
  int? displayRotationDegrees;
  int? previewRotationDegrees;
  String? errorCode;
}

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/pigeon/camera_shell.g.dart',
    kotlinOut:
        'android/app/src/main/kotlin/dev/zynko/camera_app/CameraShell.g.kt',
    kotlinOptions: KotlinOptions(package: 'dev.zynko.camera_app'),
    swiftOut: 'ios/Runner/CameraShell.g.swift',
  ),
)
@HostApi()
abstract class CameraInfoHostApi {
  @async
  int getApiVersion();

  @async
  CameraPermissionStatus requestPermissions();

  @async
  String getDeviceName();

  @async
  Map<String, Object?> getCapabilities();

  @async
  Map<String, Object?> applyControls(Map<String, Object?> controls);

  @async
  int startPreview();

  @async
  void stopPreview(int? textureId);

  @async
  void setCubeLut(CameraLutPayload payload);

  @async
  void setLutEnabled(bool enabled);

  @async
  void setLutIntensity(double intensity);

  @async
  void setFlatMonitor(bool enabled);

  @async
  void setOverlay(String name, bool enabled);

  @async
  List<Map<String, Object?>> getAudioDevices();

  @async
  Map<String, Object?> startAudio(int? deviceId, double? gain);

  @async
  Map<String, Object?> stopAudio();

  @async
  void setAudioDevice(int? deviceId);

  @async
  void setAudioGain(double gain);

  @async
  Map<String, Object?> getAudioStatus();

  @async
  Map<String, Object?> startNdi(String? name, String? mode);

  @async
  void setNdiResolution(int maxLongEdge);

  @async
  Map<String, Object?> stopNdi();

  @async
  void setNdiClockOffset(double offsetMs);

  @async
  Map<String, Object?> getNdiStatus();

  @async
  Map<String, Object?> getUsbDisplay();

  @async
  Map<String, Object?> startUsbCleanOutput();

  @async
  Map<String, Object?> stopUsbCleanOutput();

  @async
  Map<String, Object?> getHealth();

  @async
  void setIdentify(bool enabled);

  @async
  void setKeepScreenOn(bool enabled);

  @async
  void openAppSettings();

  @async
  void openNdiWebsite();
}

@FlutterApi()
abstract class CameraShellFlutterApi {
  void onEvent(CameraShellEventPayload event);
}
