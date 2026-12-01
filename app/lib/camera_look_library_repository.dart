import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'camera_look_profile.dart';
import 'lut/cube_lut.dart';

enum CameraLookRestoreIssue { assetUnavailable, invalidAsset }

class CameraLookLibrarySnapshot {
  const CameraLookLibrarySnapshot({
    required this.profiles,
    this.activeLutSha256,
    this.activeLut,
    this.lutEnabled = true,
    this.lutIntensity = 1,
    this.restoreIssue,
  });

  final List<CameraLookProfile> profiles;
  final String? activeLutSha256;
  final CubeLut? activeLut;
  final bool lutEnabled;
  final double lutIntensity;
  final CameraLookRestoreIssue? restoreIssue;
}

/// Persists saved looks and owns loading their content-addressed LUT assets.
class CameraLookLibraryRepository {
  CameraLookLibraryRepository({
    Future<SharedPreferences> Function()? preferencesProvider,
    Future<ContentAddressedAssetStore> Function()? assetStoreProvider,
    DiagnosticsService? diagnostics,
  }) : _preferencesProvider =
           preferencesProvider ?? SharedPreferences.getInstance,
       _assetStoreProvider =
           assetStoreProvider ??
           (() => ContentAddressedAssetStore.forApplication(
             pathSegments: const ['zynko', 'looks', 'luts'],
             extension: 'cube',
           )),
       _logger = diagnostics == null
           ? null
           : ZynkoLogger(diagnostics: diagnostics, name: 'camera.look_library');

  static const _profilesKey = 'camera_saved_looks';
  static const _activeLutKey = 'camera_active_lut_sha256';
  static const _lutEnabledKey = 'camera_lut_enabled';
  static const _lutIntensityKey = 'camera_lut_intensity';

  final Future<SharedPreferences> Function() _preferencesProvider;
  final Future<ContentAddressedAssetStore> Function() _assetStoreProvider;
  final ZynkoLogger? _logger;

  Future<CameraLookLibrarySnapshot> load() async {
    final preferences = await _preferencesProvider();
    final profiles = <CameraLookProfile>[];
    final encodedProfiles = preferences.getStringList(_profilesKey) ?? const [];
    for (var index = 0; index < encodedProfiles.length; index++) {
      final encoded = encodedProfiles[index];
      try {
        final decoded = jsonDecode(encoded);
        if (decoded is Map) {
          profiles.add(
            CameraLookProfile.fromJson(Map<String, dynamic>.from(decoded)),
          );
        }
      } catch (error, stackTrace) {
        _logger?.log(
          Level.WARNING,
          'look.profile_restore_failed',
          fields: {'profileIndex': index},
          error: error,
          stackTrace: stackTrace,
        );
        // Keep valid looks even when an older entry is malformed.
      }
    }

    final activeHash = preferences.getString(_activeLutKey);
    if (activeHash == null) {
      return CameraLookLibrarySnapshot(profiles: profiles);
    }
    final enabled = preferences.getBool(_lutEnabledKey) ?? true;
    final intensity = preferences.getDouble(_lutIntensityKey) ?? 1.0;
    try {
      final bytes = await (await _assetStoreProvider()).load(activeHash);
      if (bytes == null) {
        _logger?.log(Level.WARNING, 'look.active_lut_missing');
        return CameraLookLibrarySnapshot(
          profiles: profiles,
          activeLutSha256: activeHash,
          lutEnabled: enabled,
          lutIntensity: intensity,
          restoreIssue: CameraLookRestoreIssue.assetUnavailable,
        );
      }
      return CameraLookLibrarySnapshot(
        profiles: profiles,
        activeLutSha256: activeHash,
        activeLut: CubeLut.parse(utf8.decode(bytes)),
        lutEnabled: enabled,
        lutIntensity: intensity,
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'look.active_lut_restore_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return CameraLookLibrarySnapshot(
        profiles: profiles,
        activeLutSha256: activeHash,
        lutEnabled: enabled,
        lutIntensity: intensity,
        restoreIssue: CameraLookRestoreIssue.invalidAsset,
      );
    }
  }

  Future<void> saveProfiles(List<CameraLookProfile> profiles) async {
    final preferences = await _preferencesProvider();
    await preferences.setStringList(_profilesKey, [
      for (final profile in profiles) jsonEncode(profile.toJson()),
    ]);
  }

  Future<String> saveLutAsset(Uint8List bytes) async =>
      (await _assetStoreProvider()).save(bytes);

  Future<CubeLut?> loadLut(String sha256) async {
    final bytes = await (await _assetStoreProvider()).load(sha256);
    if (bytes == null) return null;
    return CubeLut.parse(utf8.decode(bytes));
  }

  Future<void> saveActiveLut({
    required String sha256,
    required bool enabled,
    required double intensity,
  }) async {
    final preferences = await _preferencesProvider();
    await preferences.setString(_activeLutKey, sha256);
    await preferences.setBool(_lutEnabledKey, enabled);
    await preferences.setDouble(_lutIntensityKey, intensity);
  }

  Future<void> saveLutSettings({bool? enabled, double? intensity}) async {
    final preferences = await _preferencesProvider();
    if (enabled != null) await preferences.setBool(_lutEnabledKey, enabled);
    if (intensity != null) {
      await preferences.setDouble(_lutIntensityKey, intensity);
    }
  }
}
