import 'package:control_hub/hub_profile_catalog.dart';
import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_shared/zynko_shared.dart';

class MemoryHubProfileRepository implements HubProfileRepository {
  MemoryHubProfileRepository({
    Iterable<HubProfile> initial = const [],
    this.failSave = false,
  }) : savedProfiles = List<HubProfile>.of(initial);

  List<HubProfile> savedProfiles;
  bool failSave;

  @override
  Future<List<HubProfile>> load() async => List.of(savedProfiles);

  @override
  Future<void> save(List<HubProfile> profiles) async {
    if (failSave) throw StateError('preference write failed');
    savedProfiles = List.of(profiles);
  }
}

void main() {
  test(
    'catalog loads, saves, updates, and deletes profiles through its repo',
    () async {
      final repository = MemoryHubProfileRepository(
        initial: [
          HubProfile(
            id: 'existing',
            name: 'Existing',
            fields: const {'iso': 400},
            updatedAt: DateTime.utc(2026),
          ),
        ],
      );
      final catalog = HubProfileCatalog(repository: repository);
      addTearDown(catalog.dispose);

      await catalog.load();
      expect(catalog.profiles.single.id, 'existing');

      final saveResult = await catalog.save(
        '  Warm  ',
        id: 'warm',
        fields: const {'iso': 800},
      );
      final trimResult = await catalog.setCameraTrims('warm', const {
        'camera-a': ProfileCameraTrim(evOffset: 0.5),
        'camera-b': ProfileCameraTrim(),
      });
      expect(saveResult, isA<ZynkoSuccess<void>>());
      expect(trimResult, isA<ZynkoSuccess<void>>());

      expect(catalog.profiles.map((profile) => profile.name), [
        'Existing',
        'Warm',
      ]);
      expect(catalog.byId('warm')?.cameraTrims.keys, ['camera-a']);
      expect(repository.savedProfiles, hasLength(2));

      await catalog.delete('existing');
      expect(catalog.profiles.map((profile) => profile.id), ['warm']);
    },
  );

  test('catalog validates names and camera trim ranges', () async {
    final catalog = HubProfileCatalog(repository: MemoryHubProfileRepository());
    addTearDown(catalog.dispose);

    final invalidName = await catalog.save('   ', fields: const {});
    expect(invalidName, isA<ZynkoFailureResult<void>>());
    expect(
      (invalidName as ZynkoFailureResult<void>).failure.code,
      'profile.invalid_name',
    );
    await catalog.save('Warm', fields: const {});
    final profileId = catalog.profiles.single.id;
    final invalidTrim = await catalog.setCameraTrims(profileId, const {
      'camera-a': ProfileCameraTrim(evOffset: 4),
    });
    expect(invalidTrim, isA<ZynkoFailureResult<void>>());
    expect(
      (invalidTrim as ZynkoFailureResult<void>).failure.code,
      'profile.invalid_trim',
    );
  });

  test('failed persistence rolls back in-memory profile edits', () async {
    final repository = MemoryHubProfileRepository(failSave: true);
    final diagnostics = DiagnosticsService();
    final catalog = HubProfileCatalog(
      repository: repository,
      logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
    );
    addTearDown(catalog.dispose);
    await catalog.load();

    final result = await catalog.save('Warm', fields: const {'iso': 800});

    expect(result, isA<ZynkoFailureResult<void>>());
    expect(
      (result as ZynkoFailureResult<void>).failure.code,
      'profile.persist_failed',
    );
    expect(catalog.profiles, isEmpty);
    expect(repository.savedProfiles, isEmpty);
    expect(
      diagnostics.events.map((event) => event.event),
      contains('profile.persist_failed'),
    );
  });

  test('hub controller uses an injected profile repository', () async {
    SharedPreferences.setMockInitialValues({});
    final repository = MemoryHubProfileRepository();
    final controller = HubController(
      hubId: 'test-hub',
      profileRepository: repository,
    );
    addTearDown(controller.dispose);

    await controller.loadProfiles();
    await controller.saveProfile('Daylight', fields: const {'iso': 100});

    expect(controller.profileList.single.name, 'Daylight');
    expect(repository.savedProfiles.single.fields, {'iso': 100});
  });
}
