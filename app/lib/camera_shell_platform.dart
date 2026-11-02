import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'lut/cube_lut.dart';

class CameraPermissions {
  const CameraPermissions({
    required this.camera,
    required this.microphone,
    this.notifications = true,
  });

  final bool camera;
  final bool microphone;
  final bool notifications;

  bool get granted => camera && microphone;
}

enum CameraShellEventKind { error, notice, resumed, histogram }

class CameraShellEvent {
  const CameraShellEvent(this.kind, {this.message, this.bins});

  final CameraShellEventKind kind;
  final String? message;
  final List<int>? bins;
}

abstract interface class CameraShellPlatform {
  bool get supportsCapabilities;
  bool get supportsLut;
  bool get supportsAudio;
  bool get supportsNdi;
  Future<CameraPermissions> requestPermissions();
  Future<int> startPreview();
  Future<Map<String, dynamic>> getCapabilities();
  Future<Map<String, dynamic>> applyControls(Map<String, dynamic> controls);
  Future<void> setCubeLut(
    CubeLut lut, {
    required bool enabled,
    required double intensity,
  });
  Future<void> setLutEnabled(bool enabled);
  Future<void> setLutIntensity(double intensity);
  Future<void> setFlatMonitor(bool enabled);
  Future<void> setOverlay(String name, bool enabled);
  Future<List<Map<String, dynamic>>> getAudioDevices();
  Future<Map<String, dynamic>> startAudio({int? deviceId, double? gain});
  Future<Map<String, dynamic>> stopAudio();
  Future<void> setAudioDevice(int? deviceId);
  Future<void> setAudioGain(double gain);
  Future<Map<String, dynamic>> getAudioStatus();
  Future<void> startNdi({String? name, String? mode});
  Future<void> stopNdi();
  Future<void> setNdiClockOffsetMs(double offsetMs);
  Future<Map<String, dynamic>> getNdiStatus();
  Future<Map<String, dynamic>> getUsbDisplay();
  Future<Map<String, dynamic>> startUsbCleanOutput();
  Future<Map<String, dynamic>> stopUsbCleanOutput();
  Future<Map<String, dynamic>> getHealth();
  Future<void> setIdentify(bool enabled);
  Future<void> stopPreview(int textureId);
  Future<void> setKeepScreenOn(bool enabled);
  Future<void> openAppSettings();
  Future<void> openNdiWebsite();
  void setEventHandler(void Function(CameraShellEvent event)? handler);
}

class MethodChannelCameraShellPlatform implements CameraShellPlatform {
  const MethodChannelCameraShellPlatform();

  static const _channel = MethodChannel('dev.zynko/camera_shell');

  @override
  bool get supportsCapabilities =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get supportsLut =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get supportsAudio =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get supportsNdi =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Future<CameraPermissions> requestPermissions() async {
    final response = await _channel.invokeMapMethod<String, dynamic>(
      'requestPermissions',
    );
    return CameraPermissions(
      camera: response?['camera'] == true,
      microphone: response?['microphone'] == true,
      notifications: response?['notifications'] != false,
    );
  }

  @override
  Future<int> startPreview() async {
    final id = await _channel.invokeMethod<int>('startPreview');
    if (id == null) {
      throw StateError('Android did not create a preview texture');
    }
    return id;
  }

  @override
  Future<Map<String, dynamic>> getCapabilities() async {
    final capabilities = await _channel.invokeMapMethod<String, dynamic>(
      'getCapabilities',
    );
    if (capabilities == null) {
      throw StateError('Android returned no camera capabilities');
    }
    return capabilities;
  }

  @override
  Future<Map<String, dynamic>> applyControls(
    Map<String, dynamic> controls,
  ) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'applyControls',
      controls,
    );
    if (result == null) throw StateError('Camera returned no applied values');
    return result;
  }

  @override
  Future<void> setCubeLut(
    CubeLut lut, {
    required bool enabled,
    required double intensity,
  }) => _channel.invokeMethod<void>('setCubeLut', {
    'size': lut.size,
    'rgba32f': lut.rgba32F,
    'domain_min': lut.domainMin,
    'domain_max': lut.domainMax,
    'enabled': enabled,
    'intensity': intensity,
  });

  @override
  Future<void> setLutEnabled(bool enabled) =>
      _channel.invokeMethod<void>('setLutEnabled', {'enabled': enabled});

  @override
  Future<void> setLutIntensity(double intensity) =>
      _channel.invokeMethod<void>('setLutIntensity', {'intensity': intensity});

  @override
  Future<void> setFlatMonitor(bool enabled) =>
      _channel.invokeMethod<void>('setFlatMonitor', {'enabled': enabled});

  @override
  Future<void> setOverlay(String name, bool enabled) => _channel
      .invokeMethod<void>('setOverlay', {'name': name, 'enabled': enabled});

  @override
  Future<List<Map<String, dynamic>>> getAudioDevices() async {
    final result = await _channel.invokeListMethod<dynamic>('getAudioDevices');
    return [
      for (final item in result ?? const [])
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  @override
  Future<Map<String, dynamic>> startAudio({int? deviceId, double? gain}) async {
    final arguments = <String, dynamic>{'deviceId': ?deviceId, 'gain': ?gain};
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'startAudio',
      arguments,
    );
    return result ?? const {};
  }

  @override
  Future<Map<String, dynamic>> stopAudio() async {
    final result = await _channel.invokeMapMethod<String, dynamic>('stopAudio');
    return result ?? const {};
  }

  @override
  Future<void> setAudioDevice(int? deviceId) =>
      _channel.invokeMethod<void>('setAudioDevice', {'deviceId': deviceId});

  @override
  Future<void> setAudioGain(double gain) =>
      _channel.invokeMethod<void>('setAudioGain', {'gain': gain});

  @override
  Future<Map<String, dynamic>> getAudioStatus() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'getAudioStatus',
    );
    return result ?? const {};
  }

  @override
  Future<void> startNdi({String? name, String? mode}) =>
      _channel.invokeMethod<void>('startNdi', {'name': name, 'mode': mode});

  @override
  Future<void> stopNdi() => _channel.invokeMethod<void>('stopNdi');

  @override
  Future<void> setNdiClockOffsetMs(double offsetMs) =>
      _channel.invokeMethod<void>('setNdiClockOffset', {'offset_ms': offsetMs});

  @override
  Future<Map<String, dynamic>> getNdiStatus() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'getNdiStatus',
    );
    return result ?? const {};
  }

  @override
  Future<Map<String, dynamic>> getUsbDisplay() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'getUsbDisplay',
    );
    return result ?? const {};
  }

  @override
  Future<Map<String, dynamic>> startUsbCleanOutput() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'startUsbCleanOutput',
    );
    return result ?? const {};
  }

  @override
  Future<Map<String, dynamic>> stopUsbCleanOutput() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'stopUsbCleanOutput',
    );
    return result ?? const {};
  }

  @override
  Future<Map<String, dynamic>> getHealth() async {
    final result = await _channel.invokeMapMethod<String, dynamic>('getHealth');
    return result ?? const {};
  }

  @override
  Future<void> setIdentify(bool enabled) =>
      _channel.invokeMethod<void>('setIdentify', {'enabled': enabled});

  @override
  Future<void> stopPreview(int textureId) =>
      _channel.invokeMethod<void>('stopPreview', {'textureId': textureId});

  @override
  Future<void> setKeepScreenOn(bool enabled) =>
      _channel.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});

  @override
  Future<void> openAppSettings() =>
      _channel.invokeMethod<void>('openAppSettings');

  @override
  Future<void> openNdiWebsite() =>
      _channel.invokeMethod<void>('openNdiWebsite');

  @override
  void setEventHandler(void Function(CameraShellEvent event)? handler) {
    _channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              final args = call.arguments;
              final message = args is String ? args : null;
              switch (call.method) {
                case 'cameraError':
                  handler(
                    CameraShellEvent(
                      CameraShellEventKind.error,
                      message: message,
                    ),
                  );
                case 'cameraNotice':
                  handler(
                    CameraShellEvent(
                      CameraShellEventKind.notice,
                      message: message,
                    ),
                  );
                case 'cameraResumed':
                  handler(const CameraShellEvent(CameraShellEventKind.resumed));
                case 'cameraHistogram':
                  List<int>? bins;
                  if (args is List) {
                    bins = [
                      for (final value in args)
                        if (value is num) value.toInt(),
                    ];
                  } else if (args is Map) {
                    final raw = args['bins'];
                    if (raw is List) {
                      bins = [
                        for (final value in raw)
                          if (value is num) value.toInt(),
                      ];
                    }
                  }
                  handler(
                    CameraShellEvent(
                      CameraShellEventKind.histogram,
                      bins: bins,
                    ),
                  );
              }
            },
    );
  }
}
