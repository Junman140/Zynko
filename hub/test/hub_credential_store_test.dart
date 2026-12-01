import 'package:control_hub/hub_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'memory credential store round-trips and deletes camera tokens',
    () async {
      final store = MemoryHubCredentialStore();

      await store.writeCameraToken('camera/one', 'issued-token');
      expect(await store.readCameraToken('camera/one'), 'issued-token');

      await store.deleteCameraToken('camera/one');
      expect(await store.readCameraToken('camera/one'), isNull);
    },
  );
}
