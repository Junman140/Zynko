import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class ControllerCredentialStore {
  Future<String?> readHubToken(String fingerprint);
  Future<void> writeHubToken(String fingerprint, String token);
  Future<void> deleteHubToken(String fingerprint);
}

/// Keeps the remote Hub pairing token in the platform credential vault.
class FlutterSecureControllerCredentialStore
    implements ControllerCredentialStore {
  FlutterSecureControllerCredentialStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          FlutterSecureStorage(
            mOptions: const MacOsOptions(usesDataProtectionKeychain: false),
          );

  final FlutterSecureStorage _storage;

  static String _tokenKey(String fingerprint) =>
      'zynko.controller.hub-token.v1.${fingerprint.trim().toLowerCase()}';

  @override
  Future<String?> readHubToken(String fingerprint) =>
      _storage.read(key: _tokenKey(fingerprint));

  @override
  Future<void> writeHubToken(String fingerprint, String token) =>
      _storage.write(key: _tokenKey(fingerprint), value: token);

  @override
  Future<void> deleteHubToken(String fingerprint) =>
      _storage.delete(key: _tokenKey(fingerprint));
}

/// In-memory store for tests and local harnesses.
class MemoryControllerCredentialStore implements ControllerCredentialStore {
  final Map<String, String> _tokens = {};

  @override
  Future<String?> readHubToken(String fingerprint) async =>
      _tokens[fingerprint.trim().toLowerCase()];

  @override
  Future<void> writeHubToken(String fingerprint, String token) async {
    _tokens[fingerprint.trim().toLowerCase()] = token;
  }

  @override
  Future<void> deleteHubToken(String fingerprint) async {
    _tokens.remove(fingerprint.trim().toLowerCase());
  }
}
