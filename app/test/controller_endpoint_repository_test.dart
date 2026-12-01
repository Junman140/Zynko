import 'package:camera_app/controller_credential_store.dart';
import 'package:camera_app/controller_endpoint_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('restores endpoint settings and looks up the vault token', () async {
    SharedPreferences.setMockInitialValues({
      'controller_hub_host': '10.0.0.9',
      'controller_hub_port': 9472,
      'controller_hub_fingerprint': 'AA' * 32,
      'controller_device_id': 'controller-device',
    });
    final credentials = MemoryControllerCredentialStore();
    await credentials.writeHubToken('AA' * 32, 'restored-token');
    final repository = ControllerEndpointRepository(
      credentialStore: credentials,
    );

    final result = await repository.load(generatedDeviceId: 'generated-id');

    expect(
      result.fold(
        success: (value) => value.host,
        failure: (failure) => failure.message,
      ),
      '10.0.0.9',
    );
    final settings = result.fold(
      success: (value) => value,
      failure: (failure) => fail('Unexpected failure: ${failure.code}'),
    );
    expect(settings.port, 9472);
    expect(settings.fingerprint, 'AA' * 32);
    expect(settings.deviceId, 'controller-device');
    expect(settings.token, 'restored-token');
  });

  test('stores credentials separately from endpoint preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final credentials = MemoryControllerCredentialStore();
    final repository = ControllerEndpointRepository(
      credentialStore: credentials,
    );

    final credentialResult = await repository.storeToken(
      fingerprint: 'bb' * 32,
      token: 'private-token',
    );
    final saveResult = await repository.save(
      host: ' 10.0.0.12 ',
      port: 9471,
      fingerprint: 'bb' * 32,
      deviceId: 'controller-device',
    );
    final preferences = await SharedPreferences.getInstance();

    expect(credentialResult, isA<ZynkoSuccess<void>>());
    expect(saveResult, isA<ZynkoSuccess<void>>());
    expect(await credentials.readHubToken('bb' * 32), 'private-token');
    expect(preferences.getString('controller_hub_host'), '10.0.0.12');
    expect(preferences.getInt('controller_hub_port'), 9471);
    expect(preferences.getString('controller_device_id'), 'controller-device');
    expect(preferences.getString('controller_hub_fingerprint'), 'bb' * 32);
  });

  test(
    'returns safe typed failures and logs credential restore errors',
    () async {
      final diagnostics = DiagnosticsService();
      final repository = ControllerEndpointRepository(
        credentialStore: _FailingCredentialStore(),
        preferencesProvider: () async {
          SharedPreferences.setMockInitialValues({
            'controller_hub_fingerprint': 'cc' * 32,
          });
          return SharedPreferences.getInstance();
        },
        diagnostics: diagnostics,
      );

      final result = await repository.load(generatedDeviceId: 'device');

      expect(result, isA<ZynkoFailureResult<ControllerEndpointSettings>>());
      final failure =
          (result as ZynkoFailureResult<ControllerEndpointSettings>).failure;
      expect(failure.code, 'controller.endpoint_restore_failed');
      expect(
        failure.message,
        'Saved Hub connection settings could not be loaded.',
      );
      expect(
        diagnostics.events.single.event,
        'controller.endpoint_restore_failed',
      );
    },
  );

  test('refuses to continue when the secure token store fails', () async {
    final diagnostics = DiagnosticsService();
    final repository = ControllerEndpointRepository(
      credentialStore: _FailingCredentialStore(),
      diagnostics: diagnostics,
    );

    final result = await repository.storeToken(
      fingerprint: 'dd' * 32,
      token: 'do-not-persist',
    );

    expect(result, isA<ZynkoFailureResult<void>>());
    final failure = (result as ZynkoFailureResult<void>).failure;
    expect(failure.code, 'controller.credential_store_failed');
    expect(failure.message, 'The secure Hub credential could not be saved.');
    expect(
      diagnostics.events.single.event,
      'controller.credential_store_failed',
    );
  });

  test(
    'returns a safe typed error when endpoint settings cannot be saved',
    () async {
      final diagnostics = DiagnosticsService();
      final repository = ControllerEndpointRepository(
        credentialStore: MemoryControllerCredentialStore(),
        preferencesProvider: () async => throw StateError('disk unavailable'),
        diagnostics: diagnostics,
      );

      final result = await repository.save(
        host: '10.0.0.1',
        port: 9471,
        fingerprint: 'ee' * 32,
        deviceId: 'controller-device',
      );

      expect(result, isA<ZynkoFailureResult<void>>());
      final failure = (result as ZynkoFailureResult<void>).failure;
      expect(failure.code, 'controller.endpoint_save_failed');
      expect(failure.message, 'Hub connection settings could not be saved.');
      expect(
        diagnostics.events.single.event,
        'controller.endpoint_save_failed',
      );
    },
  );
}

class _FailingCredentialStore implements ControllerCredentialStore {
  @override
  Future<String?> readHubToken(String fingerprint) async =>
      throw StateError('vault unavailable');

  @override
  Future<void> writeHubToken(String fingerprint, String token) async =>
      throw StateError('vault unavailable');

  @override
  Future<void> deleteHubToken(String fingerprint) async =>
      throw StateError('vault unavailable');
}
