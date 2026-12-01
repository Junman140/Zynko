import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_identity_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'loads the persisted hub identity once for concurrent callers',
    () async {
      final identity = _FakeHubIdentityRepository('hub-restored');
      final controller = HubController(identityRepository: identity);
      final processLocalId = controller.hubId;

      await Future.wait([controller.ensureHubId(), controller.ensureHubId()]);

      expect(controller.hubId, 'hub-restored');
      expect(identity.calls, 1);
      expect(identity.processLocalIds, [processLocalId]);
    },
  );

  test('preserves an explicitly configured hub identity', () async {
    final identity = _FakeHubIdentityRepository('hub-from-storage');
    final controller = HubController(
      hubId: 'hub-explicit',
      identityRepository: identity,
    );

    await controller.ensureHubId();

    expect(controller.hubId, 'hub-explicit');
    expect(identity.calls, 0);
  });
}

class _FakeHubIdentityRepository implements HubIdentityRepository {
  _FakeHubIdentityRepository(this.restoredId);

  final String restoredId;
  int calls = 0;
  final processLocalIds = <String>[];

  @override
  Future<String> loadOrCreate(String processLocalId) async {
    calls++;
    processLocalIds.add(processLocalId);
    return restoredId;
  }
}
