import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class HubCredentialStore {
  Future<String?> readCameraToken(String cameraId);
  Future<void> writeCameraToken(String cameraId, String token);
  Future<void> deleteCameraToken(String cameraId);
}

/// Stores camera pairing tokens through the platform credential vault.
///
/// iOS and Android use Keychain and Android Keystore-backed encryption;
/// Windows uses DPAPI/Credential Manager. macOS uses the legacy Keychain
/// interface so distribution does not require Keychain Sharing entitlements.
class FlutterSecureHubCredentialStore implements HubCredentialStore {
  FlutterSecureHubCredentialStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          FlutterSecureStorage(
            mOptions: const MacOsOptions(usesDataProtectionKeychain: false),
          );

  final FlutterSecureStorage _storage;

  static String _key(String cameraId) =>
      'zynko.hub.camera-token.v1.${base64Url.encode(utf8.encode(cameraId))}';

  @override
  Future<String?> readCameraToken(String cameraId) =>
      _storage.read(key: _key(cameraId));

  @override
  Future<void> writeCameraToken(String cameraId, String token) =>
      _storage.write(key: _key(cameraId), value: token);

  @override
  Future<void> deleteCameraToken(String cameraId) =>
      _storage.delete(key: _key(cameraId));
}

/// Isolated credential store for tests and non-platform harnesses.
class MemoryHubCredentialStore implements HubCredentialStore {
  final Map<String, String> _tokens = {};

  @override
  Future<String?> readCameraToken(String cameraId) async => _tokens[cameraId];

  @override
  Future<void> writeCameraToken(String cameraId, String token) async {
    _tokens[cameraId] = token;
  }

  @override
  Future<void> deleteCameraToken(String cameraId) async {
    _tokens.remove(cameraId);
  }
}
