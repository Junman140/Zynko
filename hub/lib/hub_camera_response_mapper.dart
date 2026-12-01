import 'dart:convert';

/// Converts camera protocol envelopes and native health payloads into Hub
/// domain values. Keeps wire-format quirks out of controller policy.
class HubCameraResponseMapper {
  const HubCameraResponseMapper._();

  static Map<String, dynamic> decodePayload(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Camera response must be a JSON object');
    }
    final envelope = Map<String, dynamic>.from(decoded);
    if (envelope['ok'] == false) {
      final error = envelope['error'];
      final detail = error is Map
          ? (error['detail'] ?? error['code'] ?? 'request rejected')
          : 'request rejected';
      throw StateError(detail.toString());
    }
    final payload = envelope.containsKey('payload')
        ? envelope['payload']
        : envelope;
    if (payload is Map) return Map<String, dynamic>.from(payload);
    if (payload is String) {
      final nested = jsonDecode(payload);
      if (nested is Map) return Map<String, dynamic>.from(nested);
    }
    return const <String, dynamic>{};
  }

  static HubCameraHealthValues health(Map<String, dynamic> payload) {
    final battery = payload['battery'];
    final batteryValue = battery is Map ? battery['percent'] : null;
    final batteryPercent =
        batteryValue is num &&
            batteryValue.isFinite &&
            batteryValue >= 0 &&
            batteryValue <= 100
        ? batteryValue.round()
        : null;
    final thermal = switch (payload['thermal']?.toString()) {
      'serious' => 'high',
      'critical' => 'critical',
      'fair' => 'warm',
      'nominal' => 'normal',
      _ => null,
    };
    final nativeWarnings = payload['warnings'] is List
        ? (payload['warnings'] as List)
              .whereType<String>()
              .where((warning) => warning.isNotEmpty)
              .toList()
        : const <String>[];
    final network = payload['network'];
    final networkQuality = switch (network is Map ? network['quality'] : null) {
      'good' => 'good',
      'fair' => 'fair',
      'poor' => 'poor',
      'unknown' => 'unknown',
      _ => null,
    };
    final warning = nativeWarnings.isNotEmpty
        ? _safeWarning(nativeWarnings.first)
        : thermal == 'critical' || thermal == 'high'
        ? 'Thermal ${thermal == 'critical' ? 'critical' : 'warning'}'
        : batteryPercent != null && batteryPercent <= 10
        ? 'Battery critical'
        : batteryPercent != null && batteryPercent <= 20
        ? 'Battery low'
        : networkQuality == 'poor'
        ? 'Network unstable'
        : null;

    return HubCameraHealthValues(
      batteryPercent: batteryPercent,
      clearBatteryPercent:
          battery is Map &&
          battery.containsKey('percent') &&
          batteryPercent == null,
      thermal: thermal,
      clearThermal: payload.containsKey('thermal'),
      networkQuality: networkQuality,
      clearNetworkQuality: network is Map,
      warning: warning,
      clearWarning: warning == null,
    );
  }

  static String _safeWarning(String warning) => switch (warning) {
    'Battery critical' => 'Battery critical',
    'Battery low' => 'Battery low',
    'Thermal serious' => 'Thermal warning',
    'Thermal critical' => 'Thermal critical',
    'Low Power Mode enabled' => 'Low Power Mode enabled',
    'Identify could not be changed on the camera.' =>
      'Identify could not be changed on the camera.',
    'A remote LUT operation failed. Please retry.' =>
      'A remote LUT operation failed. Please retry.',
    _ => 'Camera reported a warning.',
  };

  static String outputStatus(Map<String, dynamic> output) {
    final values = output.values.map((value) => value.toString()).toSet();
    if (values.contains('error')) return 'error';
    if (values.any((value) => value == 'on' || value == 'starting')) {
      return 'live';
    }
    return 'idle';
  }
}

class HubCameraHealthValues {
  const HubCameraHealthValues({
    required this.batteryPercent,
    required this.clearBatteryPercent,
    required this.thermal,
    required this.clearThermal,
    required this.networkQuality,
    required this.clearNetworkQuality,
    required this.warning,
    required this.clearWarning,
  });

  final int? batteryPercent;
  final bool clearBatteryPercent;
  final String? thermal;
  final bool clearThermal;
  final String? networkQuality;
  final bool clearNetworkQuality;
  final String? warning;
  final bool clearWarning;
}
