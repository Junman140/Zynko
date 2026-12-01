import 'package:control_hub/hub_profile.dart';
import 'package:control_hub/hub_profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('profile repository round-trips profiles and camera trims', () async {
    SharedPreferences.setMockInitialValues({});
    const repository = SharedPreferencesHubProfileRepository();
    final profile = HubProfile(
      id: 'studio-look',
      name: 'Studio look',
      fields: const {'iso': 800, 'wb_kelvin': 5600},
      updatedAt: DateTime.utc(2026, 11, 27),
      lutSha256: 'ab' * 32,
      cameraTrims: const {
        'camera-a': ProfileCameraTrim(evOffset: 0.5, wbKelvinOffset: -200),
      },
    );

    await repository.save([profile]);
    final restored = await repository.load();

    expect(restored, hasLength(1));
    expect(restored.single.id, profile.id);
    expect(restored.single.name, profile.name);
    expect(restored.single.fields, profile.fields);
    expect(restored.single.updatedAt, profile.updatedAt);
    expect(restored.single.lutSha256, profile.lutSha256);
    expect(restored.single.cameraTrims['camera-a']?.evOffset, 0.5);
    expect(restored.single.cameraTrims['camera-a']?.wbKelvinOffset, -200);
  });

  test('profile repository can use an isolated storage key', () async {
    SharedPreferences.setMockInitialValues({});
    const repository = SharedPreferencesHubProfileRepository(key: 'test');

    await repository.save(const []);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getStringList('test'), isEmpty);
    expect(preferences.getStringList('hub_saved_profiles'), isNull);
  });
}
