import 'dart:convert';

import 'hub_camera.dart';

typedef CameraFormatOption = ({String value, String label});
typedef CameraLensOption = ({String id, String label, Object? zoom});

/// Pure presentation rules for the selected-camera panel.
class SelectedCameraPanelModel {
  const SelectedCameraPanelModel._();

  static Map<String, dynamic> decodeJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } on FormatException {
      // During reconnect, tolerate an empty or malformed peer snapshot.
    }
    return const {};
  }

  static (double, double) capabilityRange(Object? value, List<num> fallback) {
    if (value is List &&
        value.length >= 2 &&
        value[0] is num &&
        value[1] is num) {
      final minimum = (value[0] as num).toDouble();
      final maximum = (value[1] as num).toDouble();
      if (minimum.isFinite &&
          maximum.isFinite &&
          (maximum - minimum).isFinite &&
          maximum > minimum) {
        return (minimum, maximum);
      }
    }
    return (fallback[0].toDouble(), fallback[1].toDouble());
  }

  static Set<String> capabilityLabels(Map<String, dynamic> caps) {
    final capabilities = <String>{};
    if (caps.containsKey('iso') || caps.containsKey('shutter_us')) {
      capabilities.add('Exposure');
    }
    if (caps.containsKey('wb_kelvin')) {
      capabilities.add('White balance');
    }
    if (caps['manual_focus'] == true) {
      capabilities.add('Focus');
    }
    if (caps['outputs'] is Map &&
        (caps['outputs'] as Map).values.any((value) => value == true)) {
      capabilities.add('Output');
    }
    return capabilities;
  }

  static List<CameraFormatOption> formatOptions(Object? formats) {
    if (formats is! List) return const [];
    final options = <CameraFormatOption>[];
    final seen = <String>{};
    for (final format in formats) {
      if (format is! Map) continue;
      final width = _positiveInteger(format['w']);
      final height = _positiveInteger(format['h']);
      final rates = format['fps'];
      if (width == null || height == null || rates is! List) continue;
      for (final rate in rates) {
        final fps = _positiveInteger(rate);
        if (fps == null) continue;
        final value = '$width:$height:$fps';
        if (!seen.add(value)) continue;
        options.add((value: value, label: '$width×$height @ $fps fps'));
      }
    }
    return options;
  }

  static List<CameraLensOption> lensOptions(Object? lenses) {
    if (lenses is! List) return const [];
    final options = <CameraLensOption>[];
    final seen = <String>{};
    for (final lens in lenses) {
      if (lens is! Map) continue;
      final id = lens['id'];
      if (id is! String || id.trim().isEmpty || !seen.add(id)) continue;
      final facing = switch (lens['facing']) {
        'front' => 'front',
        'back' => 'back',
        'external' => 'external',
        _ => 'unknown',
      };
      options.add((id: id, label: '$id ($facing)', zoom: lens['zoom']));
    }
    return options;
  }

  static CameraLensOption? selectedLens(
    List<CameraLensOption> options,
    Object? currentId,
  ) {
    if (options.isEmpty) return null;
    for (final option in options) {
      if (option.id == currentId) return option;
    }
    return options.first;
  }

  static String? selectedLensValue(
    List<CameraLensOption> options,
    Object? currentId,
  ) => options.any((option) => option.id == currentId)
      ? currentId as String
      : null;

  static String? selectedFormatValue(
    Map<String, dynamic> current,
    List<CameraFormatOption> options,
  ) {
    final width = _positiveInteger(current['w']);
    final height = _positiveInteger(current['h']);
    final fps = _positiveInteger(current['fps_current']);
    if (width == null || height == null || fps == null) return null;
    final value = '$width:$height:$fps';
    return options.any((option) => option.value == value) ? value : null;
  }

  static double controlValue(
    Object? value,
    double fallback,
    (double, double) range,
  ) {
    final numeric = value is num ? value.toDouble() : fallback;
    return (numeric.isFinite ? numeric : fallback).clamp(range.$1, range.$2);
  }

  static String controlMode(Object? value) =>
      value == 'manual' ? 'manual' : 'auto';

  static int? _positiveInteger(Object? value) {
    if (value is! num ||
        !value.isFinite ||
        value <= 0 ||
        value != value.roundToDouble()) {
      return null;
    }
    return value.toInt();
  }

  static String healthSummary(HubCamera camera) {
    if (camera.warning != null) return camera.warning!;
    if (camera.outputStatus == 'offline') return 'Output offline';
    if (camera.thermal == 'high') return 'Thermal limit reached';
    if (camera.thermal == 'warm') return 'Running warm';
    if (camera.batteryPercent != null && camera.batteryPercent! <= 20) {
      return 'Battery low';
    }
    if (camera.networkQuality == 'poor') return 'Network unstable';
    return 'Healthy';
  }
}
