import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

abstract interface class HubIdentityRepository {
  Future<String> loadOrCreate(String processLocalId);
}

/// Persists the hub identity while preserving an in-process fallback on error.
class SharedPreferencesHubIdentityRepository implements HubIdentityRepository {
  const SharedPreferencesHubIdentityRepository({
    this.preferencesProvider = SharedPreferences.getInstance,
    required this.logger,
  });

  final Future<SharedPreferences> Function() preferencesProvider;
  final ZynkoLogger logger;

  @override
  Future<String> loadOrCreate(String processLocalId) async {
    try {
      final preferences = await preferencesProvider();
      final saved = preferences.getString('hub_stable_id')?.trim();
      if (saved != null && saved.isNotEmpty) return saved;
      await preferences.setString('hub_stable_id', processLocalId);
    } catch (error, stackTrace) {
      logger.log(
        Level.WARNING,
        'hub_id.restore_failed',
        error: error,
        stackTrace: stackTrace,
      );
      // Keep the process-local id if preference storage is unavailable.
    }
    return processLocalId;
  }
}
