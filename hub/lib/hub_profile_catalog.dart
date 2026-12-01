import 'dart:async';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_profile.dart';
import 'hub_profile_repository.dart';

/// Owns profile validation, edits, persistence, and change notifications.
class HubProfileCatalog {
  HubProfileCatalog({required this.repository, ZynkoLogger? logger})
    : _logger =
          logger ??
          ZynkoLogger(
            diagnostics: DiagnosticsService(),
            name: 'hub_profile_catalog',
          );

  final HubProfileRepository repository;
  final ZynkoLogger _logger;
  final List<HubProfile> _profiles = <HubProfile>[];
  final StreamController<List<HubProfile>> _changes =
      StreamController<List<HubProfile>>.broadcast();

  Stream<List<HubProfile>> get changes => _changes.stream;

  List<HubProfile> get profiles => List<HubProfile>.unmodifiable(_profiles);

  HubProfile? byId(String id) {
    for (final profile in _profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  Future<ZynkoResult<void>> load() async {
    try {
      final restored = await repository.load();
      _profiles
        ..clear()
        ..addAll(restored);
      _emit();
      return const ZynkoResult<void>.success(null);
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'profile.load_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'profile.load_failed',
          message: 'Saved profiles could not be loaded.',
        ),
      );
    }
  }

  Future<ZynkoResult<void>> save(
    String name, {
    required Map<String, dynamic> fields,
    String? id,
    String? lutSha256,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'profile.invalid_name',
          message: 'Enter a name for this profile.',
        ),
      );
    }
    final normalized = <String, dynamic>{
      for (final entry in fields.entries) entry.key: entry.value,
    };
    return _persistMutation(() {
      final previousIndex = id == null
          ? -1
          : _profiles.indexWhere((profile) => profile.id == id);
      final profile = HubProfile(
        id: id ?? 'profile-${DateTime.now().microsecondsSinceEpoch}',
        name: trimmed,
        fields: normalized,
        updatedAt: DateTime.now(),
        lutSha256: lutSha256,
        cameraTrims: previousIndex < 0
            ? const {}
            : _profiles[previousIndex].cameraTrims,
      );
      final existingIndex = _profiles.indexWhere(
        (item) => item.id == profile.id,
      );
      if (existingIndex >= 0) {
        _profiles[existingIndex] = profile;
      } else {
        _profiles.add(profile);
      }
    });
  }

  Future<ZynkoResult<void>> setCameraTrims(
    String profileId,
    Map<String, ProfileCameraTrim> cameraTrims,
  ) async {
    final index = _profiles.indexWhere((profile) => profile.id == profileId);
    if (index == -1) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'profile.not_found',
          message: 'This saved profile no longer exists.',
        ),
      );
    }
    for (final trim in cameraTrims.values) {
      if (!trim.evOffset.isFinite ||
          trim.evOffset.abs() > 3 ||
          !trim.wbKelvinOffset.isFinite ||
          trim.wbKelvinOffset.abs() > 1500) {
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'profile.invalid_trim',
            message: 'A camera trim is outside its allowed range.',
          ),
        );
      }
    }
    return _persistMutation(() {
      final profile = _profiles[index];
      final savedTrims = <String, ProfileCameraTrim>{
        for (final entry in cameraTrims.entries)
          if (!entry.value.isZero) entry.key: entry.value,
      };
      _profiles[index] = HubProfile(
        id: profile.id,
        name: profile.name,
        fields: profile.fields,
        updatedAt: DateTime.now(),
        lutSha256: profile.lutSha256,
        cameraTrims: savedTrims,
      );
    });
  }

  Future<ZynkoResult<void>> delete(String id) async {
    final index = _profiles.indexWhere((profile) => profile.id == id);
    if (index == -1) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'profile.not_found',
          message: 'This saved profile no longer exists.',
        ),
      );
    }
    return _persistMutation(() => _profiles.removeAt(index));
  }

  Future<ZynkoResult<void>> _persistMutation(void Function() mutate) async {
    final previous = List<HubProfile>.of(_profiles);
    mutate();
    try {
      await repository.save(profiles);
      _emit();
      return const ZynkoResult<void>.success(null);
    } catch (error, stackTrace) {
      _profiles
        ..clear()
        ..addAll(previous);
      _logger.log(
        Level.WARNING,
        'profile.persist_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'profile.persist_failed',
          message: 'The profile could not be saved. Try again.',
        ),
      );
    }
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(profiles);
  }

  Future<void> dispose() => _changes.close();
}
