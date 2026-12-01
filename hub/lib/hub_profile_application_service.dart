import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';
import 'hub_profile.dart';
import 'hub_profile_planner.dart';

typedef HubProfileLutApply = Future<ZynkoResult<void>> Function(
  String cameraId,
  HubProfile profile,
  bool enabled,
  double intensity,
);

/// The safe outcome for applying one saved profile to one camera.
class HubProfileCameraOutcome {
  HubProfileCameraOutcome({
    required this.cameraId,
    required this.applied,
    required List<String> skippedFields,
    required List<ZynkoFailure> failures,
  }) : failures = List.unmodifiable(failures),
       skippedFields = List.unmodifiable(skippedFields);

  final String cameraId;
  final bool applied;
  final List<String> skippedFields;
  final List<ZynkoFailure> failures;

  String get summary {
    if (applied) {
      if (failures.isNotEmpty) {
        return 'Applied with errors: ${failures.map((issue) => issue.message).join('; ')}';
      }
      if (skippedFields.isNotEmpty) {
        return 'Applied; skipped ${skippedFields.join(', ')}';
      }
      return 'Applied';
    }
    if (failures.isNotEmpty) {
      return failures.map((issue) => issue.message).join('; ');
    }
    if (skippedFields.isNotEmpty) {
      return 'Not applied; skipped ${skippedFields.join(', ')}';
    }
    return 'Not applied';
  }
}

/// Per-camera outcomes for a profile operation, including partial success.
class HubProfileApplicationReport {
  HubProfileApplicationReport(Iterable<HubProfileCameraOutcome> outcomes)
    : outcomes = List.unmodifiable(outcomes);

  final List<HubProfileCameraOutcome> outcomes;

  List<String> get appliedCameraIds => [
    for (final outcome in outcomes)
      if (outcome.applied) outcome.cameraId,
  ];
}

/// Applies a saved profile to selected cameras and reports per-camera results.
class HubProfileApplicationService {
  HubProfileApplicationService({
    required this.profileFor,
    required this.cameraIds,
    required this.cameraFor,
    required this.saveCamera,
    required this.applyLut,
    required this.applySettings,
    required this.setLock,
    required this.notify,
    this.logger,
  });

  final HubProfile? Function(String profileId) profileFor;
  final List<String> Function(Iterable<String>? requested) cameraIds;
  final HubCamera? Function(String cameraId) cameraFor;
  final void Function(HubCamera camera) saveCamera;
  final HubProfileLutApply applyLut;
  final Future<ZynkoResult<void>> Function(String, Map<String, dynamic>)
  applySettings;
  final Future<ZynkoResult<void>> Function(String, String, bool) setLock;
  final void Function() notify;
  final ZynkoLogger? logger;

  Future<ZynkoResult<HubProfileApplicationReport>> apply(
    String profileId, {
    Iterable<String>? cameraIds,
    Iterable<String>? fieldNames,
  }) async {
    final profile = profileFor(profileId);
    if (profile == null) {
      return const ZynkoResult<HubProfileApplicationReport>.failure(
        ZynkoFailure(
          code: 'profile.not_found',
          message: 'Saved profile could not be found.',
        ),
      );
    }
    final selectedFields = fieldNames?.toSet();
    final targets = this.cameraIds(cameraIds);

    final outcomes = await Future.wait(
      targets.map(
        (cameraId) =>
            _applySafely(cameraId, profile, selectedFields: selectedFields),
      ),
    );
    notify();
    return ZynkoResult.success(HubProfileApplicationReport(outcomes));
  }

  Future<HubProfileCameraOutcome> _applySafely(
    String cameraId,
    HubProfile profile, {
    required Set<String>? selectedFields,
  }) async {
    try {
      return await _applyToCamera(
        cameraId,
        profile,
        selectedFields: selectedFields,
      );
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'profile.apply_failed',
        fields: {'cameraId': cameraId, 'profileId': profile.id},
        error: error,
        stackTrace: stackTrace,
      );
      const failure = ZynkoFailure(
        code: 'profile.apply_failed',
        message: 'Saved profile could not be applied to this camera.',
      );
      final camera = cameraFor(cameraId);
      if (camera != null) {
        saveCamera(
          camera.copyWith(
            profileResult: 'Not applied',
            warning: failure.message,
            clearError: true,
          ),
        );
      }
      return HubProfileCameraOutcome(
        cameraId: cameraId,
        applied: false,
        skippedFields: const [],
        failures: const [failure],
      );
    }
  }

  Future<HubProfileCameraOutcome> _applyToCamera(
    String cameraId,
    HubProfile profile, {
    required Set<String>? selectedFields,
  }) async {
    final camera = cameraFor(cameraId);
    if (camera == null) {
      return HubProfileCameraOutcome(
        cameraId: cameraId,
        applied: false,
        skippedFields: const [],
        failures: const [
          ZynkoFailure(
            code: 'camera.not_found',
            message: 'Camera was removed before the profile was applied.',
          ),
        ],
      );
    }
    if (camera.linkHandle == null) {
      const failure = ZynkoFailure(
        code: 'camera.not_connected',
        message: 'Camera is offline; the profile was not applied.',
      );
      saveCamera(
        camera.copyWith(
          warning: failure.message,
          profileResult: 'Not applied: camera offline',
        ),
      );
      return HubProfileCameraOutcome(
        cameraId: cameraId,
        applied: false,
        skippedFields: const [],
        failures: const [failure],
      );
    }

    final current = camera.stateJson == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(
            jsonDecode(camera.stateJson!) as Map<String, dynamic>,
          );
    final patch = selectedFields == null
        ? Map<String, dynamic>.from(profile.fields)
        : {
            for (final entry in profile.fields.entries)
              if (selectedFields.contains(entry.key)) entry.key: entry.value,
          };
    final trim = profile.cameraTrims[cameraId];
    if (trim != null) {
      if (trim.evOffset != 0 && patch['ev'] is num) {
        patch['ev'] = HubProfilePlanner.trimValue(
          (patch['ev'] as num).toDouble(),
          trim.evOffset,
          camera.capabilitiesJson,
          'ev',
        );
      }
      if (trim.wbKelvinOffset != 0 && patch['wb_kelvin'] is num) {
        patch['wb_kelvin'] = HubProfilePlanner.trimValue(
          (patch['wb_kelvin'] as num).toDouble(),
          trim.wbKelvinOffset,
          camera.capabilitiesJson,
          'wb_kelvin',
        );
      }
    }

    final profileLutEnabled = patch['lut_enabled'] as bool? ?? true;
    final profileLutIntensity =
        (patch['lut_intensity'] as num?)?.toDouble() ?? 1.0;
    patch.remove('lut_enabled');
    patch.remove('lut_intensity');
    final supportedFields = HubProfilePlanner.supportedStateFields(
      camera,
      current,
    );
    final skipped = <String>[
      ...patch.keys.where(
        (key) =>
            !supportedFields.contains(key) &&
            !const {
              'exposure_locked',
              'focus_locked',
              'wb_locked',
            }.contains(key),
      ),
    ];
    final controlPatch = <String, dynamic>{
      for (final entry in patch.entries)
        if (supportedFields.contains(entry.key) &&
            !const {
              'exposure_locked',
              'focus_locked',
              'wb_locked',
            }.contains(entry.key))
          entry.key: entry.value,
    };
    var didApply = false;
    final failures = <ZynkoFailure>[];
    void captureUnexpectedFailure(
      String code,
      String operation,
      Object error,
      StackTrace stackTrace,
    ) {
      logger?.log(
        Level.WARNING,
        'profile.$code.failed',
        fields: {'cameraId': cameraId, 'profileId': profile.id},
        error: error,
        stackTrace: stackTrace,
      );
      failures.add(
        ZynkoFailure(
          code: 'profile.$code.failed',
          message: 'The profile could not apply $operation to this camera.',
        ),
      );
    }

    if (profile.lutSha256 != null) {
      try {
        final result = await applyLut(
          cameraId,
          profile,
          profileLutEnabled,
          profileLutIntensity,
        );
        result.fold(
          success: (_) => didApply = true,
          failure: (failure) {
            failures.add(failure);
            skipped.add('LUT');
          },
        );
      } catch (error, stackTrace) {
        captureUnexpectedFailure('lut', 'the LUT', error, stackTrace);
        skipped.add('LUT');
      }
    }
    if (controlPatch.isNotEmpty) {
      try {
        final result = await applySettings(cameraId, controlPatch);
        result.fold(
          success: (_) => didApply = true,
          failure: (failure) {
            failures.add(failure);
            skipped.addAll(controlPatch.keys);
          },
        );
      } catch (error, stackTrace) {
        captureUnexpectedFailure(
          'settings',
          'camera settings',
          error,
          stackTrace,
        );
        skipped.addAll(controlPatch.keys);
      }
    }
    for (final lock in const {
      'exposure_locked': 'exposure',
      'focus_locked': 'focus',
      'wb_locked': 'white_balance',
    }.entries) {
      if (!patch.containsKey(lock.key)) continue;
      try {
        final result = await setLock(
          cameraId,
          lock.value,
          patch[lock.key] == true,
        );
        result.fold(
          success: (_) => didApply = true,
          failure: (failure) {
            failures.add(failure);
            skipped.add(lock.key);
          },
        );
      } catch (error, stackTrace) {
        captureUnexpectedFailure('lock', 'camera locks', error, stackTrace);
        skipped.add(lock.key);
      }
    }

    final skippedFields = skipped.toSet().toList()..sort();
    if (!didApply && failures.isEmpty) {
      failures.add(
        ZynkoFailure(
          code: skippedFields.isEmpty
              ? 'profile.no_changes'
              : 'profile.no_supported_fields',
          message: skippedFields.isEmpty
              ? 'The profile had no applicable changes for this camera.'
              : 'No supported profile fields could be applied to this camera.',
        ),
      );
    }
    final latest = cameraFor(cameraId);
    if (latest != null) {
      final profileResult = didApply
          ? skippedFields.isEmpty
                ? 'Applied'
                : 'Applied; skipped ${skippedFields.join(', ')}'
          : skippedFields.isEmpty
          ? 'Not applied'
          : 'Not applied; skipped ${skippedFields.join(', ')}';
      saveCamera(
        latest.copyWith(
          profileResult: profileResult,
          warning: failures.isNotEmpty
              ? failures.map((failure) => failure.message).join('; ')
              : skipped.isEmpty
              ? latest.warning
              : 'Skipped profile fields: ${skipped.toSet().join(', ')}',
          clearError: true,
        ),
      );
    } else {
      failures.add(
        const ZynkoFailure(
          code: 'camera.not_found',
          message: 'Camera was removed while applying the profile.',
        ),
      );
    }
    return HubProfileCameraOutcome(
      cameraId: cameraId,
      applied: didApply,
      skippedFields: skippedFields,
      failures: failures,
    );
  }
}
