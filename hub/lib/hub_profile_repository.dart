import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'hub_profile.dart';

abstract interface class HubProfileRepository {
  Future<List<HubProfile>> load();

  Future<void> save(List<HubProfile> profiles);
}

class SharedPreferencesHubProfileRepository implements HubProfileRepository {
  const SharedPreferencesHubProfileRepository({
    this.key = 'hub_saved_profiles',
  });

  final String key;

  @override
  Future<List<HubProfile>> load() async {
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getStringList(key) ?? const <String>[];
    return saved
        .map((entry) => jsonDecode(entry))
        .whereType<Map<String, dynamic>>()
        .map(HubProfile.fromJson)
        .toList(growable: false);
  }

  @override
  Future<void> save(List<HubProfile> profiles) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      key,
      profiles.map((profile) => jsonEncode(profile.toJson())).toList(),
    );
  }
}
