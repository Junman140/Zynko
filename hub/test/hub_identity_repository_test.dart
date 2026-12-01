import 'package:control_hub/hub_identity_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('restores and normalizes a persisted hub identity', () async {
    SharedPreferences.setMockInitialValues({'hub_stable_id': '  hub-saved  '});
    final repository = _repository();

    expect(await repository.loadOrCreate('hub-process'), 'hub-saved');
  });

  test(
    'creates and persists an identity when no saved identity exists',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repository = _repository();

      expect(await repository.loadOrCreate('hub-process'), 'hub-process');
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('hub_stable_id'), 'hub-process');
    },
  );

  test(
    'returns the process identity and logs when preference storage fails',
    () async {
      final diagnostics = DiagnosticsService();
      final repository = SharedPreferencesHubIdentityRepository(
        preferencesProvider: () async =>
            throw StateError('preferences offline'),
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      );

      expect(await repository.loadOrCreate('hub-process'), 'hub-process');
      expect(
        diagnostics.events.map((event) => event.event),
        contains('hub_id.restore_failed'),
      );
    },
  );
}

SharedPreferencesHubIdentityRepository _repository() =>
    SharedPreferencesHubIdentityRepository(
      logger: ZynkoLogger(diagnostics: DiagnosticsService(), name: 'test'),
    );
