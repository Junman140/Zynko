import 'package:flutter/foundation.dart';

import 'lut/cube_lut.dart';
import 'src/pigeon/camera_shell.g.dart' as pigeon;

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

enum CameraShellEventKind { error, notice, resumed, histogram, displayRotation }

class CameraShellEvent {
  const CameraShellEvent(
    this.kind, {
    this.message,
    this.errorCode,
    this.bins,
    this.displayRotationDegrees,
    this.previewRotationDegrees,
  });

  final CameraShellEventKind kind;
  final String? message;
  final String? errorCode;
  final List<int>? bins;
  final int? displayRotationDegrees;
  final int? previewRotationDegrees;
}

abstract interface class CameraShellPlatform {
  bool get supportsCapabilities;
  bool get supportsLut;
  bool get supportsAudio;
  bool get supportsNdi;
  Future<CameraPermissions> requestPermissions();
  Future<int> startPreview();
  Future<String> getDeviceName();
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
  Future<void> setNdiResolution(int maxLongEdge);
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

class PigeonCameraShellPlatform implements CameraShellPlatform {
  const PigeonCameraShellPlatform();

  static Future<void>? _pigeonApiVersionCheck;

  static Future<void> _ensurePigeonApiVersion() => _pigeonApiVersionCheck ??=
      pigeon.CameraInfoHostApi().getApiVersion().then((version) {
        if (version != 2) {
          throw StateError('Unsupported camera host API version: $version');
        }
      });

  static Map<String, dynamic> _normalizeMap(Object? value) {
    if (value is! Map) return const {};
    return {
      for (final entry in value.entries)
        if (entry.key != null)
          entry.key.toString(): _normalizeValue(entry.value),
    };
  }

  static Object? _normalizeValue(Object? value) {
    if (value is Map) return _normalizeMap(value);
    if (value is List) {
      return [for (final entry in value) _normalizeValue(entry)];
    }
    return value;
  }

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
    await _ensurePigeonApiVersion();
    final response = await pigeon.CameraInfoHostApi().requestPermissions();
    return CameraPermissions(
      camera: response.camera,
      microphone: response.microphone,
      notifications: response.notifications,
    );
  }

  @override
  Future<String> getDeviceName() async {
    await _ensurePigeonApiVersion();
    return pigeon.CameraInfoHostApi().getDeviceName();
  }

  @override
  Future<int> startPreview() async {
    await _ensurePigeonApiVersion();
    return pigeon.CameraInfoHostApi().startPreview();
  }

  @override
  Future<Map<String, dynamic>> getCapabilities() async {
    await _ensurePigeonApiVersion();
    final capabilities = await pigeon.CameraInfoHostApi().getCapabilities();
    return _normalizeMap(capabilities);
  }

  @override
  Future<Map<String, dynamic>> applyControls(
    Map<String, dynamic> controls,
  ) async {
    await _ensurePigeonApiVersion();
    final result = await pigeon.CameraInfoHostApi().applyControls(controls);
    return _normalizeMap(result);
  }

  @override
  Future<void> setCubeLut(
    CubeLut lut, {
    required bool enabled,
    required double intensity,
  }) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setCubeLut(
      pigeon.CameraLutPayload(
        size: lut.size,
        rgba32f: lut.rgba32F,
        domainMin: lut.domainMin,
        domainMax: lut.domainMax,
        enabled: enabled,
        intensity: intensity,
      ),
    );
  }

  @override
  Future<void> setLutEnabled(bool enabled) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setLutEnabled(enabled);
  }

  @override
  Future<void> setLutIntensity(double intensity) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setLutIntensity(intensity);
  }

  @override
  Future<void> setFlatMonitor(bool enabled) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setFlatMonitor(enabled);
  }

  @override
  Future<void> setOverlay(String name, bool enabled) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setOverlay(name, enabled);
  }

  @override
  Future<List<Map<String, dynamic>>> getAudioDevices() async {
    await _ensurePigeonApiVersion();
    final result = await pigeon.CameraInfoHostApi().getAudioDevices();
    return [for (final item in result) _normalizeMap(item)];
  }

  @override
  Future<Map<String, dynamic>> startAudio({int? deviceId, double? gain}) async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(
      await pigeon.CameraInfoHostApi().startAudio(deviceId, gain),
    );
  }

  @override
  Future<Map<String, dynamic>> stopAudio() async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(await pigeon.CameraInfoHostApi().stopAudio());
  }

  @override
  Future<void> setAudioDevice(int? deviceId) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setAudioDevice(deviceId);
  }

  @override
  Future<void> setAudioGain(double gain) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setAudioGain(gain);
  }

  @override
  Future<Map<String, dynamic>> getAudioStatus() async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(await pigeon.CameraInfoHostApi().getAudioStatus());
  }

  @override
  Future<void> startNdi({String? name, String? mode}) async {
    await _ensurePigeonApiVersion();
    final status = _normalizeMap(
      await pigeon.CameraInfoHostApi().startNdi(name, mode),
    );
    if (status['running'] != true) return;
    try {
      final audio = await startAudio();
      if (audio['running'] != true) {
        throw StateError('Microphone capture did not start');
      }
    } catch (error, stackTrace) {
      try {
        await stopAudio();
      } catch (_) {
        // Preserve the original microphone startup failure.
      }
      try {
        await pigeon.CameraInfoHostApi().stopNdi();
      } catch (_) {
        // The caller receives the startup failure even if cleanup also fails.
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  @override
  Future<void> setNdiResolution(int maxLongEdge) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setNdiResolution(maxLongEdge);
  }

  @override
  Future<void> stopNdi() async {
    await _ensurePigeonApiVersion();
    try {
      await stopAudio();
    } finally {
      await pigeon.CameraInfoHostApi().stopNdi();
    }
  }

  @override
  Future<void> setNdiClockOffsetMs(double offsetMs) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setNdiClockOffset(offsetMs);
  }

  @override
  Future<Map<String, dynamic>> getNdiStatus() async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(await pigeon.CameraInfoHostApi().getNdiStatus());
  }

  @override
  Future<Map<String, dynamic>> getUsbDisplay() async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(await pigeon.CameraInfoHostApi().getUsbDisplay());
  }

  @override
  Future<Map<String, dynamic>> startUsbCleanOutput() async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(
      await pigeon.CameraInfoHostApi().startUsbCleanOutput(),
    );
  }

  @override
  Future<Map<String, dynamic>> stopUsbCleanOutput() async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(await pigeon.CameraInfoHostApi().stopUsbCleanOutput());
  }

  @override
  Future<Map<String, dynamic>> getHealth() async {
    await _ensurePigeonApiVersion();
    return _normalizeMap(await pigeon.CameraInfoHostApi().getHealth());
  }

  @override
  Future<void> setIdentify(bool enabled) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setIdentify(enabled);
  }

  @override
  Future<void> stopPreview(int textureId) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().stopPreview(textureId);
  }

  @override
  Future<void> setKeepScreenOn(bool enabled) async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().setKeepScreenOn(enabled);
  }

  @override
  Future<void> openAppSettings() async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().openAppSettings();
  }

  @override
  Future<void> openNdiWebsite() async {
    await _ensurePigeonApiVersion();
    await pigeon.CameraInfoHostApi().openNdiWebsite();
  }

  @override
  void setEventHandler(void Function(CameraShellEvent event)? handler) {
    pigeon.CameraShellFlutterApi.setUp(
      handler == null ? null : _CameraShellFlutterApiHandler(handler),
    );
  }
}

class _CameraShellFlutterApiHandler extends pigeon.CameraShellFlutterApi {
  _CameraShellFlutterApiHandler(this.handler);

  final void Function(CameraShellEvent event) handler;

  @override
  void onEvent(pigeon.CameraShellEventPayload event) {
    final kind = switch (event.kind) {
      pigeon.CameraShellEventKind.error => CameraShellEventKind.error,
      pigeon.CameraShellEventKind.notice => CameraShellEventKind.notice,
      pigeon.CameraShellEventKind.resumed => CameraShellEventKind.resumed,
      pigeon.CameraShellEventKind.histogram => CameraShellEventKind.histogram,
      pigeon.CameraShellEventKind.displayRotation =>
        CameraShellEventKind.displayRotation,
    };
    handler(
      CameraShellEvent(
        kind,
        message: event.message,
        errorCode: event.errorCode,
        bins: event.bins?.map((value) => value.toInt()).toList(),
        displayRotationDegrees: event.displayRotationDegrees?.toInt(),
        previewRotationDegrees: event.previewRotationDegrees?.toInt(),
      ),
    );
  }
}
