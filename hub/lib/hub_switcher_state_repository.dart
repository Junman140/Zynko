import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

abstract interface class HubSwitcherStateRepository {
  Future<Map<String, dynamic>?> load();

  Future<void> save(Map<String, dynamic> state);
}

class SharedPreferencesHubSwitcherStateRepository
    implements HubSwitcherStateRepository {
  const SharedPreferencesHubSwitcherStateRepository({
    this.key = 'hub_switcher_state_v1',
  });

  final String key;

  @override
  Future<Map<String, dynamic>?> load() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(key);
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    return Map<String, dynamic>.from(decoded);
  }

  @override
  Future<void> save(Map<String, dynamic> state) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(key, jsonEncode(state));
  }
}
