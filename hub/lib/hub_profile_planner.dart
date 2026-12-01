import 'dart:convert';

import 'hub_camera.dart';

/// Pure helpers for resolving profile values against a camera's capabilities.
class HubProfilePlanner {
  const HubProfilePlanner._();

  static double trimValue(
    double value,
    double offset,
    String? capabilitiesJson,
    String field,
  ) {
    var result = value + offset;
    if (capabilitiesJson == null) return result;
    try {
      final capabilities = jsonDecode(capabilitiesJson) as Map;
      final range = capabilities[field];
      if (range is List &&
          range.length >= 2 &&
          range[0] is num &&
          range[1] is num) {
        result = result
            .clamp((range[0] as num).toDouble(), (range[1] as num).toDouble())
            .toDouble();
      }
    } on FormatException {
      // The camera will report unsupported/malformed values during apply.
    } on TypeError {
      // A decoded capabilities payload with the wrong shape is not trusted.
    }
    return result;
  }

  static Set<String> supportedStateFields(
    HubCamera camera,
    Map<String, dynamic> current,
  ) {
    if (camera.capabilitiesJson != null) {
      try {
        final caps = Map<String, dynamic>.from(
          jsonDecode(camera.capabilitiesJson!) as Map,
        );
        final supported = <String>{};
        final lenses = caps['lenses'];
        if (lenses is List && lenses.isNotEmpty) {
          supported.addAll({'lens', 'zoom'});
        }
        if (caps.containsKey('iso')) {
          supported.addAll({'iso', 'exposure_mode', 'exposure_locked'});
        }
        if (caps.containsKey('shutter_us')) {
          supported.addAll({'shutter_us', 'exposure_mode', 'exposure_locked'});
        }
        if (caps.containsKey('ev')) supported.add('ev');
        if (caps.containsKey('wb_kelvin')) {
          supported.addAll({'wb_mode', 'wb_kelvin', 'tint', 'wb_locked'});
        }
        if (caps['manual_focus'] == true) {
          supported.addAll({'focus_mode', 'focus_pos', 'focus_locked'});
        }
        return supported;
      } on FormatException {
        return const <String>{};
      } on TypeError {
        return const <String>{};
      }
    }
    return current.keys.toSet();
  }
}
