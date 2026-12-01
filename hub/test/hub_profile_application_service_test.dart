import 'package:flutter_test/flutter_test.dart';
import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_profile.dart';
import 'package:control_hub/hub_profile_application_service.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  HubCamera camera({BigInt? handle}) =>
      HubCamera(
          cameraId: 'cam-1',
          name: 'Camera',
          host: '127.0.0.1',
          port: 9471,
          source: 'manual',
          model: 'test',
          platform: 'android',
          proto: 1,
          paired: true,
        )
        ..linkHandle = handle
        ..stateJson = '{"iso":100}';

  test(
    'applies selected supported fields and records skipped fields',
    () async {
      final cameras = {'cam-1': camera(handle: BigInt.one)};
      final patches = <Map<String, dynamic>>[];
      var notified = false;
      final profile = HubProfile(
        id: 'profile-1',
        name: 'Studio',
        fields: const {'iso': 400, 'unsupported': true},
        updatedAt: DateTime.utc(2026),
      );
      final service = HubProfileApplicationService(
        profileFor: (id) => id == profile.id ? profile : null,
        cameraIds: (requested) =>
            requested?.toList() ?? cameras.keys.toList(growable: false),
        cameraFor: (id) => cameras[id],
        saveCamera: (value) => cameras[value.cameraId] = value,
        applyLut: (_, _, _, _) async => const ZynkoResult.success(null),
        applySettings: (_, patch) async {
          patches.add(patch);
          return const ZynkoResult.success(null);
        },
        setLock: (_, _, _) async => const ZynkoResult.success(null),
        notify: () => notified = true,
      );

      final result = await service.apply(
        'profile-1',
        cameraIds: const ['cam-1'],
        fieldNames: const ['iso', 'unsupported'],
      );
      final report = _report(result);

      expect(report.appliedCameraIds, ['cam-1']);
      expect(report.outcomes.single.summary, 'Applied; skipped unsupported');
      expect(patches, [
        const {'iso': 400},
      ]);
      expect(cameras['cam-1']!.profileResult, 'Applied; skipped unsupported');
      expect(cameras['cam-1']!.warning, 'Skipped profile fields: unsupported');
      expect(notified, isTrue);
    },
  );

  test('marks offline cameras and reports no successful application', () async {
    final cameras = {'cam-1': camera()};
    final service = HubProfileApplicationService(
      profileFor: (_) => HubProfile(
        id: 'profile-1',
        name: 'Studio',
        fields: const {'iso': 400},
        updatedAt: DateTime.utc(2026),
      ),
      cameraIds: (_) => const ['cam-1'],
      cameraFor: (id) => cameras[id],
      saveCamera: (value) => cameras[value.cameraId] = value,
      applyLut: (_, _, _, _) async => const ZynkoResult.success(null),
      applySettings: (_, _) async => fail('must not apply offline'),
      setLock: (_, _, _) async => fail('must not apply offline'),
      notify: () {},
    );

    final result = await service.apply('profile-1');
    final outcome = _report(result).outcomes.single;

    expect(outcome.applied, isFalse);
    expect(outcome.failures.single.code, 'camera.not_connected');
    expect(
      outcome.failures.single.message,
      'Camera is offline; the profile was not applied.',
    );
    expect(cameras['cam-1']!.profileResult, 'Not applied: camera offline');
    expect(
      cameras['cam-1']!.warning,
      'Camera is offline; the profile was not applied.',
    );
  });

  test('records safe typed LUT failures for the affected camera', () async {
    final cameras = {'cam-1': camera(handle: BigInt.one)};
    final profile = HubProfile(
      id: 'profile-lut',
      name: 'Look',
      fields: const {'iso': 400},
      updatedAt: DateTime.utc(2026),
      lutSha256: List.filled(64, 'a').join(),
    );
    final service = HubProfileApplicationService(
      profileFor: (_) => profile,
      cameraIds: (_) => const ['cam-1'],
      cameraFor: (id) => cameras[id],
      saveCamera: (value) => cameras[value.cameraId] = value,
      applyLut: (_, _, _, _) async => const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'lut.apply_failed',
          message: 'The LUT could not be applied to the camera.',
        ),
      ),
      applySettings: (_, _) async => const ZynkoResult.success(null),
      setLock: (_, _, _) async => const ZynkoResult.success(null),
      notify: () {},
    );

    final report = _report(await service.apply('profile-lut'));
    final outcome = report.outcomes.single;

    expect(report.appliedCameraIds, ['cam-1']);
    expect(outcome.failures.single.code, 'lut.apply_failed');
    expect(
      outcome.summary,
      'Applied with errors: The LUT could not be applied to the camera.',
    );
    expect(cameras['cam-1']!.profileResult, 'Applied; skipped LUT');
    expect(
      cameras['cam-1']!.warning,
      'The LUT could not be applied to the camera.',
    );
  });

  test(
    'returns a typed failure when the saved profile no longer exists',
    () async {
      final service = HubProfileApplicationService(
        profileFor: (_) => null,
        cameraIds: (_) => const [],
        cameraFor: (_) => null,
        saveCamera: (_) {},
        applyLut: (_, _, _, _) async => const ZynkoResult.success(null),
        applySettings: (_, _) async => const ZynkoResult.success(null),
        setLock: (_, _, _) async => const ZynkoResult.success(null),
        notify: () {},
      );

      final result = await service.apply('deleted-profile');

      expect(result, isA<ZynkoFailureResult<HubProfileApplicationReport>>());
      expect(
        (result as ZynkoFailureResult<HubProfileApplicationReport>)
            .failure
            .code,
        'profile.not_found',
      );
    },
  );

  test(
    'converts thrown camera operations to logged safe per-camera failures',
    () async {
      final cameras = {'cam-1': camera(handle: BigInt.one)};
      final diagnostics = DiagnosticsService();
      final service = HubProfileApplicationService(
        profileFor: (_) => HubProfile(
          id: 'profile-1',
          name: 'Studio',
          fields: const {'iso': 400},
          updatedAt: DateTime.utc(2026),
        ),
        cameraIds: (_) => const ['cam-1'],
        cameraFor: (id) => cameras[id],
        saveCamera: (value) => cameras[value.cameraId] = value,
        applyLut: (_, _, _, _) async => const ZynkoResult.success(null),
        applySettings: (_, _) async =>
            throw StateError('private transport detail'),
        setLock: (_, _, _) async => const ZynkoResult.success(null),
        notify: () {},
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test.profile'),
      );

      final report = _report(await service.apply('profile-1'));

      expect(report.outcomes.single.applied, isFalse);
      expect(
        report.outcomes.single.failures.single.code,
        'profile.settings.failed',
      );
      expect(
        report.outcomes.single.summary,
        'The profile could not apply camera settings to this camera.',
      );
      expect(
        diagnostics.events.map((event) => event.event),
        contains('profile.settings.failed'),
      );
      expect(
        cameras['cam-1']!.warning,
        report.outcomes.single.failures.single.message,
      );
      expect(
        cameras['cam-1']!.warning,
        isNot(contains('private transport detail')),
      );
    },
  );
}

HubProfileApplicationReport _report(
  ZynkoResult<HubProfileApplicationReport> result,
) => result.fold(
  success: (report) => report,
  failure: (failure) => throw StateError(failure.message),
);
