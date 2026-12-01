import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'controller_credential_store.dart';

class ControllerEndpointSettings {
  const ControllerEndpointSettings({
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.deviceId,
    required this.token,
  });

  final String host;
  final int port;
  final String fingerprint;
  final String deviceId;
  final String? token;
}

/// Persists the controller's Hub endpoint and retrieves its vault-backed token.
class ControllerEndpointRepository {
  ControllerEndpointRepository({
    required this.credentialStore,
    Future<SharedPreferences> Function()? preferencesProvider,
    DiagnosticsService? diagnostics,
  }) : _preferencesProvider =
           preferencesProvider ?? SharedPreferences.getInstance,
       _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'camera.controller_endpoint',
             );

  static const _hostKey = 'controller_hub_host';
  static const _portKey = 'controller_hub_port';
  static const _fingerprintKey = 'controller_hub_fingerprint';
  static const _deviceIdKey = 'controller_device_id';

  final ControllerCredentialStore credentialStore;
  final Future<SharedPreferences> Function() _preferencesProvider;
  final ZynkoLogger? _logger;

  Future<ZynkoResult<ControllerEndpointSettings>> load({
    required String generatedDeviceId,
  }) async {
    try {
      final preferences = await _preferencesProvider();
      final fingerprint = preferences.getString(_fingerprintKey) ?? '';
      final token = fingerprint.trim().isEmpty
          ? null
          : await credentialStore.readHubToken(fingerprint);
      return ZynkoResult.success(
        ControllerEndpointSettings(
          host: preferences.getString(_hostKey) ?? '',
          port: preferences.getInt(_portKey) ?? 9471,
          fingerprint: fingerprint,
          deviceId: preferences.getString(_deviceIdKey) ?? generatedDeviceId,
          token: token,
        ),
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'controller.endpoint_restore_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.endpoint_restore_failed',
          message: 'Saved Hub connection settings could not be loaded.',
        ),
      );
    }
  }

  Future<ZynkoResult<void>> save({
    required String host,
    required int port,
    required String fingerprint,
    required String deviceId,
  }) async {
    try {
      final preferences = await _preferencesProvider();
      if (!await preferences.setString(_hostKey, host.trim()) ||
          !await preferences.setInt(_portKey, port) ||
          !await preferences.setString(_fingerprintKey, fingerprint) ||
          !await preferences.setString(_deviceIdKey, deviceId)) {
        throw StateError('Shared preferences rejected controller settings.');
      }
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'controller.endpoint_save_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.endpoint_save_failed',
          message: 'Hub connection settings could not be saved.',
        ),
      );
    }
  }

  Future<ZynkoResult<void>> storeToken({
    required String fingerprint,
    required String token,
  }) async {
    try {
      await credentialStore.writeHubToken(fingerprint, token);
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      _logger?.log(
        Level.SEVERE,
        'controller.credential_store_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.credential_store_failed',
          message: 'The secure Hub credential could not be saved.',
        ),
      );
    }
  }
}
